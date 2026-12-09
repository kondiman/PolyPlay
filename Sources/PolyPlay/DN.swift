import SwiftUI
import AppKit

// MARK: - PP-990R: lys broadcast-maskine efter denon dn-990r.
// azurblå vfd, firkantede grå taster i plader, rød power, grøn lysende play, hvid stdby/cue,
// stor cylinder (træk = spol, ⌥-træk = volumen).

enum DNC {
    static let az = Color(hex: 0x86dcff)          // vu-meteret
    static let azw = Color(hex: 0xd9f3ff)         // tekst og tal: lysblå, næsten hvid
    static let azOff = Color(hex: 0x1a2830)
    static let or = Color(hex: 0xff7a2a)
    static let orOff = Color(hex: 0x3a1d12)
    static let text = Color(hex: 0x141414)
    static let plate = Color(hex: 0x9f9e98)
    static let plateIn = Color(hex: 0xb9b8b2)
    static let capTop = LinearGradient(stops: [.init(color: Color(hex: 0xdedbd5), location: 0),
                                               .init(color: Color(hex: 0xcbc8c2), location: 0.85),
                                               .init(color: Color(hex: 0xb6b3ad), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
}

private func dnLabel(_ s: String, _ size: CGFloat = 14) -> some View {
    Text(s).font(Theme.font(size, .bold)).foregroundColor(DNC.text).fixedSize()
}

// MARK: - header: luftriller og eject

struct DNVents: View {
    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<26, id: \.self) { _ in
                Capsule().fill(Color(hex: 0x2b2c2b))
                    .frame(width: 5, height: 45)
                    .overlay(Capsule().stroke(Color(hex: 0xcfcec8), lineWidth: 0.8))
            }
        }
    }
}

struct DNEjectKey: View {
    var action: () -> Void
    @State private var down = false
    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            dnLabel("⏏ EJECT", 13)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(hex: 0x8a8984)).frame(width: 56, height: 56)
                Rectangle().fill(Color(hex: 0x55544f)).frame(width: 52, height: 52).offset(x: 2, y: 2)
                // klodsen stikker ud: synlig side forneden og til højre
                Rectangle().fill(Color(hex: 0x8f8d87)).frame(width: 44, height: 44).offset(x: 10, y: 10)
                Rectangle().fill(DNC.capTop).frame(width: 44, height: 42).offset(x: 6, y: down ? 9 : 6)
            }
            .frame(width: 56, height: 56)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in down = true }
                .onEnded { _ in down = false; action() })
        }
    }
}

/// hylden over displayet med MUSIC PLAYER og PP-990R
struct DNLedge: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            HStack {
                dnLabel("MUSIC PLAYER", 17)
                Spacer()
                dnLabel("PP-990R", 17)
            }
        }
        .frame(height: 22)
    }
}

/// den fremspringende kant tværs over fronten (tegnes i fuld bredde)
struct DNStep: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color(hex: 0xfbfaf7)).frame(height: 2)
            Rectangle().fill(LinearGradient(colors: [Color(hex: 0xc9c8c2), Color(hex: 0x9c9b95)], startPoint: .top, endPoint: .bottom))
                .frame(height: 9)
            Rectangle().fill(Color(hex: 0x6f6e69)).frame(height: 1.2)
            Rectangle().fill(LinearGradient(colors: [Color.black.opacity(0.16), .clear], startPoint: .top, endPoint: .bottom))
                .frame(height: 12)
        }
    }
}

// MARK: - vfd-byggeklodser

/// tekst med vfd-glød
private struct VFDText: View {
    var s: String
    var size: CGFloat
    var color: Color = DNC.azw
    var weight: Font.Weight = .medium
    var body: some View {
        Text(s).font(Theme.font(size, weight)).foregroundColor(color).lineLimit(1)
            .shadow(color: color.opacity(0.55), radius: 2.5)
    }
}

/// prik-matrix (5×7) med svagt synlige slukkede celler, som på vfd'et
private struct DotText: View {
    var text: String
    var dot: CGFloat
    var gap: CGFloat
    var cells = true
    var body: some View {
        let chars = Array(text)
        let pitch = dot + gap
        Canvas { ctx, _ in
            var off = Path(), on = Path()
            for (ci, ch) in chars.enumerated() {
                let g = LCDFont.glyphs[ch] ?? LCDFont.glyphs[Character(ch.lowercased())] ?? [0, 0, 0, 0, 0, 0, 0]
                for ry in 0..<7 {
                    for rx in 0..<5 {
                        let r = CGRect(x: CGFloat(ci * 6 + rx) * pitch, y: CGFloat(ry) * pitch, width: dot, height: dot)
                        if g[ry] & (0b10000 >> rx) != 0 { on.addRect(r) } else if cells && ch != " " { off.addRect(r) }
                    }
                }
            }
            ctx.fill(off, with: .color(Color(hex: 0x2a3640).opacity(0.55)))
            ctx.fill(on, with: .color(DNC.azw))
        }
        .frame(width: CGFloat(chars.count * 6) * pitch, height: 7 * pitch)
        .shadow(color: DNC.azw.opacity(0.5), radius: 2)
    }
}

