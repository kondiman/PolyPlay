import Foundation
import AVFoundation

/// Rytmen i et nummer, fundet på forhånd ud fra bølgeformen:
/// stortrommer (anslag i bassen), tempo, slag og hvilket slag der er 1'eren i takten.
struct BeatMap {
    var bpm: Double
    var beats: [Double]        // tidspunkter (sek.) for hvert slag
    var downbeat: Int          // hvilket af de første fire slag der er 1'eren
    var kicks: [Double]        // tidspunkter for stortrommer (80-120 Hz)
    var accents: [Double]      // de STORE udslag – gode klippepunkter

    /// sidste slag på eller før t (indeks i beats), eller nil
    func beatIndex(at t: Double) -> Int? {
        Self.lastIndex(beats, atOrBefore: t)
    }

    func lastKick(at t: Double) -> Double? {
        Self.lastIndex(kicks, atOrBefore: t).map { kicks[$0] }
    }

    /// første store udslag efter t (til at planlægge næste klip)
    func nextAccent(after t: Double) -> Double? {
        accents.first { $0 > t + 0.001 }
    }

    /// er slag i en 1'er?
    func isDownbeat(_ i: Int) -> Bool { ((i - downbeat) % 4 + 4) % 4 == 0 }
    func position(_ i: Int) -> Int { ((i - downbeat) % 4 + 4) % 4 }

