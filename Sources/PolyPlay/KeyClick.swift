import AVFoundation
import AppKit

/// kort, dæmpet mekanisk klik ved tastetryk (kan slås fra i menuen: "tasteklik")
@MainActor
enum KeyClick {
    private static var player: AVAudioPlayer? = {
        // syntetiseret: kort, nedpitchet klik (falder fra 300 til 70 Hz på få ms) – ingen lydfil
        let sr = 44100.0, n = Int(sr * 0.005), k = 700.0
        var buf = [Double](repeating: 0, count: n)
        var seed: UInt32 = 12345
        var lp = 0.0, phase = 0.0, peak = 1e-9
        for i in 0..<n {
            seed = seed &* 1664525 &+ 1013904223
            let noise = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            lp += (noise - lp) * 0.08
            let t = Double(i) / sr
            let f = 45 + (160 - 45) * exp(-t * k * 2.5)        // mørk: fra 160 ned mod 45 Hz
            phase += 2 * .pi * f / sr
            // halen tones helt ned til nul (ingen klik når lyden slutter)
            let x = Double(i) / Double(n)
            let tail = x < 0.4 ? 1 : pow(cos((x - 0.4) / 0.6 * .pi / 2), 2)
            let env = min(1, t / 0.0004) * exp(-t * k) * tail
            buf[i] = sin(phase) * env + lp * exp(-t * k * 3) * 0.08
            peak = max(peak, abs(buf[i]))
        }
        // lidt stilhed bagefter, så lyden ikke klippes af
        let pcm = buf.map { Int16($0 / peak * 0.8 * 32767) } + [Int16](repeating: 0, count: 600)
        let total = pcm.count
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append("RIFF".data(using: .ascii)!); u32(UInt32(36 + total * 2)); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(UInt32(sr)); u32(UInt32(sr) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(UInt32(total * 2))
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        let p = try? AVAudioPlayer(data: d)
        p?.volume = 0.0375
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
