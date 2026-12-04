import SwiftUI
import AppKit

// MARK: - 5x7 prikfont (som et karakter-lcd, fx akai mpc-60)

enum LCDFont {
    /// hvert tegn: 7 rækker à 5 bits (venstre prik = 0b10000)
    static let glyphs: [Character: [UInt8]] = {
        let src: [Character: String] = [
            "0": "01110 10001 10011 10101 11001 10001 01110", "1": "00100 01100 00100 00100 00100 00100 01110",
            "2": "01110 10001 00001 00010 00100 01000 11111", "3": "11111 00010 00100 00010 00001 10001 01110",
            "4": "00010 00110 01010 10010 11111 00010 00010", "5": "11111 10000 11110 00001 00001 10001 01110",
            "6": "00110 01000 10000 11110 10001 10001 01110", "7": "11111 00001 00010 00100 01000 01000 01000",
            "8": "01110 10001 10001 01110 10001 10001 01110", "9": "01110 10001 10001 01111 00001 00010 01100",
            "a": "00000 00000 01110 00001 01111 10001 01111", "b": "10000 10000 10110 11001 10001 10001 11110",
            "c": "00000 00000 01110 10000 10000 10001 01110", "d": "00001 00001 01101 10011 10001 10001 01111",
            "e": "00000 00000 01110 10001 11111 10000 01110", "f": "00110 01001 01000 11100 01000 01000 01000",
            "g": "00000 01111 10001 10001 01111 00001 01110", "h": "10000 10000 10110 11001 10001 10001 10001",
            "i": "00100 00000 01100 00100 00100 00100 01110", "j": "00010 00000 00110 00010 00010 10010 01100",
            "k": "10000 10000 10010 10100 11000 10100 10010", "l": "01100 00100 00100 00100 00100 00100 01110",
            "m": "00000 00000 11010 10101 10101 10001 10001", "n": "00000 00000 10110 11001 10001 10001 10001",
            "o": "00000 00000 01110 10001 10001 10001 01110", "p": "00000 00000 11110 10001 11110 10000 10000",
            "q": "00000 00000 01101 10011 01111 00001 00001", "r": "00000 00000 10110 11001 10000 10000 10000",
            "s": "00000 00000 01110 10000 01110 00001 11110", "t": "01000 01000 11100 01000 01000 01001 00110",
            "u": "00000 00000 10001 10001 10001 10011 01101", "v": "00000 00000 10001 10001 10001 01010 00100",
            "w": "00000 00000 10001 10001 10101 10101 01010", "x": "00000 00000 10001 01010 00100 01010 10001",
            "y": "00000 00000 10001 10001 01111 00001 01110", "z": "00000 00000 11111 00010 00100 01000 11111",
            "A": "01110 10001 10001 10001 11111 10001 10001", "B": "11110 10001 10001 11110 10001 10001 11110",
            "C": "01110 10001 10000 10000 10000 10001 01110", "D": "11100 10010 10001 10001 10001 10010 11100",
            "E": "11111 10000 10000 11110 10000 10000 11111", "F": "11111 10000 10000 11110 10000 10000 10000",
            "G": "01110 10001 10000 10111 10001 10001 01111", "H": "10001 10001 10001 11111 10001 10001 10001",
            "I": "01110 00100 00100 00100 00100 00100 01110", "J": "00111 00010 00010 00010 00010 10010 01100",
            "K": "10001 10010 10100 11000 10100 10010 10001", "L": "10000 10000 10000 10000 10000 10000 11111",
            "M": "10001 11011 10101 10101 10001 10001 10001", "N": "10001 10001 11001 10101 10011 10001 10001",
            "O": "01110 10001 10001 10001 10001 10001 01110", "P": "11110 10001 10001 11110 10000 10000 10000",
            "Q": "01110 10001 10001 10001 10101 10010 01101", "R": "11110 10001 10001 11110 10100 10010 10001",
            "S": "01111 10000 10000 01110 00001 00001 11110", "T": "11111 00100 00100 00100 00100 00100 00100",
            "U": "10001 10001 10001 10001 10001 10001 01110", "V": "10001 10001 10001 10001 10001 01010 00100",
            "W": "10001 10001 10001 10101 10101 10101 01010", "X": "10001 10001 01010 00100 01010 10001 10001",
            "Y": "10001 10001 10001 01010 00100 00100 00100", "Z": "11111 00001 00010 00100 01000 10000 11111",
            " ": "00000 00000 00000 00000 00000 00000 00000", ":": "00000 01100 01100 00000 01100 01100 00000",
            "/": "00000 00001 00010 00100 01000 10000 00000", "-": "00000 00000 00000 11111 00000 00000 00000",
            ".": "00000 00000 00000 00000 00000 01100 01100", ",": "00000 00000 00000 00000 01100 00100 01000",
            "·": "00000 00000 00000 01100 01100 00000 00000", "=": "00000 00000 11111 00000 11111 00000 00000",
            "<": "00010 00100 01000 10000 01000 00100 00010", ">": "01000 00100 00010 00001 00010 00100 01000",
            "(": "00010 00100 01000 01000 01000 00100 00010", ")": "01000 00100 00010 00010 00010 00100 01000",
            "[": "01110 01000 01000 01000 01000 01000 01110", "]": "01110 00010 00010 00010 00010 00010 01110",
            "?": "01110 10001 00001 00010 00100 00000 00100", "!": "00100 00100 00100 00100 00100 00000 00100",
            "'": "01100 00100 01000 00000 00000 00000 00000", "\"": "01010 01010 01010 00000 00000 00000 00000",
            "&": "01100 10010 10100 01000 10101 10010 01101", "%": "11000 11001 00010 00100 01000 10011 00011",
            "+": "00000 00100 00100 11111 00100 00100 00000", "_": "00000 00000 00000 00000 00000 00000 11111",
            "*": "00000 00100 10101 01110 10101 00100 00000", "#": "01010 01010 11111 01010 11111 01010 01010",
            "\u{2588}": "11111 11111 11111 11111 11111 11111 11111",
        ]
        var out: [Character: [UInt8]] = [:]
        for (k, v) in src {
            out[k] = v.split(separator: " ").map { UInt8($0, radix: 2) ?? 0 }
        }
        return out
    }()

