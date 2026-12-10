import AVFoundation
import AppKit

/// kort, dæmpet mekanisk klik ved tastetryk (kan slås fra i menuen: "tasteklik")
@MainActor
enum KeyClick {
    private static var player: AVAudioPlayer? = {
        // syntetiseret gummiknap: blødt anslag, dump lav "thup" og lidt dæmpet friktion – ingen lydfil
        let sr = 44100.0, n = Int(sr * 0.045)
        var pcm = [Int16](repeating: 0, count: n)
        var seed: UInt32 = 12345
        var lp = 0.0
        for i in 0..<n {
            seed = seed &* 1664525 &+ 1013904223
            let noise = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            lp += (noise - lp) * 0.08                          // mørk, dæmpet støj (gummi, ikke plastik)
            let t = Double(i) / sr
            let attack = min(1, t / 0.003)                     // ingen skarp kant i starten
            let thup = sin(2 * .pi * (150 + 90 * exp(-t * 60)) * t) * exp(-t * 110)
            let rub = lp * 2.2 * exp(-t * 260)
            let v = (thup * 0.9 + rub) * attack
            pcm[i] = Int16(max(-1, min(1, v)) * 14000)
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + n * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(n * 2))
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        let p = try? AVAudioPlayer(data: d)
        p?.volume = 0.5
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
    /// fælles blinkrytme for pauseknappen og ikonet (tænder straks, skifter hvert 0.8 sek.)
    static let blinkPeriod = 0.8
    static var blinkStart = Date()
    static func blinkOn(_ d: Date) -> Bool { Int(max(0, d.timeIntervalSince(blinkStart)) / blinkPeriod) % 2 == 0 }

    static func update(playing: Bool, paused: Bool) {
        blink?.invalidate(); blink = nil
        if playing {
            NSApp.applicationIconImage = green
        } else if paused {
            blinkStart = Date()
            NSApp.applicationIconImage = amber
            let t = Timer(timeInterval: blinkPeriod, repeats: true) { _ in
                MainActor.assumeIsolated {
                    NSApp.applicationIconImage = blinkOn(Date().addingTimeInterval(0.02)) ? amber : off
                }
            }
            RunLoop.main.add(t, forMode: .common)
            blink = t
        } else {
            NSApp.applicationIconImage = off
        }
    }
}
