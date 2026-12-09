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
            .replacingOccurrences(of: "…", with: "...").replacingOccurrences(of: "−", with: "-")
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

// MARK: - prikker

/// prikkerne samles som rektangler og fyldes hver for sig.
/// (én stor sti med tusindvis af små firkanter gav på nogle Macs en lys vandret streg,
/// når kantudjævningen "løb sammen" mellem prikrækkerne – fx i L/R-meteret ved bas)
struct LCDDots {
    var rects: [CGRect] = []
    mutating func addRect(_ r: CGRect) { rects.append(r) }

    /// samlet sti (kun til glødet, hvor små unøjagtigheder ikke ses)
    var path: Path {
        var p = Path()
        p.addRects(rects)
        return p
    }

    func fill(_ ctx: GraphicsContext, _ color: Color) {
        let shading = GraphicsContext.Shading.color(color)
        for r in rects { ctx.fill(Path(r), with: shading) }
    }
}

// MARK: - lcd-gitteret

struct LCDGrid {
    static let cols = 64
    static let rows = 8                 // linje 7 = track-bar
    static let x0: CGFloat = 188        // flugter så VU starter under "favourite streams"
    static let y0: CGFloat = 30
    static let cell: CGFloat = 10.8     // 6 prikker à 1.8
    static let line: CGFloat = 16.2     // 7 prikker + 2 prikkers luft
    static let dot: CGFloat = 1.8
    static let dotSize: CGFloat = 1.5

    static func x(_ col: Int) -> CGFloat { x0 + CGFloat(col) * cell }
    /// de tre små tekstlinjer (3-5) får en prik ekstra luft imellem sig; linje 2 og 6 er tomme
    static func y(_ row: Int) -> CGFloat {
        y0 + CGFloat(row) * line + (row == 3 ? -dot : row == 5 ? dot : 0)
            + (row >= 3 ? 8 : 0)
    }