    private static func lastIndex(_ a: [Double], atOrBefore t: Double) -> Int? {
        var lo = 0, hi = a.count - 1, res: Int? = nil
        while lo <= hi {
            let mid = (lo + hi) / 2
            if a[mid] <= t { res = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        return res
    }
}

actor BeatAnalyzer {
    static let shared = BeatAnalyzer()
    private var cache: [URL: BeatMap] = [:]
    private var running: [URL: Task<BeatMap?, Never>] = [:]

    func map(for url: URL) async -> BeatMap? {
        if let m = cache[url] { return m }
        if let r = running[url] { return await r.value }
        let task = Task.detached(priority: .utility) { Self.analyze(url) }
        running[url] = task
        let m = await task.value
        running[url] = nil
        if let m { cache[url] = m }
        return m
    }

    // MARK: analyse

    private static let hop = 0.01          // 10 ms pr. trin

    private static func analyze(_ url: URL) -> BeatMap? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let fmt = file.processingFormat
        let srIn = fmt.sampleRate
        // kun bassen er interessant: 8 samples lægges sammen til ét (≈5,5 kHz) – 8x mindre regnearbejde
        let dec = 8
        let sr = srIn / Double(dec)
        let hopN = max(1, Int(sr * hop))
        let chunk = AVAudioFrameCount(srIn)                    // læs ét sekund ad gangen
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { return nil }

        // stortromme-bånd 80-120 Hz: højpas ved 80 (x - lavpas80) og derefter lavpas ved 120.
        // Energien i netop dette bånd fanger stortrommen præcist, også i rock med meget andet i bassen.
        let a80 = Float(1 - exp(-2 * Double.pi * 80 / sr))
        let a120 = Float(1 - exp(-2 * Double.pi * 120 / sr))
        var lp80: Float = 0, band: Float = 0
        var energy: [Float] = []
        energy.reserveCapacity(Int(Double(file.length) / Double(hopN)) + 1)
        var acc: Float = 0
        var n = 0
        let channels = Int(fmt.channelCount)
        while file.framePosition < file.length {
            do { try file.read(into: buf, frameCount: chunk) } catch { break }
            let frames = Int(buf.frameLength)
            if frames == 0 { break }
            guard let ch = buf.floatChannelData else { return nil }
            var i0 = 0
            while i0 + dec <= frames {
                var x: Float = 0
                for i in i0..<(i0 + dec) { for c in 0..<channels { x += ch[c][i] } }
                x /= Float(channels * dec)
                i0 += dec
                lp80 += a80 * (x - lp80)          // alt under ~80 Hz
                let hp = x - lp80                 // over 80 Hz
                band += a120 * (hp - band)        // ... og under ~120 Hz
                acc += band * band
                n += 1
                if n == hopN {
                    energy.append(acc / Float(hopN))
                    acc = 0
                    n = 0
                }
            }
        }
        guard energy.count > 300 else { return nil }

        // nyhedsfunktion: stigning i log-energi
        var nov = [Float](repeating: 0, count: energy.count)
        var prev = log(energy[0] + 1e-7)
        for i in 1..<energy.count {
            let l = log(energy[i] + 1e-7)
            nov[i] = max(0, l - prev)
            prev = l
        }

        // stortrommer: lokale toppe over en tærskel (gennemsnit + 1,5 std i et vindue på 1 s)
        var kicks: [Double] = []
        var accents: [Double] = []        // de STORE udslag – gode klippepunkter
        let w = 50
        var lastKick = -100
        var lastAccent = -100
        for i in 1..<(nov.count - 1) {
            guard nov[i] > nov[i - 1], nov[i] >= nov[i + 1] else { continue }
            let lo = max(0, i - w), hi = min(nov.count, i + w)
            let count = Float(hi - lo)
            var sum: Float = 0
            for j in lo..<hi { sum += nov[j] }
            let mean: Float = sum / count
            var sq: Float = 0
            for j in lo..<hi {
                let dev: Float = nov[j] - mean
                sq += dev * dev
            }
            let sd: Float = (sq / count).squareRoot()
            let limit: Float = mean + 1.5 * sd
            if nov[i] > limit, nov[i] > 0.15, i - lastKick > 18 {
                kicks.append(Double(i) * hop)
                lastKick = i
            }
            // accent: et markant større udslag (fx stortrommen på 1'eren) – mindst 0,4 s mellem
            if nov[i] > mean + 2.8 * sd, nov[i] > 0.3, i - lastAccent > 40 {
                accents.append(Double(i) * hop)
                lastAccent = i
            }
        }

        // tempo: autokorrelation af nyhedsfunktionen, 70–180 BPM (let forkærlighed for 90–140)
        let minLag = Int(60 / 180 / hop), maxLag = Int(60 / 70 / hop)
        var bestLag = 0
        var bestScore: Float = 0
        let m = min(nov.count, 6000)                            // de første 60 s er nok
        for lag in minLag...maxLag {
            var s: Float = 0
            for i in lag..<m { s += nov[i] * nov[i - lag] }
            let bpm = 60 / (Double(lag) * hop)
            let bias: Float = (bpm >= 90 && bpm <= 140) ? 1.1 : 1
            if s * bias > bestScore { bestScore = s * bias; bestLag = lag }
        }
        guard bestLag > 0, bestScore > 0 else { return nil }
        let period = Double(bestLag)

        // fase: hvor gitteret rammer flest anslag
        var bestPhase = 0
        var phaseScore: Float = -1
        for ph in 0..<bestLag {
            var s: Float = 0
            var k = Double(ph)
            while Int(k) < nov.count { s += nov[Int(k)]; k += period }
            if s > phaseScore { phaseScore = s; bestPhase = ph }
        }

        // slagene: gitteret, hvert slag trukket hen til et anslag tæt på (±40 ms)
        var beats: [Double] = []
        var k = Double(bestPhase)
        while Int(k) < nov.count {
            var idx = Int(k)
            var best = nov[idx]
            for j in max(0, idx - 4)...min(nov.count - 1, idx + 4) where nov[j] > best {
                best = nov[j]; idx = j
            }
            beats.append(Double(idx) * hop)
            k += period
        }

        // 1'eren: den af fire forskydninger hvor slagene er kraftigst (stortrommen ligger oftest på 1)
        var down = 0
        var downScore: Float = -1
        for off in 0..<4 {
            var s: Float = 0
            var i = off
            while i < beats.count {
                let h = Int(beats[i] / hop)
                if h < nov.count { s += nov[h] }
                i += 4
            }
            if s > downScore { downScore = s; down = off }
        }
        return BeatMap(bpm: 60 / (period * hop), beats: beats, downbeat: down, kicks: kicks, accents: accents)
    }
}
