import AVFoundation
import Testing
@testable import LittleRoute

struct PlaybackDeviceTests {
    @Test func namesThePhoneInsteadOfItsSpeaker() {
        let device = PlaybackDevice(port: .builtInSpeaker, name: "Speaker", phone: "iPhone")
        #expect(device.name == "iPhone" && device.icon == .speaker)
    }

    @Test(arguments: [AVAudioSession.Port.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP])
    func anythingWornGetsEarbuds(port: AVAudioSession.Port) {
        let device = PlaybackDevice(port: port, name: "AirPods", phone: "iPhone")
        #expect(device.name == "AirPods" && device.icon == .earbuds)
    }

    @Test(arguments: [AVAudioSession.Port.airPlay, .carAudio, .HDMI, .usbAudio])
    func everythingElseIsASpeaker(port: AVAudioSession.Port) {
        #expect(PlaybackDevice(port: port, name: "Kitchen", phone: "iPhone").icon == .speaker)
    }
}