    /// lille tekst: ét tegn pr. felt
    static func addText(_ p: inout LCDDots, _ s: String, col: Int, row: Int) {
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
    static func addBigText(_ p: inout LCDDots, _ s: String, col: Int, row: Int) {
        let pitch = bigPitch, size = bigDot
        // de store tegn ligger på blokkens eget gitter (4 px), så de flugter med blokkens prikker
        let ox0 = x(col), oy = bigY(row)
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

    /// alle 5x7 prikker for n store tegn (de slukkede "ruder")
    static func addBigGhost(_ p: inout LCDDots, chars n: Int, col: Int, row: Int) {
        let pitch = bigPitch, size = bigDot
        let ox0 = x(col), oy = bigY(row)
        for i in 0..<n {
            for ry in 0..<7 {
                for rx in 0..<5 {
                    p.addRect(CGRect(x: ox0 + CGFloat(i * 6 + rx) * pitch, y: oy + CGFloat(ry) * pitch,
                                     width: size, height: size))
                }
            }
        }
    }

    /// venstre kant af de store tegn (de ligger på et 4 px gitter)
    static func bigX(_ col: Int) -> CGFloat { x(col) }
    /// de store tegn står midt i højden på de to linjer, de fylder (samme top og bund som vu-meteret)
    static func bigY(_ row: Int) -> CGFloat { y(row) + 0.6 }

    static let bigPitch: CGFloat = 4
    static let bigDot: CGFloat = 3.36

    /// tændt blok bag tæller og titel (som markeringen på mpc1000). Den har samme opløsning som
    /// de store tegn, så den inverterede tekst er præcis de prikker, der mangler i blokken.
    static func addBlock(_ p: inout LCDDots) {
        let ox = x(0), oy = y(0) + 2.2
        let cols = Int(((x(44) - ox) / bigPitch).rounded(.down))
        for j in -1...7 {
            for i in -1..<cols {
                p.addRect(CGRect(x: ox + CGFloat(i) * bigPitch, y: oy + CGFloat(j) * bigPitch,
                                 width: bigDot, height: bigDot))
            }
        }
    }

    /// én prikrække (5 prikker) i et felt
    static func addDotRow(_ p: inout LCDDots, col: Int, row: Int, ry: Int) {
        let oy = y(row) + CGFloat(ry) * dot
        for rx in 0..<5 {
            p.addRect(CGRect(x: x(col) + CGFloat(rx) * dot, y: oy, width: dotSize, height: dotSize))
        }
    }
}

// MARK: - farver: de udskiftnings-lcd'er folk sætter i deres gamle akai'er

enum LCDPalette: String, CaseIterable {
    case green, red, blue, white, arctic, yellow, oled

    /// baggrund, tændte prikker, slukkede prikker, glød
    var colors: (bg: UInt32, on: UInt32, ghost: UInt32, glow: Double) {
        switch self {
        case .green:  return (0x0a0d05, 0xcbec3c, 0x151b09, 0.45)   // gulgrøn (som mpc1000) på sort
        case .yellow: return (0xcde82c, 0x1d2a0a, 0xbcd626, 0.00)   // mpc1000: mørk skrift på gulgrøn
        case .red:    return (0x0c0403, 0xff1e14, 0x230806, 0.60)   // kraftig rød på sort
        case .blue:   return (0x232c78, 0xc0ccff, 0x2e3889, 0.30)   // lyseblå på dybblå (mpc1000 / mpc60 mk2 / 3000)
        case .white:  return (0x060707, 0xf2f4f3, 0x131515, 0.35)   // hvid på sort
        case .arctic: return (0xdfe4e3, 0x16191b, 0xcfd5d4, 0.00)   // sort på hvid
        case .oled:   return (0x03080a, 0x78e6f0, 0x071619, 0.60)   // denon-lyseblå vfd på sort
        }
    }

    var next: LCDPalette {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }
}

/// de færdige farver efter kontrastknappen (som på akai s1000)
struct LCDColors: Equatable {
    var bg: Color, on: Color, ghost: Color, glow: Double

    init(_ palette: LCDPalette, contrast: Double) {
        let c = palette.colors
        let k = max(0, min(1, contrast))
        // større udsving hele vejen rundt (som en rigtig lcd-kontrast):
        // nede i bunden flyder baggrund og skrift næsten sammen og de slukkede prikker står tydeligt frem
        let lift = max(0, 0.5 - k) * 1.1
        var bg = Self.mix(c.bg, c.on, lift)
        var ghost = Self.mix(c.ghost, c.on, lift * 1.25)
        var on = Self.mix(bg, c.on, 0.2 + 0.8 * min(1, k / 0.5))
        // oppe i toppen: sort baggrund, de slukkede prikker forsvinder, skriften bliver skarpere og lysere
        let deep = max(0, k - 0.5) * 2
        // lyse displays (sort på hvid, gulgrøn): baggrunden bliver lysere og skriften mørkere i stedet
        let light = Self.lum(c.bg) > 0.5
        bg = Self.mix(bg, light ? 0xffffff : 0x000000, deep * (light ? 0.35 : 0.9))
        ghost = Self.mix(ghost, bg, deep * 0.85)
        on = Self.mix(on, light ? 0x000000 : 0xffffff, deep * (light ? 0.4 : 0.18))
        // denon-lyseblå: farven holdes ren (ikke hvidere i toppen), så den står som i eksemplet
        if palette == .oled { on = Self.mix(bg, c.on, 0.2 + 0.8 * min(1, k / 0.5)) }
        self.bg = Color(hex: bg)
        self.on = Color(hex: on)
        self.ghost = Color(hex: ghost)
        self.glow = c.glow * (0.15 + 1.35 * k)
    }

    private static func lum(_ v: UInt32) -> Double {
        (0.3 * Double((v >> 16) & 0xff) + 0.59 * Double((v >> 8) & 0xff) + 0.11 * Double(v & 0xff)) / 255
    }

    private static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        let t = max(0, min(1, t))
        func ch(_ v: UInt32, _ s: UInt32) -> Double { Double((v >> s) & 0xff) }
        var out: UInt32 = 0
        for s in [16, 8, 0] as [UInt32] {
            let v = ch(a, s) + (ch(b, s) - ch(a, s)) * t
            out |= UInt32(max(0, min(255, v.rounded()))) << s
        }
        return out
    }
}

// MARK: - mpc-displayet (kun visuelt: ingen eq her)

struct MPCDisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter
    @AppStorage("lcdColor") private var lcdColor = LCDPalette.green.rawValue
    @AppStorage("lcdContrast") private var lcdContrast = 0.6
    @AppStorage("lcdLegends") private var showLegends = false
    @AppStorage("mpcVUMode") private var vuMode = 0      // 0 lcd · 1 farvede prikker · 2 farvede linjer