    static let block: Character = "\u{2588}"

    /// gør teksten skrivbar på lcd'et: æøå og accenter foldes, ukendte tegn bliver "?"
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "æ", with: "ae").replacingOccurrences(of: "Æ", with: "AE")
            .replacingOccurrences(of: "ø", with: "o").replacingOccurrences(of: "Ø", with: "O")
            .replacingOccurrences(of: "ß", with: "ss").replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-").replacingOccurrences(of: "’", with: "'")
        t = t.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        return String(t.map { glyphs[$0] != nil ? $0 : "?" })
    }

    /// for lang: afkort og slut med punktum
    static func fit(_ s: String, _ max: Int) -> String {
        guard max > 0 else { return "" }
        let c = clean(s)
        return c.count <= max ? c : String(c.prefix(max - 1)) + "."
    }
}

// MARK: - lcd-gitteret

struct LCDGrid {
    static let cols = 64
    static let rows = 8                 // linje 7 = track-bar
    static let x0: CGFloat = 188        // flugter så VU starter under "favourite streams"
    static let y0: CGFloat = 26
    static let cell: CGFloat = 10.8     // 6 prikker à 1.8
    static let line: CGFloat = 16.2     // 7 prikker + 2 prikkers luft
    static let dot: CGFloat = 1.8
    static let dotSize: CGFloat = 1.5

    static func x(_ col: Int) -> CGFloat { x0 + CGFloat(col) * cell }
    static func y(_ row: Int) -> CGFloat { y0 + CGFloat(row) * line }

