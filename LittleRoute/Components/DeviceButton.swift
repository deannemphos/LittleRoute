import SwiftUI
import AVFoundation
import AVKit

/// Where the sound comes out: a name and one of two icons.
struct PlaybackDevice: Equatable {
    let name: String
    let icon: Icon.Name

    init(port: AVAudioSession.Port, name: String, phone: String) {
        switch port {
        case .headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE: icon = .earbuds
        default: icon = .speaker
        }
        self.name = port == .builtInSpeaker || port == .builtInReceiver || name.isEmpty ? phone : name
    }

    @MainActor
    static var current: PlaybackDevice {
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first
        return PlaybackDevice(port: output?.portType ?? .builtInSpeaker, name: output?.portName ?? "",
                              phone: UIDevice.current.model)
    }
}

/// The current device. Pressing it opens the system's own route picker.
struct DeviceButton: View {
    @Environment(\.palette) private var palette
    @State private var device = PlaybackDevice.current

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.s) {
                Icon(device.icon, size: 20)
                Text(device.name).type(.sub).lineLimit(1)
            }
            Icon(device.icon, size: 20)
        }
        .foregroundStyle(palette.sub)
        .frame(minWidth: Size.hit, minHeight: Size.hit)
        .accessibilityHidden(true)
        .overlay { RoutePicker(device: device.name) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in device = .current }
    }
}

private struct RoutePicker: UIViewRepresentable {
    let device: String

    func makeUIView(context: Context) -> Picker {
        let picker = Picker()
        picker.tintColor = .clear
        picker.activeTintColor = .clear
        picker.isAccessibilityElement = true
        picker.accessibilityTraits = .button
        picker.accessibilityLabel = String(localized: "Playback device")
        picker.accessibilityIdentifier = "playbackDevice"
        return picker
    }

    func updateUIView(_ picker: Picker, context: Context) {
        picker.accessibilityValue = device
    }

    /// Invisible, over our own label; VoiceOver sees one button and activates the system's.
    final class Picker: AVRoutePickerView {
        override func accessibilityActivate() -> Bool {
            guard let button = subviews.lazy.compactMap({ $0 as? UIButton }).first else { return false }
            button.sendActions(for: .touchUpInside)
            return true
        }
    }
}