    static let width: CGFloat = PolyPlayApp.size.width - 56
    static let height: CGFloat = 180

    private var colors: LCDColors {
        LCDColors(LCDPalette(rawValue: lcdColor) ?? .green, contrast: lcdContrast)
    }

    // sektionerne (kolonner)
    static let leftCol = 0, infoCol = 16, rightCol = 45
    static let vuBlocks = 14

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(colors.bg)
            // svagt skær i glasset
            RoundedRectangle(cornerRadius: 4).fill(Color.white.opacity(0.025))
                .frame(height: Self.height * 0.42)
            cover.offset(x: 16, y: 16)
            GhostGrid(color: colors.ghost).equatable()
            // faste tekster: tegnes kun om når de ændrer sig. Den gamle tekst hænger et øjeblik
            // efter (lcd-efterglød), mens den nye kommer frem
            LCDTextLayer(lines: staticLines, colors: colors).equatable()
                .id(staticLines.map(\.text).joined(separator: "|"))
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.08)),
                                        removal: .opacity.animation(.easeIn(duration: 0.18))))
            // lange stream-titler ruller tegn for tegn hen over de store felter
            if let roll = rollingTitle {
                TimelineView(.periodic(from: Date(), by: Self.rollStep)) { tl in
                    let once = player.currentStream == nil
                    let done = once && (rollStart.map { tl.date.timeIntervalSince($0) >= Self.rollOnceLength(roll) } ?? true)
                    LCDTextLayer(lines: [LCDLine(col: Self.infoCol, row: 0,
                                                 text: done ? LCDFont.fit(roll, Self.titleChars)
                                                     : Self.window(roll, at: tl.date, from: once ? rollStart : nil),
                                                 big: true)],
                                 colors: colors).equatable()
                }
            }
            // klik på titlen: rul én gang til
            Color.clear
                .frame(width: LCDGrid.x(Self.infoCol + 2 * Self.titleChars) - LCDGrid.x(Self.infoCol), height: 34)
                .contentShape(Rectangle())
                .offset(x: LCDGrid.x(Self.infoCol), y: LCDGrid.y(0))
                .onTapGesture { rollStart = Date() }
            // hurtige værdier: tæller, tid, vu og track-bar – kun når et tegn/en blok/en prik skifter
            // tre selvstændige lag, så hvert kun tegnes om når netop dets indhold skifter:
            // tæller/tid (1 gang i sekundet), l/r-blokke og track-baren (ét felt ad gangen)
            LCDClockLayer(counter: LCDFont.fit(formatTime(meter.position), 7),
                          time: LCDFont.fit(timeText, 14), colors: colors).equatable()
            LCDMeterLayer(vuL: vuHeld.0, vuR: vuHeld.1,
                          peakL: vuMode == 0 ? 0 : vuSampler.peak[0], peakR: vuMode == 0 ? 0 : vuSampler.peak[1],
                          mode: vuMode, colors: colors).equatable()
            // klik på vu-meteret: lcd-blokke → farvede prikker → farvede linjer
            Color.clear
                .frame(width: LCDGrid.x(Self.rightCol + 2 + Self.vuBlocks) - LCDGrid.x(Self.rightCol), height: 34)
                .contentShape(Rectangle())
                .offset(x: LCDGrid.x(Self.rightCol), y: LCDGrid.y(0))
                .onTapGesture { vuMode = (vuMode + 1) % 3 }
            LCDProgressLayer(dots: progressDots, colors: colors).equatable()
            seekArea
            if booting {
                bootLayer
            }
            // de orange titler er trykt i glasset: de lyser fra start, og resten ruller på bagefter
            if showLegends { LCDLegends().equatable() }
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .onAppear {
            rollStart = Date()
            if bootStart == nil { bootStart = Date() }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.bootLength + 0.05) { bootDone = true }
        }
        .onChange(of: player.current) { _ in rollStart = Date() }      // nyt nummer: titlen ruller én gang
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x9a9c99), lineWidth: 1))
    }

    // MARK: opstart: "POLY PLAY V1.0 LOADING" med prikker der tæller op, som en mpc/sampler

    static let loadLength = 1.9          // "loading" står lidt længere
    static let bootLength = 2.75        // derefter ruller tælleren på plads (lufthavnstavle), så kommer teksten
    @State private var bootStart: Date? = nil
    @State private var bootDone = false
    private var booting: Bool { !bootDone }

    private var bootLayer: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4).fill(colors.bg)
            GhostGrid(color: colors.ghost).equatable()
            TimelineView(.periodic(from: Date(), by: 0.05)) { tl in
                let el = tl.date.timeIntervalSince(bootStart ?? tl.date)
                if el < Self.loadLength {
                    let dots = String(repeating: ".", count: min(6, Int(el / 0.22)))
                    LCDTextLayer(lines: [LCDLine(col: Self.infoCol, row: 0, text: "POLY PLAY", big: true),
                                         LCDLine(col: Self.infoCol, row: 3, text: "V1.0"),
                                         LCDLine(col: Self.infoCol, row: 4, text: "LOADING" + dots)],
                                 colors: colors)
                } else {
                    LCDTextLayer(lines: [LCDLine(col: Self.leftCol, row: 0,
                                                 text: Self.flap(LCDFont.fit(formatTime(meter.position), 7),
                                                                 el - Self.loadLength),
                                                 big: true)],
                                 colors: colors)
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// lufthavnstavle: hvert tegn bladrer gennem cifre og falder på plads et ad gangen
    static func flap(_ target: String, _ t: Double) -> String {
        let tick = Int(t / 0.05)
        return String(target.enumerated().map { i, ch in
            if ch == " " || ch == ":" || t >= 0.12 + Double(i) * 0.13 { return ch }
            return Character(String((tick * 7 + i * 3) % 10))
        })
    }

    // MARK: "DISK"-lampen: blinker mens en fil læses eller et cover hentes

    private var diskLamp: some View {
        let active = Date().timeIntervalSince(player.diskActivity) < 0.8
        return Group {
            if active {
                TimelineView(.periodic(from: Date(), by: 0.09)) { tl in
                    let on = Int(tl.date.timeIntervalSinceReferenceDate / 0.09) % 2 == 0
                        && tl.date.timeIntervalSince(player.diskActivity) < 0.8
                    LCDTextLayer(lines: on ? [LCDLine(col: Self.rightCol + 13, row: 6, text: "DISK")] : [],
                                 colors: colors)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: indhold

    /// plads til 12 store tegn i titlen
    static let titleChars = 12
    static let rollStep: TimeInterval = 0.32

    /// streams: lange titler ruller hele tiden. Numre fra albums ruller én gang, når de starter
    /// (og igen ved klik på titlen) – derefter står titlen afkortet med punktum.
    @State private var rollStart: Date? = nil
    private var rollingTitle: String? {
        let t = LCDFont.clean(titleText.uppercased())
        guard t.count > Self.titleChars else { return nil }
        if player.currentStream != nil { return t }
        guard let st = rollStart, Date().timeIntervalSince(st) < Self.rollOnceLength(t) else { return nil }
        return t
    }
    static func rollOnceLength(_ t: String) -> TimeInterval { Double(t.count + 4) * rollStep }

    /// 12 tegn af den rullende titel; teksten går rundt med lidt luft imellem
    static func window(_ text: String, at date: Date, from: Date? = nil) -> String {
        let chars = Array(text + "    ")
        let ref = from.map { date.timeIntervalSince($0) } ?? date.timeIntervalSinceReferenceDate
        let start = Int(max(0, ref) / rollStep) % chars.count
        return String((0..<titleChars).map { chars[(start + $0) % chars.count] })
    }

    private var staticLines: [LCDLine] {
        [
            LCDLine(col: Self.infoCol, row: 0,
                    text: rollingTitle == nil ? LCDFont.fit(titleText.uppercased(), Self.titleChars) : "", big: true),
            LCDLine(col: Self.leftCol, row: 4, text: LCDFont.fit(trackText, 14)),
            LCDLine(col: Self.infoCol, row: 3, text: LCDFont.fit(artistText, 28)),
            LCDLine(col: Self.infoCol, row: 4, text: LCDFont.fit(albumText, 28)),
            LCDLine(col: Self.infoCol, row: 5, text: LCDFont.fit(player.nextText, 28)),
            LCDLine(col: Self.rightCol, row: 3, text: LCDFont.fit(formatLines.0, 19)),
            LCDLine(col: Self.rightCol, row: 4, text: LCDFont.fit(formatLines.1, 19)),
            LCDLine(col: Self.rightCol, row: 5, text: LCDFont.fit(formatLines.2, 19)),
        ]
    }

    /// som på en mpc er lcd'et lidt langsomt: L/R opdateres kun 12 gange i sekundet (holdes imellem)
    static let vuRate: Double = 30
    @State private var vuSampler = VUSampler()

    private var vuHeld: (Int, Int) {
        let tick = Int(Date().timeIntervalSinceReferenceDate * Self.vuRate)
        if tick != vuSampler.tick {
            vuSampler.tick = tick
            vuSampler.l = vuCount(SpectrumAnalyzer.bands)
            vuSampler.r = vuCount(SpectrumAnalyzer.bands + 1)
            // peak: står ca. 1 sek., falder så en prik-søjle ad gangen
            let now = Date().timeIntervalSinceReferenceDate
            for (v, i) in [(vuSampler.l, 0), (vuSampler.r, 1)] {
                if v >= vuSampler.peak[i] { vuSampler.peak[i] = v; vuSampler.peakAt[i] = now }
                else if now - vuSampler.peakAt[i] > 1.0 { vuSampler.peak[i] = max(v, vuSampler.peak[i] - 1) }
            }
        }
        if player.state != .playing { vuSampler.l = 0; vuSampler.r = 0; vuSampler.peak = [0, 0] }
        return (vuSampler.l, vuSampler.r)
    }

    private func vuCount(_ i: Int) -> Int {
        let s = meter.spectrum
        guard s.count > i, player.state == .playing else { return 0 }
        // hele blokke
        return max(0, min(Self.vuBlocks, Int((Float(Self.vuBlocks) * s[i]).rounded()))) * 5
    }

    /// track-baren går en prik frem ad gangen (5 prikker pr. felt; mellemrummene forbliver mørke)
    private var progressDots: Int {
        guard player.duration > 0, !player.isLive else { return 0 }
        let f = min(1, max(0, meter.position / player.duration))
        return Int(Double(LCDGrid.cols * 5) * f)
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

    // streams: titlen stort, kunstneren småt nedenunder og stationen under den
    private var titleText: String {
        if let t = player.current { return t.title }
        if let s = player.currentStream {
            if let p = player.streamParts { return p.title }
            return player.streamTitle.isEmpty ? s.name : player.streamTitle
        }
        return "poly play"
    }

    private var artistText: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return player.streamParts?.artist ?? s.name.lowercased() }
        return "choose a track"
    }

    private var albumText: String {
        if let t = player.current { return t.album.lowercased() }
        if let s = player.currentStream {
            return player.streamParts != nil ? s.name.lowercased() : (URL(string: s.url)?.host ?? "")
        }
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

    /// tre linjer: "MP3" / "320kbps" / "44.1khz" (wav og lossless: "WAV" / "44.1khz" / "16bit")
    private var formatLines: (String, String, String) {
        if let e = player.errorText { return ("ERROR", e.lowercased(), "") }
        let codec = (player.formatInfo.components(separatedBy: " · ").first ?? "").uppercased()
        let first = player.formatInfo.components(separatedBy: " · ").dropFirst()
        let second = player.formatInfo2.components(separatedBy: " · ")
            .filter { $0 != "stereo" && $0 != "mono" }
        let parts = (Array(first) + second)
            .map { $0.replacingOccurrences(of: " ", with: "") }
            .filter { !$0.isEmpty }
        let a = parts.first ?? ""
        let b = parts.dropFirst().joined(separator: " ")
        return (codec, a, b)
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
            } else if player.isLive {
                // stream uden cover: stille, flydende farveforløb
                StreamGradientView(key: player.currentStream?.url ?? "")
                    .frame(width: 148, height: 148)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x3a3c3f), Color(hex: 0x141516)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 148, height: 148)
                Circle().fill(Color.white.opacity(0.18)).frame(width: 64, height: 64).offset(x: 18, y: -11)
            }
        }
        .frame(width: 150, height: 150)
        .offset(x: -1, y: -1)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { VisualsController.shared.fullscreenNow() }
        .onTapGesture { VisualsController.shared.startManual() }
        .accessibilityLabel("cover · click for visuals")
    }
}

/// holder L/R-værdierne mellem lcd-opdateringerne
final class VUSampler {
    var peak = [0, 0]
    var peakAt = [0.0, 0.0]
    var tick = -1
    var l = 0
    var r = 0
}

struct LCDLine: Equatable {
    var col: Int
    var row: Int
    var text: String
    var big = false
}

/// tænd prikkerne for en sti, med et svagt glød
private func drawLit(_ ctx: GraphicsContext, _ dots: LCDDots, _ colors: LCDColors) {
    if colors.glow > 0.01 {
        let path = dots.path
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: 1.6))
            l.opacity = colors.glow
            l.fill(path, with: .color(colors.on))
        }
    }
    dots.fill(ctx, colors.on)
}

