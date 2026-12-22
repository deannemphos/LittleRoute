import AVFoundation
import Observation
import os

/// The parts of AVAudioPlayer that AudioPlayerManager uses.
/// The app plays through EnginePlayer because AVAudioPlayer has no equalizer.
@MainActor
protocol SongPlayer: AnyObject {
    var duration: TimeInterval { get }
    var currentTime: TimeInterval { get set }
    var volume: Float { get set }
    var isPlaying: Bool { get }
    @discardableResult func prepareToPlay() -> Bool
    @discardableResult func play() -> Bool
    func pause()
    func stop()
    func setVolume(_ volume: Float, fadeDuration: TimeInterval)
}

extension AVAudioPlayer: SongPlayer {}

/// The shared audio engine and its equalizer.
@MainActor
@Observable
final class AudioGraph {
    static let shared = AudioGraph()
    static let bandFrequencies: [Float] = [60, 250, 1_000, 4_000, 12_000]
    static let gainRange: ClosedRange<Float> = -12...12
    static let gainsDefaultsKey = "equalizerGains"

    private(set) var gains: [Float]

    @ObservationIgnored private var nodes: (engine: AVAudioEngine, input: AVAudioMixerNode, eq: AVAudioUnitEQ)?
    @ObservationIgnored private var gainWrite: Task<Void, Never>?
    @ObservationIgnored private var players = 0

    private init() {
        let saved = UserDefaults.standard.array(forKey: Self.gainsDefaultsKey) as? [Double] ?? []
        gains = Self.bandFrequencies.indices.map { $0 < saved.count ? Self.clamp(Float(saved[$0])) : 0 }
    }

    private static func clamp(_ gain: Float) -> Float {
        gain.isFinite ? min(max(gain, gainRange.lowerBound), gainRange.upperBound) : 0
    }

