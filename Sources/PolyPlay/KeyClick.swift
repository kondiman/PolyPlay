import AVFoundation
import AppKit

/// kort, dæmpet mekanisk klik ved tastetryk (kan slås fra i menuen: "tasteklik")
@MainActor
enum KeyClick {
    private static var player: AVAudioPlayer? = {
        // syntetiseret: 7 ms dæmpet støjstød + lav "tock" – ingen lydfil
        let sr = 44100.0, n = Int(sr * 0.022)
        var pcm = [Int16](repeating: 0, count: n)
        var seed: UInt32 = 12345
        for i in 0..<n {
            seed = seed &* 1664525 &+ 1013904223
            let noise = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            let t = Double(i) / sr
            let env = exp(-t * 900)
            let tock = sin(2 * .pi * 1800 * t) * exp(-t * 400) * 0.5
            pcm[i] = Int16(max(-1, min(1, (noise * 0.6 + tock) * env)) * 9000)
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        let p = try? AVAudioPlayer(data: d)
        p?.volume = 0.35
        p?.prepareToPlay()
        return p
    }()

    static func play() {
        guard UserDefaults.standard.object(forKey: "keyClicks") == nil || UserDefaults.standard.bool(forKey: "keyClicks") else { return }
        player?.currentTime = 0
        player?.play()
    }
}

/// dock-ikonet følger afspilleren: grøn når der spilles, blinker gult ved pause, slukket ved stop
@MainActor
enum DockIcon {
    private static func img(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "png").flatMap { NSImage(contentsOf: $0) }
    }
    private static let green = img("AppIconLit"), amber = img("AppIconAmber"), off = img("AppIcon")
    private static var blink: Timer?

    static func update(playing: Bool, paused: Bool) {
        blink?.invalidate(); blink = nil
        if playing {
            NSApp.applicationIconImage = green
        } else if paused {
            var on = true
            NSApp.applicationIconImage = amber
            let t = Timer(timeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    on.toggle()
                    NSApp.applicationIconImage = on ? amber : off
                }
            }
            RunLoop.main.add(t, forMode: .common)
            blink = t
        } else {
            NSApp.applicationIconImage = off
        }
    }
}