/// faste tekstlinjer (titel, kunstner, album, næste, format)
private struct LCDTextLayer: View, Equatable {
    var lines: [LCDLine]
    var colors: LCDColors
    var block = false
    var body: some View {
        Canvas { ctx, _ in
            if block {
                var b = LCDDots()
                LCDGrid.addBlock(&b)
                drawLit(ctx, b, colors)
            }
            var lit = LCDDots(), cut = LCDDots()
            for l in lines {
                if l.big && block { LCDGrid.addBigText(&cut, l.text, col: l.col, row: l.row) }   // inverteret
                else if l.big { LCDGrid.addBigText(&lit, l.text, col: l.col, row: l.row) }
                else { LCDGrid.addText(&lit, l.text, col: l.col, row: l.row) }
            }
            drawLit(ctx, lit, colors)
            cut.fill(ctx, colors.bg)
        }
        .allowsHitTesting(false)
    }
}

/// tæller og tid
private struct LCDClockLayer: View, Equatable {
    var counter: String
    var time: String
    var colors: LCDColors

    var body: some View {
        Canvas { ctx, _ in
            var p = LCDDots()
            LCDGrid.addBigText(&p, counter, col: MPCDisplayView.leftCol, row: 0)
            LCDGrid.addText(&p, time, col: MPCDisplayView.leftCol, row: 3)
            drawLit(ctx, p, colors)
        }
        .allowsHitTesting(false)
    }
}

