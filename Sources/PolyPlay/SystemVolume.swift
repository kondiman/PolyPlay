import Foundation
import AppKit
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
        // lydstyrketasterne på tastaturet: læs én gang lige efter tryk (ingen løbende kontrol)
        NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] e in
            guard e.subtype.rawValue == 8 else { return }
            let key = (e.data1 & 0xFFFF0000) >> 16
            guard key == 0 || key == 1 || key == 7 else { return }      // op, ned, lydløs
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                MainActor.assumeIsolated { self?.read() }
            }
        }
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
        // og når lydstyrken ændres andre steder (menulinjen, kontrolcenter): systemet giver besked
        for el: UInt32 in [0, 1, 2] {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                               mScope: kAudioDevicePropertyScopeOutput, mElement: el)
            if AudioObjectHasProperty(device, &a) {
                AudioObjectAddPropertyListenerBlock(device, &a, .main) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.read() }
                }
            }
        }
    }



    private func read() {
        var v: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var ok = AudioHardwareServiceGetPropertyData(device, &volumeAddr, 0, nil, &size, &v) == noErr
        if !ok {
            // nogle udgange har kun volumen pr. kanal: brug venstre kanal
            var ch = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                mScope: kAudioDevicePropertyScopeOutput, mElement: 1)
            size = UInt32(MemoryLayout<Float32>.size)
            ok = AudioObjectGetPropertyData(device, &ch, 0, nil, &size, &v) == noErr
        }
        guard ok, abs(Double(v) - value) > 0.001 else { return }
        fromSystem = true
        value = Double(v)
        fromSystem = false
    }

    private func write(_ v: Double) {
        var f = Float32(max(0, min(1, v)))
        let size = UInt32(MemoryLayout<Float32>.size)
        if AudioHardwareServiceSetPropertyData(device, &volumeAddr, 0, nil, size, &f) != noErr {
            for el: UInt32 in [1, 2] {
                var ch = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeScalar,
                                                    mScope: kAudioDevicePropertyScopeOutput, mElement: el)
                AudioObjectSetPropertyData(device, &ch, 0, nil, size, &f)
            }
        }
    }
}