// MARK: - displayet

struct DNDisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter
    @ObservedObject var power: PowerController
    @AppStorage("dnRemain") private var remain = false

    static let width: CGFloat = PolyPlayApp.size.width - 56
    static let height: CGFloat = 180
    private let lx: CGFloat = 196
    private var rx: CGFloat { Self.width - 190 }

    var body: some View {
        Group {
            if power.booting {
                TimelineView(.animation) { tl in content(tl.date) }
            } else {
                content(Date())
            }
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [Color(hex: 0x07090b), Color(hex: 0x101418)], startPoint: .top, endPoint: .bottom))
                Rectangle().fill(Color.white.opacity(0.03)).frame(height: Self.height * 0.38)
            }
        )
        // indramning: skrå kant ind mod glasset og en lys læbe hele vejen rundt
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 3)
            .fill(LinearGradient(colors: [Color(hex: 0x8e8d88), Color(hex: 0xb3b2ac), Color(hex: 0xd4d3cd)],
                                 startPoint: .top, endPoint: .bottom)))
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0xf6f5f1))
            .overlay(Rectangle().fill(Color(hex: 0xbdbcb6)).frame(height: 5), alignment: .bottom)
            .shadow(color: .black.opacity(0.12), radius: 2, y: 1))
        .padding(-10)
    }

    private func content(_ now: Date) -> some View {
        let lv = power.level(0.3, fade: 0.4, at: now)
        let lt = power.level(0.8, fade: 0.4, at: now)
        return ZStack(alignment: .topLeading) {
            Color.clear
            cover.offset(x: 16, y: 16).opacity(power.level(0.15, fade: 0.5, at: now))

            // TRACK + nummer (let kursiv, tynde segmenter)
            Group {
                VFDText(s: "TRACK", size: 10, weight: .bold).offset(x: lx, y: 18)
                SegmentDisplay(text: trackNo, height: 28, color: DNC.azw)
                    .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.087, d: 1, tx: 2.4, ty: 0))
                    .shadow(color: DNC.azw.opacity(0.5), radius: 2)
                    .offset(x: lx + 2, y: 36)
            }
            .opacity(lt)

            meterView(now).offset(x: lx + 80, y: 18).opacity(lv)

            Group {
                DotText(text: timeText, dot: 2.8, gap: 0.8)
                    .offset(x: lx + 14, y: 84)
                    .contentShape(Rectangle())
                    .onTapGesture { remain.toggle() }
                indicators.offset(x: lx + 300, y: 92)
                DotText(text: titleText, dot: 1.7, gap: 0.55, cells: false)
                    .frame(width: rx - lx - 30, alignment: .leading).clipped()
                    .offset(x: lx + 14, y: 132)
                rightColumn.offset(x: rx, y: 16)
            }
            .opacity(lt)
        }
    }

    // MARK: vu: aflange streger, orange OVER til sidst; ved tænd kører de én gang op og ned

    private static let segs = 22
    private func meterView(_ now: Date) -> some View {
        let w: CGFloat = rx - (lx + 80) - 30
        let n = Self.segs
        let sweep: Int? = {
            guard power.isOn else { return nil }
            let t = now.timeIntervalSince(power.onSince)
            guard t > 0.3, t < 1.0 else { return nil }
            let k = (t - 0.3) / 0.7
            return Int((k < 0.5 ? k * 2 : (1 - k) * 2) * Double(n))
        }()
        func lit(_ ch: Int) -> Int {
            if let sweep { return sweep }
            guard power.isOn, player.state == .playing else { return 0 }
            let s = meter.spectrum, i = SpectrumAnalyzer.bands + ch
            guard s.count > i else { return 0 }
            return max(0, min(n, Int((Float(n) * s[i]).rounded())))
        }
        let scale: [(String, CGFloat)] = [("-∞", 0.0), ("-50", 0.07), ("-40", 0.15), ("-30", 0.27), ("-20", 0.42),
                                          ("-16", 0.50), ("-10", 0.62), ("-6", 0.71), ("-4", 0.77), ("-2", 0.83), ("0", 0.89)]
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                VFDText(s: "dB", size: 9).offset(x: -26)
                ForEach(scale, id: \.0) { s in VFDText(s: s.0, size: 9).offset(x: s.1 * w) }
                VFDText(s: "OVER", size: 9, color: DNC.or, weight: .bold).offset(x: 0.93 * w)
            }
            .frame(height: 12)
            row("L", lit(0), w)
            row("R", lit(1), w)
        }
    }

    private func row(_ ch: String, _ lit: Int, _ w: CGFloat) -> some View {
        let n = Self.segs
        let sw = w / CGFloat(n)
        return HStack(spacing: 0) {
            VFDText(s: ch, size: 9, weight: .bold).frame(width: 26, alignment: .leading).offset(x: -26)
                .frame(width: 0)
            ForEach(0..<n, id: \.self) { i in
                let over = i >= n - 2
                let on = i < lit
                let col = over ? DNC.or : DNC.az
                RoundedRectangle(cornerRadius: 1)
                    .fill(on ? col : (over ? DNC.orOff : DNC.azOff))
                    .frame(width: sw - 4, height: 6)
                    .shadow(color: on ? col.opacity(0.7) : .clear, radius: 3)
                    .frame(width: sw, alignment: .leading)
            }
        }
        .frame(height: 10)
    }

    private var indicators: some View {
        let endMon = player.duration > 0 && player.duration - meter.position < 30 && player.state == .playing
        let blink = Int(Date().timeIntervalSinceReferenceDate * 2) % 2 == 0
        return HStack(spacing: 10) {
            VFDText(s: remain ? "REM" : "ELAP", size: 8.5, color: DNC.az, weight: .bold)
            ind("AUTO CUE", true)
            ind("END MON", endMon && blink)
            ind("CONT", !player.repeatAll || true)
        }
    }

    private func ind(_ s: String, _ on: Bool) -> some View {
        VFDText(s: s, size: 8.5, color: DNC.or, weight: .bold)
            .opacity(on ? 1 : 0.25)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(Rectangle().fill(on ? DNC.or.opacity(0.18) : DNC.orOff.opacity(0.6)))
    }

    private var rightColumn: some View {
        let parts = player.formatInfo.split(separator: " ").map(String.init)
        let codec = (parts.first ?? (player.isLive ? "STREAM" : "")).uppercased()
        return VStack(alignment: .leading, spacing: 4) {
            VFDText(s: codec, size: 22, weight: .semibold)
            VFDText(s: parts.dropFirst().joined(separator: " "), size: 12)
            VFDText(s: player.formatInfo2, size: 12)
            Spacer().frame(height: 14)
            VFDText(s: "NEXT", size: 9, weight: .bold).opacity(0.6)
            VFDText(s: player.nextText.replacingOccurrences(of: "next: ", with: "").lowercased(), size: 12)
                .frame(width: 170, alignment: .leading)
        }
    }

    // MARK: tekster

    private var trackNo: String {
        guard let tp = player.trackPosition else { return "--" }
        return String(format: "%02d", tp.0 % 100)
    }
    private var timeText: String {
        let p = remain ? max(0, player.duration - meter.position) : meter.position
        let m = Int(p) / 60, s = Int(p) % 60, f = Int(p * 75) % 75      // cd/md-billeder: 75 pr. sekund
        if player.isLive { return String(format: "%02dm %02ds", m, s) }
        return String(format: "%02dm %02ds %02df", m % 100, s, f)
    }
    private var titleText: String {
        if let t = player.current { return LCDFont.clean("\(t.title) - \(t.artist)").uppercased() }
        if let s = player.currentStream {
            if let p = player.streamParts { return LCDFont.clean("\(p.title) - \(p.artist)").uppercased() }
            return LCDFont.clean(player.streamTitle.isEmpty ? s.name : player.streamTitle).uppercased()
        }
        return "POLY PLAY"
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x20303a))
            if let img = player.artwork {
                Image(nsImage: img).resizable().interpolation(.high)
                    .aspectRatio(contentMode: .fill).frame(width: 148, height: 148).clipped()
            } else if player.isLive {
                StreamGradientView(key: player.currentStream?.url ?? "").frame(width: 148, height: 148)
            }
        }
        .frame(width: 148, height: 148)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if power.isOn { VisualsController.shared.fullscreenNow() } }
        .onTapGesture { if power.isOn { VisualsController.shared.startManual() } }
    }
}