/// L/R-blokkene
private struct LCDMeterLayer: View, Equatable {
    var vuL: Int        // antal tændte prikkolonner (5 pr. blok)
    var vuR: Int
    var peakL = 0
    var peakR = 0
    var mode = 0        // 0 lcd · 1 farvede prikker · 2 farvede linjer
    var colors: LCDColors

    static let green = Color(hex: 0x9dff2e), orange = Color(hex: 0xffa400), red = Color(hex: 0xff2414)   // som rigtige lysdioder: gulgrøn, rav, rød
    /// blok 0-9 grøn, 10-11 orange, 12-13 rød
    static func zone(_ k: Int) -> Int { let b = k / 5; return b < 10 ? 0 : (b < 12 ? 1 : 2) }

    var body: some View {
        Canvas { ctx, _ in
            var p = LCDDots()
            let c0 = MPCDisplayView.rightCol
            LCDGrid.addText(&p, "L", col: c0, row: 0)
            LCDGrid.addText(&p, "R", col: c0, row: 1)
            if mode == 0 {
                for (row, n) in [(0, vuL), (1, vuR)] {
                    for k in 0..<max(0, n) {
                        let col = c0 + 2 + k / 5, rx = k % 5
                        for ry in 0..<7 {
                            p.addRect(CGRect(x: LCDGrid.x(col) + CGFloat(rx) * LCDGrid.dot,
                                             y: LCDGrid.y(row) + CGFloat(ry) * LCDGrid.dot,
                                             width: LCDGrid.dotSize, height: LCDGrid.dotSize))
                        }
                    }
                }
                p.fill(ctx, colors.on)
                return
            }
            p.fill(ctx, colors.on)
            // farvet: grøn → orange → rød, med peak der hænger
            var zones = [LCDDots(), LCDDots(), LCDDots()]
            let total = MPCDisplayView.vuBlocks * 5
            if mode == 2 {
                // linjer: 56 tynde lodrette streger jævnt hen over hele meteret (ingen bloksprings),
                // de slukkede står svagt i deres egen farve
                let n = 56
                let x0 = LCDGrid.x(c0 + 2)
                let span = LCDGrid.x(c0 + 2 + MPCDisplayView.vuBlocks - 1) + 5 * LCDGrid.dot - x0
                var ghosts = [LCDDots(), LCDDots(), LCDDots()]
                for (row, v, pk) in [(0, vuL, peakL), (1, vuR, peakR)] {
                    let lit = Int((Double(v) / Double(total) * Double(n)).rounded())
                    let pkl = Int((Double(pk) / Double(total) * Double(n)).rounded())
                    for k in 0..<n {
                        let z = Self.zone(k * total / n)
                        let r = CGRect(x: x0 + CGFloat(k) / CGFloat(n) * span, y: LCDGrid.y(row),
                                       width: 1.1, height: 6 * LCDGrid.dot + LCDGrid.dotSize)
                        if k < lit || (pkl > 0 && (k == pkl - 1 || k == pkl - 2)) { zones[z].addRect(r) } else { ghosts[z].addRect(r) }
                    }
                }
                for (i, c) in [Self.green, Self.orange, Self.red].enumerated() {
                    ghosts[i].fill(ctx, c.opacity(0.12))
                    if zones[i].rects.isEmpty { continue }
                    let path = zones[i].path
                    ctx.drawLayer { l in
                        l.addFilter(.blur(radius: 1.8)); l.opacity = 0.6
                        l.fill(path, with: .color(c))
                    }
                    zones[i].fill(ctx, c)
                }
                return
            }
            for (row, n, pk) in [(0, vuL, peakL), (1, vuR, peakR)] {
                for k in 0..<total where k < n || (pk > 0 && (k == pk - 1 || k == pk - 2)) {
                    let col = c0 + 2 + k / 5, rx = k % 5
                    let x = LCDGrid.x(col) + CGFloat(rx) * LCDGrid.dot
                    if mode == 2 {
                        // linjer: én sammenhængende lodret streg pr. prik-søjle
                        zones[Self.zone(k)].addRect(CGRect(x: x, y: LCDGrid.y(row), width: LCDGrid.dotSize,
                                                          height: 6 * LCDGrid.dot + LCDGrid.dotSize))
                    } else {
                        for ry in 0..<7 {
                            zones[Self.zone(k)].addRect(CGRect(x: x, y: LCDGrid.y(row) + CGFloat(ry) * LCDGrid.dot,
                                                              width: LCDGrid.dotSize, height: LCDGrid.dotSize))
                        }
                    }
                }
            }
            for (i, c) in [Self.green, Self.orange, Self.red].enumerated() where !zones[i].rects.isEmpty {
                let path = zones[i].path
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: 1.8))
                    l.opacity = 0.6
                    l.fill(path, with: .color(c))
                }
                zones[i].fill(ctx, c)
            }
        }
        .allowsHitTesting(false)
    }
}

