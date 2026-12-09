import Foundation
import CoreAudio
import AudioToolbox

/// volumenknappen følger macs systemvolumen (standard-udgangen) – begge veje:
/// drejer man knappen, ændres systemets lydstyrke; ændres den med tastaturet, drejer knappen med.
@MainActor
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()
    @Published var value: Double = 0.5 {
        didSet { if !fromSystem { write(value) } }
    }
    private var fromSystem = false
    private var device = AudioObjectID(kAudioObjectUnknown)

    private var volumeAddr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain)

    private init() {
        attach()
        // skift af udgang (fx hovedtelefoner): følg den nye enhed
        var defAddr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defAddr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attach() }
        }
    }

    private func attach() {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id) == noErr else { return }
        device = id
        read()
        AudioObjectAddPropertyListenerBlock(device, &volumeAddr, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    private func read() {
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &volumeAddr, 0, nil, &size, &v) == noErr else { return }
        fromSystem = true
        value = Double(v)
        fromSystem = false
    }

    private func write(_ v: Double) {
        var f = Float32(max(0, min(1, v)))
        AudioObjectSetPropertyData(device, &volumeAddr, 0, nil, UInt32(MemoryLayout<Float32>.size), &f)
    }
}