    // A fixed format keeps the equalizer working when the output device changes.
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)

    // MARK: Equalizer

    func setGain(_ gain: Float, band: Int) {
        let gain = Self.clamp(gain)
        guard gains.indices.contains(band), gains[band] != gain else { return }
        gains[band] = gain
        updateEqualizer()
    }

    func resetGains() {
        guard gains.contains(where: { $0 != 0 }) else { return }
        gains = Array(repeating: 0, count: gains.count)
        updateEqualizer()
    }

    private func updateEqualizer() {
        if let eq = nodes?.eq { applyGains(to: eq) }
        gainWrite?.cancel()
        gainWrite = Task {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            UserDefaults.standard.set(gains.map(Double.init), forKey: Self.gainsDefaultsKey)
        }
    }

    private func applyGains(to eq: AVAudioUnitEQ) {
        for (band, gain) in zip(eq.bands, gains) {
            if band.gain != gain { band.gain = gain }
            if band.bypass != (gain == 0) { band.bypass = gain == 0 }
        }
        let neutral = gains.allSatisfy { $0 == 0 }
        if eq.bypass != neutral { eq.bypass = neutral }
    }

    // MARK: Engine

    var engine: AVAudioEngine? { nodes?.engine }

    /// Created on first playback, so tests and previews do not open audio hardware.
    private func graph() -> (engine: AVAudioEngine, input: AVAudioMixerNode, eq: AVAudioUnitEQ) {
        if let nodes { return nodes }
        let engine = AVAudioEngine()
        let input = AVAudioMixerNode()
        let eq = AVAudioUnitEQ(numberOfBands: Self.bandFrequencies.count)
        for (index, band) in eq.bands.enumerated() {
            band.filterType = index == 0 ? .lowShelf : (index == eq.bands.count - 1 ? .highShelf : .parametric)
            band.frequency = Self.bandFrequencies[index]
            band.bandwidth = 2 // octaves; the bands sit two octaves apart
        }
        applyGains(to: eq)
        engine.attach(input)
        engine.attach(eq)
        engine.connect(input, to: eq, format: Self.format)
        engine.connect(eq, to: engine.mainMixerNode, format: Self.format)
        let built = (engine: engine, input: input, eq: eq)
        nodes = built
        return built
    }

    func attach(_ node: AVAudioPlayerNode, format: AVAudioFormat) {
        let built = graph()
        built.engine.attach(node)
        built.engine.connect(node, to: built.input, format: format)
        players += 1
    }

    func detach(_ node: AVAudioPlayerNode) {
        guard let nodes, node.engine === nodes.engine else { return }
        nodes.engine.detach(node)
        players -= 1
        // A running engine keeps the audio session active.
        if players == 0 { nodes.engine.stop() }
    }

    func start() -> Bool {
        guard let nodes else { return false }
        if nodes.engine.isRunning { return true }
        do {
            try nodes.engine.start()
            return true
        } catch {
            Log.playback.error("Audio engine failed to start: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func pause() {
        nodes?.engine.pause()
    }
}

/// Plays one song on the shared engine. Cannot be reused after `stop()`.
@MainActor
final class EnginePlayer: SongPlayer {
    let duration: TimeInterval
    private(set) var isPlaying = false
    /// true if the song finished, false if playback failed.
    var onFinish: ((Bool) -> Void)?

    private let node = AVAudioPlayerNode()
    private let file: AVAudioFile
    private let sampleRate: Double
    private var startTime: TimeInterval = 0 // where the current schedule began
    private var lastTime: TimeInterval = 0 // last known position
    private var scheduleID = 0 // used to ignore outdated completions
    private var attached = false
    private var fade: Task<Void, Never>?
    private var configurationObserver: NSObjectProtocol?

    init(url: URL) throws {
        file = try AVAudioFile(forReading: url)
        sampleRate = file.processingFormat.sampleRate
        guard file.length > 0, sampleRate > 0 else { throw CocoaError(.fileReadCorruptFile) }
        duration = Double(file.length) / sampleRate
    }

    func prepareToPlay() -> Bool {
        guard !attached else { return true }
        AudioGraph.shared.attach(node, format: file.processingFormat)
        attached = true
        // Changing the output device or sample rate stops the engine.
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: AudioGraph.shared.engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.restartIfPlaying() }
        }
        return true
    }

    // Always reschedules from the last known position.
    func play() -> Bool {
        guard attached else { return false }
        if isPlaying { return true }
        node.stop() // also resets the node's clock
        scheduleID += 1
        let first = min(AVAudioFramePosition(lastTime * sampleRate), file.length - 1)
        startTime = Double(first) / sampleRate
        node.scheduleSegment(file, startingFrame: first,
                             frameCount: AVAudioFrameCount(clamping: file.length - first), at: nil,
                             completionCallbackType: .dataPlayedBack,
                             completionHandler: Self.completion(for: self, schedule: scheduleID))
        // Playing on a stopped engine crashes.
        guard AudioGraph.shared.start() else {
            node.stop()
            return false
        }
        node.play()
        isPlaying = true
        return true
    }

    // Called on the engine's own queue, both at the end of the audio and on an early stop.
    nonisolated private static func completion(for player: EnginePlayer,
                                               schedule: Int) -> AVAudioPlayerNodeCompletionHandler {
        { [weak player] _ in
            Task { @MainActor [weak player] in player?.finished(schedule: schedule) }
        }
    }

    private func finished(schedule: Int) {
        // If the engine has stopped, this was an interruption or device change, not the end of the song.
        guard schedule == scheduleID, isPlaying, AudioGraph.shared.engine?.isRunning == true else { return }
        isPlaying = false
        lastTime = duration
        onFinish?(true)
    }

    private func halt() {
        isPlaying = false
        scheduleID += 1
        node.stop()
    }

    private func restartIfPlaying() {
        guard isPlaying else { return }
        halt()
        if !play() { onFinish?(false) }
    }

    func pause() {
        guard isPlaying else { return }
        _ = currentTime // save the position before the node resets
        halt()
        AudioGraph.shared.pause()
    }

    func stop() {
        fade?.cancel()
        fade = nil
        onFinish = nil
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        guard attached else { return }
        halt()
        attached = false
        AudioGraph.shared.detach(node)
    }

    var currentTime: TimeInterval {
        get {
            if isPlaying, let render = node.lastRenderTime,
               let played = node.playerTime(forNodeTime: render), played.sampleRate > 0 {
                lastTime = min(duration, startTime + max(0, Double(played.sampleTime) / played.sampleRate))
            }
            return lastTime
        }
        set {
            lastTime = newValue.isFinite ? min(duration, max(0, newValue)) : 0
            restartIfPlaying()
        }
    }

    var volume: Float {
        get { node.volume }
        set { setVolume(newValue, fadeDuration: 0) }
    }

    func setVolume(_ volume: Float, fadeDuration: TimeInterval) {
        fade?.cancel()
        fade = nil
        guard fadeDuration > 0 else {
            node.volume = volume
            return
        }
        let initial = node.volume
        let began = Date()
        fade = Task { [weak self] in
            while !Task.isCancelled, let self {
                let progress = min(1, Date().timeIntervalSince(began) / fadeDuration)
                self.node.volume = initial + (volume - initial) * Float(progress)
                if progress >= 1 { return }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }
}