/// linje 7: track-baren, prik for prik; mellemrummene mellem felterne forbliver mørke
private struct LCDProgressLayer: View, Equatable {
    var dots: Int
    var colors: LCDColors

    var body: some View {
        Canvas { ctx, _ in
            var p = LCDDots()
            for k in 0..<max(0, min(LCDGrid.cols * 5, dots)) {
                let col = k / 5, rx = k % 5
                for ry in 3...6 {
                    p.addRect(CGRect(x: LCDGrid.x(col) + CGFloat(rx) * LCDGrid.dot,
                                     y: LCDGrid.y(LCDGrid.rows - 1) + CGFloat(ry) * LCDGrid.dot,
                                     width: LCDGrid.dotSize, height: LCDGrid.dotSize))
                }
            }
            drawLit(ctx, p, colors)
        }
        .allowsHitTesting(false)
    }
}

/// de slukkede prikker: alle felter kan anes svagt (tegnes kun én gang)
private struct GhostGrid: View, Equatable {
    var color: Color
    var body: some View {
        Canvas { ctx, _ in
            var p = LCDDots()
            // kun de aktive felter har ruder; tomme rækker (2 og 6) og mellemrummene
            // mellem sektionerne står mørke, så man kan se at de ikke er i brug
            let gaps: Set<Int> = [14, 15, 44]
            for row in [0, 1, 3, 4, 5] {
                for col in 0..<LCDGrid.cols where !gaps.contains(col) {
                    if row < 2 && col < MPCDisplayView.rightCol { continue }   // her ligger de store tegn
                    for ry in 0..<7 { LCDGrid.addDotRow(&p, col: col, row: row, ry: ry) }
                }
            }
            // ruder bag de store tegn: tæller og titel
            LCDGrid.addBigGhost(&p, chars: 7, col: MPCDisplayView.leftCol, row: 0)
            LCDGrid.addBigGhost(&p, chars: MPCDisplayView.titleChars, col: MPCDisplayView.infoCol, row: 0)
            // track-barens spor
            for col in 0..<LCDGrid.cols {
                for ry in 3...6 { LCDGrid.addDotRow(&p, col: col, row: LCDGrid.rows - 1, ry: ry) }
            }
            p.fill(ctx, color)
        }
        .allowsHitTesting(false)
        .drawingGroup()
    }
}


