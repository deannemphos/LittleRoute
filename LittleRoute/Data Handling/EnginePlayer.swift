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

/// Turns raw loudness into 0...1, measured against the loudest and quietest recent moments,
/// so quiet and loud songs pulse alike.
struct PulseLevel {
    private var low = 0.0
    private var high = 0.0

    mutating func update(_ loudness: Double) -> Double {
        let drift = (high - low) * 0.02
        high = max(loudness, high - drift)
        low = min(loudness, low + drift)
        return (loudness - low) / max(high - low, 0.01)
    }
}

/// The shared audio engine and its equalizer.
@MainActor
@Observable
final class AudioGraph {
    static let shared = AudioGraph()
    static let bandFrequencies: [Float] = [60, 250, 1_000, 4_000, 12_000]
    static let gainRange: ClosedRange<Float> = -12...12
    static let gainsDefaultsKey = "equalizerGains"

    private(set) var gains: [Float]
    /// How loud the music is right now, from 0 to 1. Stays 0 unless `isMetering`.
    private(set) var level = 0.0
    @ObservationIgnored private var pulse = PulseLevel()

    /// Turn on only while something shows `level`.
    @ObservationIgnored var isMetering = false {
        didSet {
            guard isMetering != oldValue else { return }
            if isMetering {
                pulse = PulseLevel()
                if let nodes { installMeter(on: nodes.eq) }
            } else {
                nodes?.eq.removeTap(onBus: 0)
                level = 0
            }
        }
    }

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

    // MARK: Level

    private func installMeter(on eq: AVAudioUnitEQ) {
        eq.installTap(onBus: 0, bufferSize: 2_048, format: nil, block: Self.meter(for: self))
    }

    // Called on an audio thread.
    nonisolated private static func meter(for graph: AudioGraph) -> AVAudioNodeTapBlock {
        { [weak graph] buffer, _ in
            let loudness = loudness(of: buffer)
            Task { @MainActor [weak graph] in
                guard let graph, graph.isMetering else { return }
                graph.level = graph.pulse.update(loudness)
            }
        }
    }

    nonisolated static func loudness(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.format.channelCount), frames = Int(buffer.frameLength)
        var sum: Float = 0
        for channel in 0..<count {
            for frame in 0..<frames { sum += channels[channel][frame] * channels[channel][frame] }
        }
        return Double((sum / Float(count * frames)).squareRoot())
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
        if isMetering { installMeter(on: eq) }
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

    /// The next song builds a new engine.
    func discard() {
        nodes?.engine.stop()
        nodes = nil
        players = 0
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
    private var clock: PlayheadClock
    private let now: @Sendable () -> TimeInterval
    private var sampling: Task<Void, Never>?
    private var scheduleID = 0 // used to ignore outdated completions
    private var attached = false
    private var fade: Task<Void, Never>?
    private var configurationObserver: NSObjectProtocol?

    init(url: URL, now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws {
        self.now = now
        file = try AVAudioFile(forReading: url)
        sampleRate = file.processingFormat.sampleRate
        guard file.length > 0, sampleRate > 0 else { throw CocoaError(.fileReadCorruptFile) }
        duration = Double(file.length) / sampleRate
        clock = PlayheadClock(duration: duration)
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
        let first = min(AVAudioFramePosition(clock.position(at: now()) * sampleRate), file.length - 1)
        startTime = Double(first) / sampleRate
        node.scheduleSegment(file, startingFrame: first,
                             frameCount: AVAudioFrameCount(clamping: file.length - first), at: nil,
                             completionCallbackType: .dataPlayedBack,
                             completionHandler: Self.completion(for: self, schedule: scheduleID, now: now))
        // Playing on a stopped engine crashes.
        guard AudioGraph.shared.start() else {
            node.stop()
            return false
        }
        node.play()
        isPlaying = true
        clock.start(at: now())
        startSampling()
        return true
    }

    // Called on the engine's own queue, both at the end of the audio and on an early stop.
    nonisolated private static func completion(for player: EnginePlayer,
                                               schedule: Int,
                                               now: @escaping @Sendable () -> TimeInterval)
        -> AVAudioPlayerNodeCompletionHandler {
        { [weak player] _ in
            let time = now()
            Task { @MainActor [weak player] in player?.finished(schedule: schedule, at: time) }
        }
    }

    private func finished(schedule: Int, at time: TimeInterval) {
        guard schedule == scheduleID, isPlaying else { return }
        // If the engine has stopped, this was an interruption or device change, not the end of the song.
        guard AudioGraph.shared.engine?.isRunning == true else {
            clock.stop(at: time)
            return
        }
        sampling?.cancel()
        isPlaying = false
        clock.seek(to: duration)
        onFinish?(true)
    }

    // Readings must stay closer together than PlayheadClock.maximumDrift, also in the background.
    private func startSampling() {
        sampling?.cancel()
        sampling = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self else { return }
                self.syncPosition()
            }
        }
    }

    private func syncPosition() {
        guard isPlaying, let render = node.lastRenderTime,
              let played = node.playerTime(forNodeTime: render), played.sampleRate > 0 else { return }
        clock.sync(to: startTime + max(0, Double(played.sampleTime) / played.sampleRate), at: now())
    }

    private func halt() {
        syncPosition()
        clock.stop(at: now())
        sampling?.cancel()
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
            syncPosition()
            return clock.position(at: now())
        }
        set {
            clock.seek(to: newValue)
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