    /// lille tekst: ét tegn pr. felt
    static func addText(_ p: inout Path, _ s: String, col: Int, row: Int) {
        for (i, ch) in s.enumerated() {
            guard let g = LCDFont.glyphs[ch] else { continue }
            let ox = x(col + i), oy = y(row)
            for ry in 0..<7 {
                let bits = g[ry]
                if bits == 0 { continue }
                for rx in 0..<5 where bits & (0b10000 >> rx) != 0 {
                    p.addRect(CGRect(x: ox + CGFloat(rx) * dot, y: oy + CGFloat(ry) * dot, width: dotSize, height: dotSize))
                }
            }
        }
    }

    /// dobbelt størrelse (tæller og titel): fylder to linjer, to felter pr. tegn
    static func addBigText(_ p: inout Path, _ s: String, col: Int, row: Int) {
        let pitch: CGFloat = 4, size: CGFloat = 3.36
        let ox0 = x(col), oy = y(row) + 2.2
        for (i, ch) in s.enumerated() {
            guard let g = LCDFont.glyphs[ch] else { continue }
            for ry in 0..<7 {
                let bits = g[ry]
                if bits == 0 { continue }
                for rx in 0..<5 where bits & (0b10000 >> rx) != 0 {
                    p.addRect(CGRect(x: ox0 + CGFloat(i * 6 + rx) * pitch, y: oy + CGFloat(ry) * pitch,
                                     width: size, height: size))
                }
            }
        }
    }

    /// én prikrække (5 prikker) i et felt
    static func addDotRow(_ p: inout Path, col: Int, row: Int, ry: Int) {
        let oy = y(row) + CGFloat(ry) * dot
        for rx in 0..<5 {
            p.addRect(CGRect(x: x(col) + CGFloat(rx) * dot, y: oy, width: dotSize, height: dotSize))
        }
    }
}

// MARK: - displayet