/// faste orange titler trykt i glasset (som på Denon-afspillere)
private struct LCDLegends: View, Equatable {
    static let orange = Color(hex: 0xff961e)
    static let db: [(Double, String)] = [(0, "-40"), (0.25, "-20"), (0.45, "-10"), (0.6, "-6"),
                                         (0.71, "-3"), (0.79, "0"), (0.86, "+3"), (1, "OVER")]

    var body: some View {
        let top = LCDGrid.bigY(0) - 14.2      // samme afstand ned til teksten i alle sektioner
        let mid = LCDGrid.y(3) - 14.2
        let c = MPCDisplayView.rightCol
        let vu0 = LCDGrid.x(c + 2)
        let span = 14 * LCDGrid.cell - LCDGrid.cell + 5 * LCDGrid.dot
        ZStack(alignment: .topLeading) {
            label("MIN  SEC", LCDGrid.bigX(MPCDisplayView.leftCol), top)
            label("TITLE", LCDGrid.bigX(MPCDisplayView.infoCol), top)
            label("dB", LCDGrid.x(c), top)
            ForEach(Self.db, id: \.1) { f, t in
                let x = vu0 + CGFloat(f) * span
                Text(t).font(.system(size: 6.8, weight: .bold))
                    .fixedSize()
                    .frame(width: 30)
                    .offset(x: x - 15, y: top)
                Rectangle().frame(width: 0.6, height: 2)
                    .offset(x: x, y: top + 8.6)
            }
            label("TOTAL   REMAIN", LCDGrid.x(MPCDisplayView.leftCol), mid)
            label("ARTIST / ALBUM", LCDGrid.x(MPCDisplayView.infoCol), mid)
            label("FORMAT", LCDGrid.x(c), mid)
            label("TRACK", LCDGrid.x(MPCDisplayView.leftCol), LCDGrid.y(7) + 3 * LCDGrid.dot - 14.2)
        }
        .foregroundColor(Self.orange)
        .shadow(color: Self.orange.opacity(0.6), radius: 1.5)
        .allowsHitTesting(false)
    }

    private func label(_ t: String, _ x: CGFloat, _ y: CGFloat) -> some View {
        // en anelse til venstre, så bogstavets kant (ikke tekstfeltets) flugter med prikkerne
        Text(t).font(.system(size: 6.8, weight: .bold)).fixedSize().offset(x: x - 0.6, y: y)
    }
}