// MARK: - tasterne (målt efter dn-990r)

private struct DNKeyRow: View {
    var count: Int
    var keyW: CGFloat = 88
    var keyH: CGFloat = 56
    var actions: [() -> Void]
    var body: some View {
        HStack(spacing: 0) {
            divider
            ForEach(0..<count, id: \.self) { i in
                DNGreyKey(w: keyW - 6, h: keyH, action: actions[i])
                    .frame(width: keyW - 6)
                divider
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 2).fill(DNC.plateIn))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(DNC.plate, lineWidth: 1.5))
    }
    private var divider: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 1).fill(Color(hex: 0xd2d1cb)).frame(width: 6)
            Rectangle().fill(Color(hex: 0x8f8e88)).frame(width: 2)
        }
        .frame(width: 6, height: keyH + 8)
    }
}

private struct DNGreyKey: View {
    var w: CGFloat
    var h: CGFloat
    var action: () -> Void
    @State private var down = false
    var body: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.28)).frame(width: w - 2, height: h).offset(x: 1, y: 4).blur(radius: 1.4)
            Rectangle().fill(DNC.capTop).frame(width: w, height: h)
            Rectangle().fill(Color(hex: 0xa9a8a2).opacity(0.9)).frame(width: w, height: down ? 3 : 6)
        }
        .overlay(Rectangle().fill(Color.white.opacity(0.8)).frame(height: 1.5), alignment: .top)
        .offset(y: down ? 2 : 0)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in down = true }
            .onEnded { _ in down = false; action() })
    }
}