struct DisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter
    @ObservedObject var eq = EQSettings.shared

    static let width: CGFloat = PolyPlayApp.size.width - 56
    static let height: CGFloat = 180

    static let on = Color(hex: 0xa6f06c)
    static let ghost = Color(hex: 0x0e1810)
    static let bg = Color(hex: 0x08100a)

    // sektionerne (kolonner)
    private let leftCol = 0, infoCol = 16, rightCol = 45
    private let eqCols = 16          // ét bånd pr. felt: kolonne 45...60
    private let eqRows = 6           // linje 0-5; neutral = tre felter op

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Self.bg)
            // svagt skær i glasset
            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.025))
                .frame(height: Self.height * 0.42)
            cover.offset(x: 16, y: 16)
            GhostGrid()
            litLayer
            hitAreas
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x9a9c99), lineWidth: 1))
    }

    // MARK: tændte prikker

    private var litLayer: some View {
        let path = litPath()
        return Canvas { ctx, _ in
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 1.6))
                l.opacity = 0.45
                l.fill(path, with: .color(Self.on))
            }
            ctx.fill(path, with: .color(Self.on))
        }
        .allowsHitTesting(false)
    }

    private func litPath() -> Path {
        var p = Path()
        // linje 0-1: tæller og titel i dobbelt størrelse
        LCDGrid.addBigText(&p, LCDFont.fit(formatTime(meter.position), 7), col: leftCol, row: 0)
        LCDGrid.addBigText(&p, LCDFont.fit(titleText.uppercased(), 12), col: infoCol, row: 0)

        // venstre: tid/resttid, track
        LCDGrid.addText(&p, LCDFont.fit(timeText, 14), col: leftCol, row: 3)
        LCDGrid.addText(&p, LCDFont.fit(trackText, 14), col: leftCol, row: 4)

        // midten: kunstner, album, næste
        LCDGrid.addText(&p, LCDFont.fit(artistText, 28), col: infoCol, row: 3)
        LCDGrid.addText(&p, LCDFont.fit(albumText, 28), col: infoCol, row: 4)
        LCDGrid.addText(&p, LCDFont.fit(player.nextText, 28), col: infoCol, row: 5)

        // højre: vu eller eq
        if eq.showEQ {
            addEQ(&p)
            LCDGrid.addText(&p, "VU", col: rightCol, row: 6)
            LCDGrid.addText(&p, "flat", col: rightCol + eqCols - 4, row: 6)
        } else {
            addVU(&p)
            LCDGrid.addText(&p, LCDFont.fit(formatLine1, 19), col: rightCol, row: 3)
            LCDGrid.addText(&p, LCDFont.fit(formatLine2, 19), col: rightCol, row: 4)
            LCDGrid.addText(&p, "EQ", col: rightCol, row: 5)
        }

        // linje 7: track-bar, prikkerne tændes felt for felt (mellemrummene forbliver mørke)
        let total = LCDGrid.cols * 5
        let lit = Int(Double(total) * progress)
        if lit > 0 {
            for k in 0..<lit {
                let col = k / 5, rx = k % 5
                for ry in 5...6 {
                    p.addRect(CGRect(x: LCDGrid.x(col) + CGFloat(rx) * LCDGrid.dot,
                                     y: LCDGrid.y(7) + CGFloat(ry) * LCDGrid.dot,
                                     width: LCDGrid.dotSize, height: LCDGrid.dotSize))
                }
            }
        }
        return p
    }

    /// L/R: 14 blokke pr. kanal
    private func addVU(_ p: inout Path) {
        let n = eqCols - 2
        let s = meter.spectrum
        let l = s.count >= SpectrumAnalyzer.outputs ? s[SpectrumAnalyzer.bands] : 0
        let r = s.count >= SpectrumAnalyzer.outputs ? s[SpectrumAnalyzer.bands + 1] : 0
        for (row, v) in [(0, l), (1, r)] {
            let k = Int((Float(n) * v).rounded())
            let bar = (row == 0 ? "L " : "R ") + String(repeating: LCDFont.block, count: max(0, min(n, k)))
            LCDGrid.addText(&p, bar, col: rightCol, row: row)
        }
    }

    /// 16 søjler fra underkanten af linje 5; 0 dB = halvvejs (tre felter)
    private func addEQ(_ p: inout Path) {
        let total = eqRows * 7
        let zero = total / 2
        for (b, g) in eq.gains.prefix(eqCols).enumerated() {
            let n = max(1, min(total, zero + Int((g / EQSettings.range * Float(zero)).rounded())))
            for i in (total - n)..<total {
                LCDGrid.addDotRow(&p, col: rightCol + b, row: i / 7, ry: i % 7)
            }
        }
    }

    // MARK: klik og træk

    private var hitAreas: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if eq.showEQ {
                eqDragArea
                tapCell(col: rightCol, row: 6, width: 2) { eq.showEQ = false }
                    .accessibilityLabel("show vu meter")
                tapCell(col: rightCol + eqCols - 4, row: 6, width: 4) { eq.flat() }
                    .accessibilityLabel("flat eq")
            } else {
                tapCell(col: rightCol, row: 5, width: 2) { eq.showEQ = true }
                    .accessibilityLabel("show equalizer")
            }
            seekArea
        }
    }

    private func tapCell(col: Int, row: Int, width: Int, action: @escaping () -> Void) -> some View {
        Rectangle().fill(Color.white.opacity(0.001))
            .frame(width: CGFloat(width) * LCDGrid.cell + 6, height: LCDGrid.line + 4)
            .offset(x: LCDGrid.x(col) - 3, y: LCDGrid.y(row) - 2)
            .onTapGesture(perform: action)
    }

    /// træk i søjlerne: båndet under markøren sættes efter højden
    private var eqDragArea: some View {
        let w = CGFloat(eqCols) * LCDGrid.cell
        let top = LCDGrid.y(0)
        let h = CGFloat(eqRows) * LCDGrid.line
        return Rectangle().fill(Color.white.opacity(0.001))
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        let band = Int(g.location.x / LCDGrid.cell)
                        guard band >= 0, band < eqCols else { return }
                        // 0 i bunden af linje 5, 1 i toppen af linje 0
                        let frac = Float(1 - min(1, max(0, g.location.y / h)))
                        eq.set(band, (frac * 2 - 1) * EQSettings.range)
                    }
            )
            .offset(x: LCDGrid.x(rightCol), y: top)
            .accessibilityLabel("equalizer, 16 bands")
    }

    /// track-baren: klik/træk for at spole
    private var seekArea: some View {
        let w = CGFloat(LCDGrid.cols) * LCDGrid.cell
        return Rectangle().fill(Color.white.opacity(0.001))
            .frame(width: w, height: LCDGrid.line)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onEnded { g in
                        guard !player.isLive, player.duration > 0 else { return }
                        player.seek(toFraction: Double(max(0, min(1, g.location.x / w))))
                    }
            )
            .offset(x: LCDGrid.x(0), y: LCDGrid.y(7))
            .accessibilityLabel("position")
    }

    // MARK: tekster

    private var progress: Double {
        guard player.duration > 0, !player.isLive else { return 0 }
        return min(1, max(0, meter.position / player.duration))
    }

    private var titleText: String {
        if let t = player.current { return t.title }
        if let s = player.currentStream { return player.streamTitle.isEmpty ? s.name : player.streamTitle }
        return "poly play"
    }

    private var artistText: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return s.name.lowercased() }
        return "choose a track"
    }

    private var albumText: String {
        if let t = player.current { return t.album.lowercased() }
        if let s = player.currentStream { return URL(string: s.url)?.host ?? "" }
        return ""
    }

    private var timeText: String {
        if player.isLive { return "live" }
        guard player.duration > 0 else { return "" }
        let left = max(0, player.duration - meter.position)
        return formatTime(player.duration) + " -" + formatTime(left)
    }

    private var trackText: String {
        if let tp = player.trackPosition { return String(format: "track %02d/%02d", tp.0, tp.1) }
        if player.currentStream != nil { return "stream" }
        return ""
    }

    /// "MP3" / "FLAC" / "ALAC"
    private var formatLine1: String {
        if player.errorText != nil { return "ERROR" }
        return (player.formatInfo.components(separatedBy: " · ").first ?? "").uppercased()
    }

    /// "320kbps 44.1khz" (+ bitdybde ved lossless)
    private var formatLine2: String {
        if let e = player.errorText { return e.lowercased() }
        let first = player.formatInfo.components(separatedBy: " · ").dropFirst()
        let second = player.formatInfo2.components(separatedBy: " · ")
            .filter { $0 != "stereo" && $0 != "mono" }
        return (Array(first) + second)
            .map { $0.replacingOccurrences(of: " ", with: "") }
            .joined(separator: " ")
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color.black)
            if let img = player.artwork {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 148, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x3a3c3f), Color(hex: 0x141516)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 148, height: 148)
                Circle().fill(Self.on.opacity(0.25)).frame(width: 64, height: 64).offset(x: 18, y: -11)
            }
        }
        .frame(width: 150, height: 150)
        .offset(x: -1, y: -1)
        .accessibilityLabel("cover")
    }
}

/// de slukkede prikker: alle felter kan anes svagt (tegnes kun én gang)
private struct GhostGrid: View {
    var body: some View {
        Canvas { ctx, _ in
            var p = Path()
            for row in 0..<(LCDGrid.rows - 1) {
                for col in 0..<LCDGrid.cols {
                    if row < 2 && col < 45 { continue }   // under den store tekst
                    for ry in 0..<7 { LCDGrid.addDotRow(&p, col: col, row: row, ry: ry) }
                }
            }
            // track-barens spor
            for col in 0..<LCDGrid.cols {
                for ry in 5...6 { LCDGrid.addDotRow(&p, col: col, row: LCDGrid.rows - 1, ry: ry) }
            }
            ctx.fill(p, with: .color(DisplayView.ghost))
        }
        .allowsHitTesting(false)
        .drawingGroup()
    }
}