/// stor kvadratisk tast i mørk ramme (power, play, cue)
private struct DNBigKey<Face: View>: View {
    var size: CGFloat
    var frameColor: Color
    var glow: Color?
    var action: () -> Void
    @ViewBuilder var face: () -> Face
    @State private var down = false
    var body: some View {
        ZStack {
            Rectangle().fill(frameColor).frame(width: size + 10, height: size + 10)
            if let glow { Rectangle().fill(glow).frame(width: size + 10, height: size + 10).blur(radius: 9).opacity(0.6) }
            face().frame(width: size, height: size)
                .overlay(Rectangle().fill(Color.white.opacity(0.55)).frame(height: 1.5), alignment: .top)
                .brightness(down ? -0.06 : 0)
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in down = true }
            .onEnded { _ in down = false; action() })
    }
}

struct DNControls: View {
    @EnvironmentObject var player: Player
    @ObservedObject var browser: Browser
    @ObservedObject var power: PowerController
    @State private var dragStart: Double?
    @State private var dragVol: Double?

    var body: some View {
        let on = power.isOn
        ZStack(alignment: .topLeading) {
            Color.clear
            // SELECT ─⊙─ PLAY MODE og cylinderen
            dnLabel("SELECT ─⊙─ PLAY MODE", 15).offset(x: -4, y: 22)
            dnLabel("CONT.", 13).offset(x: 10, y: 58)
            dnLabel("SINGLE", 13).offset(x: 98, y: 58)
            cylinder.offset(x: 84 - 4 - 71, y: 152 - 71)

            // ● POWER
            dnLabel("● POWER", 15).offset(x: 228, y: 6)
            DNBigKey(size: 64, frameColor: Color(hex: 0x55544f), glow: nil, action: { power.toggle(player: player) }) {
                Rectangle().fill(LinearGradient(colors: [Color(hex: 0xe2453a), Color(hex: 0xb3221a)], startPoint: .top, endPoint: .bottom))
            }
            .offset(x: 225, y: 33)

            // SHUFFLE · REPEAT (med små tekster under)
            dnLabel("SHUFFLE", 14).offset(x: 344, y: 6)
            dnLabel("REPEAT", 14).offset(x: 437, y: 6)
            DNKeyRow(count: 2, actions: [{ if on { player.shuffle.toggle() } }, { if on { player.repeatAll.toggle() } }])
                .offset(x: 330, y: 28)
            dnLabel(player.shuffle ? "● RANDOM" : "RANDOM", 12).offset(x: 346, y: 104)
            dnLabel(player.repeatAll ? "● ALL" : "ALL", 12).offset(x: 448, y: 104)

            // STOP · ◀◀ TRACK ▶▶ (CUE under)
            dnLabel("STOP", 14).offset(x: 278, y: 132)
            dnLabel("◀◀     TRACK     ▶▶", 14).offset(x: 368, y: 132)
            DNKeyRow(count: 3, actions: [{ if on { player.stop() } }, { if on { player.previous() } }, { if on { player.next() } }])
                .offset(x: 249, y: 154)
            dnLabel("CUE", 12).offset(x: 282, y: 232)

            // PLAY/PAUSE: grøn, lyset brænder igennem
            dnLabel("PLAY/PAUSE", 15).offset(x: 540, y: 6)
            DNBigKey(size: 78, frameColor: Color(hex: 0x3a3937),
                     glow: on && player.state == .playing ? Color(hex: 0x9dff3a) : nil,
                     action: { if on { playPause() } }) {
                ZStack {
                    Rectangle().fill(LinearGradient(colors: [Color(hex: 0xb8ff5a), Color(hex: 0x6fd12a)], startPoint: .top, endPoint: .bottom))
                    if on && player.state == .playing {
                        RadialGradient(colors: [.white, Color(hex: 0xf6ffd0), Color(hex: 0xdcff80).opacity(0.9), Color(hex: 0xb8ff5a).opacity(0)],
                                       center: .center, startRadius: 0, endRadius: 46)
                    } else {
                        Color.black.opacity(0.25)
                    }
                    Image(systemName: "playpause.fill").font(.system(size: 30, weight: .bold))
                        .foregroundColor(Color(hex: 0x1a5a12))
                }
            }
            .offset(x: 546, y: 28)

            // STDBY/CUE: hvid; blinker orange i standby
            dnLabel("STDBY/CUE", 15).offset(x: 543, y: 132)
            TimelineView(.periodic(from: .now, by: 0.5)) { tl in
                let standby = on && player.state == .paused && player.hasSomething
                let lit = standby && Int(tl.date.timeIntervalSinceReferenceDate) % 2 == 0     // 1 sek tændt, 1 sek slukket
                DNBigKey(size: 78, frameColor: Color(hex: 0x3a3937), glow: lit ? DNC.or : nil, action: { if on { cue() } }) {
                    ZStack {
                        Rectangle().fill(LinearGradient(colors: [Color(hex: 0xf7f6f2), Color(hex: 0xdcdad4)], startPoint: .top, endPoint: .bottom))
                        if lit { Rectangle().fill(DNC.or.opacity(0.35)) }
                        HStack(spacing: 4) {
                            Rectangle().fill(Color(hex: 0x222222)).frame(width: 15, height: 24)
                            Image(systemName: "arrowtriangle.left.fill").font(.system(size: 26)).foregroundColor(Color(hex: 0x222222))
                        }
                    }
                }
            }
            .offset(x: 546, y: 154)
        }
        .frame(width: 626, height: 250, alignment: .topLeading)
    }

    /// cylinderen: træk = spol i nummeret, ⌥-træk = volumen
    private var cylinder: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.3)).frame(width: 140, height: 140).offset(x: 3, y: 8).blur(radius: 6)
            Circle().fill(Color(hex: 0xc9c8c2)).frame(width: 142, height: 142)
            Circle().fill(LinearGradient(colors: [Color(hex: 0xf4f3ef), Color(hex: 0xcfcec8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 128, height: 128)
            Circle().fill(RadialGradient(colors: [Color(hex: 0xf1f0ec), Color(hex: 0xdcdbd5)], center: UnitPoint(x: 0.4, y: 0.35),
                                         startRadius: 0, endRadius: 70))
                .frame(width: 114, height: 114)
                .overlay(Circle().stroke(Color.white.opacity(0.55), lineWidth: 1))
            Circle().fill(Color(hex: 0x2a2a2a)).frame(width: 4.4, height: 4.4)
                .offset(y: -52)
                .rotationEffect(.degrees(rotation))
        }
        .frame(width: 142, height: 142)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                let d = Double(g.translation.width - g.translation.height)
                if NSEvent.modifierFlags.contains(.option) {
                    if dragVol == nil { dragVol = player.volume }
                    player.volume = min(1, max(0, (dragVol ?? 0) + d / 300))
                } else if player.duration > 0 {
                    if dragStart == nil { dragStart = player.meter.position / player.duration }
                    player.seek(toFraction: min(1, max(0, (dragStart ?? 0) + d / 900)))
                }
            }
            .onEnded { _ in dragStart = nil; dragVol = nil })
        .help("drej for at spole · ⌥ + drej for volumen")
    }

    private var rotation: Double {
        guard player.duration > 0 else { return 0 }
        return player.meter.position / player.duration * 300 - 150
    }

    private func playPause() {
        switch player.state {
        case .playing: player.pause()
        case .paused: player.resume()
        default:
            if player.hasSomething { player.playPressed() }
            else if let t = browser.tracks.first(where: { $0.id == browser.trackID }) { player.play(t, queue: browser.tracks) }
            else if let a = browser.album { player.playAlbum(a) }
        }
    }

    /// stdby/cue: tilbage til starten af nummeret og vent (blinker orange)
    private func cue() {
        guard player.hasSomething, !player.isLive else { return }
        player.seek(toFraction: 0)
        if player.state == .playing { player.pause() }
    }
}
