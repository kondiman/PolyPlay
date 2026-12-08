import SwiftUI
import AppKit

// MARK: - nad: mørk front, sort glas-display med røde segmenter og lysdiode-meter,
// runde sorte taster, bred creme play-tast med riller, flad grøn power.

enum NADC {
    static let red = Color(hex: 0xff3b2f)
    static let redDim = Color(hex: 0xa3332a)
    static let ledG = Color(hex: 0xc8f046)
    static let ledY = Color(hex: 0xffd23a)
    static let ledO = Color(hex: 0xff9a1f)
    static let ledOff = Color(hex: 0x3a3c33)
    static let label = Color(hex: 0xa9aaa7)
}

// MARK: - power: sluk = alt mørkt; tænd = lysene kommer forskudt, som på ældre hifi

@MainActor
final class PowerController: ObservableObject {
    static let shared = PowerController()
    @Published private(set) var isOn = true
    @Published private(set) var onSince = Date.distantPast

    static let bootLength: Double = 1.6

    func toggle(player: Player) {
        if isOn {
            isOn = false
            player.stop()
            VisualsController.shared.stop()
        } else {
            onSince = Date()
            isOn = true
        }
    }

    var booting: Bool { isOn && Date().timeIntervalSince(onSince) < Self.bootLength }

    /// hvor tændt et element er (0...1): starter efter `delay` sekunder og gløder op over `fade`
    func level(_ delay: Double, fade: Double = 0.35, at now: Date = Date()) -> Double {
        guard isOn else { return 0 }
        let t = now.timeIntervalSince(onSince) - delay
        if t <= 0 { return 0 }
        let k = min(1, t / fade)
        return k * k * (3 - 2 * k)
    }
}

// MARK: - små byggeklodser

struct NADLed: View {
    var on: Bool
    var color: Color = NADC.ledG
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x151617)).padding(-0.6)
            if on {
                Rectangle().fill(color).blur(radius: 2.2).opacity(0.55).padding(-2)
                Rectangle().fill(color)
            } else {
                Rectangle().fill(NADC.ledOff)
            }
        }
    }
}

/// tekst over en tast, evt. med lille firkantet lysdiode foran
struct NADLabel: View {
    var text: String
    var led: Bool? = nil
    var ledColor: Color = NADC.ledG
    var body: some View {
        HStack(spacing: 6) {
            if let led { NADLed(on: led, color: ledColor).frame(width: 9, height: 5) }
            Text(text).font(Theme.font(10)).foregroundColor(NADC.label).fixedSize()
        }
        .frame(height: 14)
    }
}

/// rund, blank sort tast (kuppel med højlys)
struct NADRoundKey: View {
    var size: CGFloat = 28
    var action: () -> Void
    @State private var down = false
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0x202122)).frame(width: size + 5, height: size + 5)
            Circle().fill(Color.black.opacity(0.5)).frame(width: size, height: size)
                .offset(x: 1, y: 2.5).blur(radius: 1.6)
            Circle().fill(RadialGradient(colors: [Color(hex: 0x4a4b4d), Color(hex: 0x1d1e1f), Color(hex: 0x0c0c0d)],
                                         center: UnitPoint(x: 0.38, y: 0.3), startRadius: 0, endRadius: size * 0.8))
                .frame(width: size, height: size)
            Ellipse().fill(Color.white.opacity(0.18))
                .frame(width: size * 0.45, height: size * 0.22)
                .offset(x: -size * 0.15, y: -size * 0.24)
        }
        .scaleEffect(down ? 0.96 : 1)
        .brightness(down ? -0.05 : 0)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in down = true }
            .onEnded { _ in down = false; action() })
    }
}

/// flad rund tast med smal kant og en svag antydning af runding (power og open)
struct NADFlatKey: View {
    var size: CGFloat = 36
    var top: Color
    var side: Color
    var action: () -> Void
    @State private var down = false
    var body: some View {
        ZStack {
            Circle().fill(Color(hex: 0x1c1d1e)).frame(width: size + 5, height: size + 5)
            Circle().fill(Color.black.opacity(0.5)).frame(width: size, height: size)
                .offset(x: 1, y: 2.5).blur(radius: 1.6)
            Circle().fill(side).frame(width: size, height: size)
            Circle()
                .fill(RadialGradient(colors: [top.opacity(1), top],
                                     center: .center, startRadius: 0, endRadius: size / 2))
                .frame(width: size - 3.6, height: size - 3.6)
                .offset(y: -0.6)
            // svagt højlys foroven til venstre – fladen er kun en anelse rund
            Circle()
                .fill(RadialGradient(colors: [Color.white.opacity(0.16), .clear],
                                     center: UnitPoint(x: 0.35, y: 0.28), startRadius: 0, endRadius: size * 0.45))
                .frame(width: size - 3.6, height: size - 3.6)
                .offset(y: -0.6)
            Circle().stroke(Color.white.opacity(0.10), lineWidth: 1)
                .frame(width: size - 3.6, height: size - 3.6).offset(y: -0.6)
        }
        .scaleEffect(down ? 0.97 : 1)
        .brightness(down ? -0.06 : 0)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in down = true }
            .onEnded { _ in down = false; action() })
    }
}

/// den brede cremefarvede play-tast med riller i midten
struct NADPlayKey: View {
    var action: () -> Void
    @State private var down = false
    var body: some View {
        let w: CGFloat = 92, h: CGFloat = 32
        ZStack {
            Capsule().fill(Color(hex: 0x202122)).frame(width: w + 6, height: h + 6)
            Capsule().fill(Color.black.opacity(0.5)).frame(width: w, height: h).offset(x: 1, y: 3).blur(radius: 1.6)
            Capsule().fill(LinearGradient(stops: [.init(color: Color(hex: 0xece4d2), location: 0),
                                                  .init(color: Color(hex: 0xd8ccb2), location: 0.5),
                                                  .init(color: Color(hex: 0xb8ab90), location: 1)],
                                          startPoint: .top, endPoint: .bottom))
                .frame(width: w, height: h)
            HStack(spacing: 3.4) {
                ForEach(0..<11, id: \.self) { _ in
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(hex: 0x8f836a).opacity(0.55)).frame(width: 1.6)
                        Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1)
                    }
                }
            }
            .frame(height: h - 12)
        }
        .scaleEffect(down ? 0.97 : 1)
        .brightness(down ? -0.05 : 0)
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in down = true }
            .onEnded { _ in down = false; action() })
    }
}

/// lille sort drejeknap med prikskala
struct NADSmallKnob: View {
    @Binding var value: Double
    var size: CGFloat = 28
    @State private var start: Double?
    var body: some View {
        ZStack {
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                for i in 0...10 {
                    let a = (-225.0 + 27.0 * Double(i)) * Double.pi / 180
                    let p = CGPoint(x: c.x + (size / 2 + 6) * CGFloat(cos(a)), y: c.y + (size / 2 + 6) * CGFloat(sin(a)))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 1.1, y: p.y - 1.1, width: 2.2, height: 2.2)),
                             with: .color(NADC.label))
                }
            }
            Circle().fill(Color.black.opacity(0.5)).frame(width: size, height: size).offset(x: 1.5, y: 3).blur(radius: 1.6)
            Circle().fill(RadialGradient(colors: [Color(hex: 0x3a3b3d), Color(hex: 0x111213)],
                                         center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: size * 0.75))
                .frame(width: size, height: size)
            Capsule().fill(Theme.indicator).frame(width: 2, height: 7)
                .offset(y: -size / 2 + 6.5)
                .rotationEffect(.degrees(-135 + 270 * value))
        }
        .frame(width: size + 18, height: size + 18)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if start == nil { start = value }
                value = min(1, max(0, (start ?? value) + Double(-g.translation.height + g.translation.width) / 200))
            }
            .onEnded { _ in start = nil })
    }
}

/// den store volumenknap: riflet kant, hævet greb på tværs, rød prik som markør
struct NADVolumeKnob: View {
    @Binding var value: Double
    @State private var start: Double?
    private let r: CGFloat = 30
    var body: some View {
        let ang = -135 + 270 * value
        ZStack {
            Canvas { ctx, sz in
                let c = CGPoint(x: sz.width / 2, y: sz.height / 2)
                for i in 0...30 {
                    let a = (-225.0 + 9.0 * Double(i)) * Double.pi / 180
                    let rr: CGFloat = i % 5 == 0 ? 1.6 : 1.0
                    let p = CGPoint(x: c.x + (r + 9) * CGFloat(cos(a)), y: c.y + (r + 9) * CGFloat(sin(a)))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)),
                             with: .color(NADC.label))
                }
                // riflet kant
                for i in 0..<48 {
                    let a = Double(i) * 7.5 * Double.pi / 180
                    let p = CGPoint(x: c.x + (r - 1) * CGFloat(cos(a)), y: c.y + (r - 1) * CGFloat(sin(a)))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 2.2, y: p.y - 2.2, width: 4.4, height: 4.4)),
                             with: .color(Color(hex: 0x202123)))
                }
            }
            .frame(width: r * 2 + 24, height: r * 2 + 24)
            .background(Circle().fill(Color.black.opacity(0.55)).frame(width: r * 2, height: r * 2)
                .offset(x: 2, y: 6).blur(radius: 2))
            Circle().fill(RadialGradient(colors: [Color(hex: 0x3a3b3d), Color(hex: 0x111213)],
                                         center: UnitPoint(x: 0.4, y: 0.35), startRadius: 0, endRadius: r * 1.5))
                .frame(width: r * 2 - 4, height: r * 2 - 4)
            Circle().fill(Color(hex: 0x161718)).frame(width: r * 2 - 14, height: r * 2 - 14)
            // greb tværs over
            RoundedRectangle(cornerRadius: 5)
                .fill(Color(hex: 0x2e2f31))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(hex: 0x4c4e50), lineWidth: 0.9))
                .frame(width: 12, height: r * 2 - 10)
                .rotationEffect(.degrees(ang + 40))
            Circle().fill(NADC.red).frame(width: 3.6, height: 3.6)
                .offset(y: -r + 3)
                .rotationEffect(.degrees(ang))
        }
        .frame(width: r * 2 + 24, height: r * 2 + 24)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { g in
                if start == nil { start = value }
                value = min(1, max(0, (start ?? value) + Double(-g.translation.height + g.translation.width) / 220))
            }
            .onEnded { _ in start = nil })
        .accessibilityLabel("volume")
    }
}

// MARK: - tasterne

struct NADControls: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var video: VideoController
    @ObservedObject var browser: Browser
    @ObservedObject var power: PowerController
    @AppStorage("nadDimmer") private var dimmer = 0.8

    var body: some View {
        let on = power.isOn
        HStack(alignment: .top, spacing: 0) {
            key("power", width: 52) {
                NADFlatKey(size: 36, top: Color(hex: 0x1f7a45), side: Color(hex: 0x0f3d22)) {
                    power.toggle(player: player)
                }
            }
            key("open", width: 60) {
                NADFlatKey(size: 36, top: Color(hex: 0x202123), side: Color(hex: 0x0c0c0d)) {
                    if on { video.openPanel() }
                }
            }
            .padding(.leading, 14)
            key("dimmer", width: 60) { NADSmallKnob(value: $dimmer) }
                .padding(.leading, 6)
            Spacer(minLength: 10)
            VStack(spacing: 8) {
                NADLabel(text: "play", led: on && player.state == .playing)
                NADPlayKey { if on { playOrStart() } }
            }
            .frame(height: 64, alignment: .top)
            Spacer(minLength: 0).frame(width: 26)
            VStack(spacing: 8) {
                HStack(spacing: 0) {
                    NADLabel(text: "pause", led: on && player.state == .paused, ledColor: NADC.ledY).frame(width: 52)
                    NADLabel(text: "stop").frame(width: 40)
                    Text("◀◀").font(Theme.font(10)).foregroundColor(NADC.label).frame(width: 40, height: 14)
                    Text("▶▶").font(Theme.font(10)).foregroundColor(NADC.label).frame(width: 40, height: 14)
                }
                ZStack {
                    Capsule().fill(Color(hex: 0x18191a)).frame(width: 160, height: 36)
                    HStack(spacing: 12) {
                        NADRoundKey { guard on else { return }
                            if player.state == .paused { player.resume() } else { player.pause() } }
                        NADRoundKey { if on { player.stop() } }
                        NADRoundKey { if on { player.previous() } }
                        NADRoundKey { if on { player.next() } }
                    }
                }
            }
            .frame(height: 64, alignment: .top)
            Spacer(minLength: 10)
            key("shuffle", width: 66, led: on && player.shuffle) {
                NADRoundKey { if on { player.shuffle.toggle() } }
            }
            key("repeat", width: 66, led: on && player.repeatAll) {
                NADRoundKey { if on { player.repeatAll.toggle() } }
            }
        }
        .frame(height: 64)
    }

    private func key<V: View>(_ label: String, width: CGFloat, led: Bool? = nil, @ViewBuilder _ v: () -> V) -> some View {
        VStack(spacing: 8) {
            NADLabel(text: label, led: led)
            v()
        }
        .frame(width: width, height: 64, alignment: .top)
    }

    private func playOrStart() {
        if player.hasSomething {
            player.playPressed()
        } else if let t = browser.tracks.first(where: { $0.id == browser.trackID }) {
            player.play(t, queue: browser.tracks)
        } else if let a = browser.album {
            player.playAlbum(a)
        }
    }
}

// MARK: - displayet

struct NADDisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter
    @ObservedObject var power: PowerController
    @AppStorage("nadDimmer") private var dimmer = 0.8

    static let width: CGFloat = PolyPlayApp.size.width - 56
    static let height: CGFloat = 180
    private let lx: CGFloat = 190          // tæller og tekst
    private let ix: CGFloat = 340          // titel, kunstner, album
    private let vx: CGFloat = 604          // lysdiode-meter og format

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
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x070707), Color(hex: 0x121212)], startPoint: .top, endPoint: .bottom))
                RoundedRectangle(cornerRadius: 2).fill(Color.white.opacity(0.03)).frame(height: Self.height * 0.42)
            }
        )
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x1e1f20)))
        .padding(-3)
    }

    private func content(_ now: Date) -> some View {
        let bright = 0.45 + 0.55 * dimmer
        let lCover = power.level(0.15, fade: 0.5, at: now)
        let lVU = power.level(0.3, fade: 0.2, at: now)
        let lCount = power.level(0.75, fade: 0.3, at: now)
        let lText = power.level(0.95, fade: 0.4, at: now)
        let lBar = power.level(1.15, fade: 0.3, at: now)
        return ZStack(alignment: .topLeading) {
            Color.clear
            cover.offset(x: 16, y: 16).opacity(lCover)

            SegmentDisplay(text: formatTime(meter.position), height: 46, color: NADC.red)
                .shadow(color: NADC.red.opacity(0.55), radius: 4)
                .offset(x: lx, y: 24).opacity(lCount * bright)

            Group {
                small(durationText).offset(x: lx, y: 86)
                small(trackText).offset(x: lx, y: 104)
                Text(title).font(Theme.font(30)).foregroundColor(NADC.red).lineLimit(1)
                    .shadow(color: NADC.red.opacity(0.5), radius: 3)
                    .frame(width: vx - ix - 14, alignment: .leading)
                    .offset(x: ix, y: 34)
                Text(artist).font(Theme.font(13)).foregroundColor(NADC.red.opacity(0.85)).lineLimit(1)
                    .shadow(color: NADC.red.opacity(0.4), radius: 2)
                    .frame(width: vx - ix - 14, alignment: .leading).offset(x: ix, y: 84)
                Text(album).font(Theme.font(13)).foregroundColor(NADC.red.opacity(0.85)).lineLimit(1)
                    .shadow(color: NADC.red.opacity(0.4), radius: 2)
                    .frame(width: vx - ix - 14, alignment: .leading).offset(x: ix, y: 102)
                small(player.nextText.lowercased()).frame(width: vx - ix - 14, alignment: .leading).offset(x: ix, y: 122)
                small(player.formatInfo).offset(x: vx, y: 86)
                small(player.formatInfo2).offset(x: vx, y: 104)
            }
            .opacity(lText * bright)

            meterView(now, level: lVU).offset(x: vx - 18, y: 22).opacity(bright)

            progress.offset(x: lx, y: Self.height - 24).opacity(lBar * bright)
        }
    }

    private func small(_ s: String) -> some View {
        Text(s).font(Theme.font(11).monospacedDigit()).foregroundColor(NADC.redDim).lineLimit(1)
    }

    // MARK: lysdiode-meter: grøn → gul → orange; ved tænd kører dioderne én gang op og ned

    private func meterView(_ now: Date, level: Double) -> some View {
        let n = 12
        let sweep: Int? = {
            guard power.isOn else { return nil }
            let t = now.timeIntervalSince(power.onSince)
            guard t > 0.3, t < 1.0 else { return nil }
            let k = (t - 0.3) / 0.7                       // 0...1: op og ned
            return Int((k < 0.5 ? k * 2 : (1 - k) * 2) * Double(n))
        }()
        let flicker = sweep != nil && Int(now.timeIntervalSince(power.onSince) * 20) % 3 == 0
        func lit(_ ch: Int) -> Int {
            if let sweep { return sweep }
            guard power.isOn, player.state == .playing else { return 0 }
            let s = meter.spectrum
            let i = SpectrumAnalyzer.bands + ch
            guard s.count > i else { return 0 }
            return max(0, min(n, Int((Float(n) * s[i]).rounded())))
        }
        let scale = ["-20", "-15", "-10", "-7", "-5", "-3", "-1", "0", "1", "3", "5", "8"]
        return VStack(alignment: .leading, spacing: 4) {
            row("l", lit(0), n, level: level, flicker: flicker)
            HStack(spacing: 0) {
                Text("db").font(Theme.font(8)).foregroundColor(Color(hex: 0x9a9b98)).frame(width: 18, alignment: .leading)
                ForEach(0..<n, id: \.self) { i in
                    Text(scale[i]).font(Theme.font(8)).foregroundColor(Color(hex: 0x9a9b98)).frame(width: 22)
                }
            }
            .opacity(power.isOn ? 1 : 0)
            row("r", lit(1), n, level: level, flicker: flicker)
        }
    }

    private func row(_ ch: String, _ lit: Int, _ n: Int, level: Double, flicker: Bool) -> some View {
        HStack(spacing: 0) {
            Text(ch).font(Theme.font(9)).foregroundColor(Color(hex: 0x8a8b88)).frame(width: 18, alignment: .leading)
                .opacity(power.isOn ? 1 : 0)
            ForEach(0..<n, id: \.self) { i in
                let col = i < 8 ? NADC.ledG : (i < 10 ? NADC.ledY : NADC.ledO)
                let on = i < lit
                ZStack {
                    if on { Rectangle().fill(col).blur(radius: 2).opacity(0.45).frame(width: 17, height: 9) }
                    Rectangle().fill(col)
                        .opacity(on ? 1 : (power.isOn ? (flicker ? 0.3 : 0.12) * max(level, flicker ? 1 : 0) : 0.05))
                        .frame(width: 14, height: 6)
                }
                .frame(width: 22, height: 10)
            }
        }
    }

    private var progress: some View {
        let w: CGFloat = Self.width - lx - 24
        let f: CGFloat = player.duration > 0 ? CGFloat(min(1, meter.position / player.duration)) : 0
        return ZStack(alignment: .leading) {
            Rectangle().fill(NADC.red.opacity(0.12)).frame(width: w, height: 2)
            Rectangle().fill(NADC.red).frame(width: w * f, height: 2)
        }
    }

    // MARK: tekster

    private var title: String {
        if let t = player.current { return t.title.lowercased() }
        if let s = player.currentStream {
            if let p = player.streamParts { return p.title }
            return player.streamTitle.isEmpty ? s.name.lowercased() : player.streamTitle
        }
        return "ready"
    }
    private var artist: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return player.streamParts?.artist ?? s.name.lowercased() }
        return "poly play"
    }
    private var album: String {
        if let t = player.current { return t.album.lowercased() }
        return ""
    }
    private var durationText: String {
        if player.isLive { return "live" }
        guard player.duration > 0 else { return "" }
        return "−" + formatTime(max(0, player.duration - meter.position)) + " / " + formatTime(player.duration)
    }
    private var trackText: String {
        guard let tp = player.trackPosition else { return "" }
        return "track \(tp.0) / \(tp.1)"
    }

    private var cover: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x1a1b1c))
            if let img = player.artwork {
                Image(nsImage: img).resizable().interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 148, height: 148).clipped()
            } else if player.isLive {
                StreamGradientView(key: player.currentStream?.url ?? "").frame(width: 148, height: 148)
            } else {
                Circle().fill(Color(hex: 0x8f8d88).opacity(0.6)).frame(width: 64, height: 64).offset(x: 18, y: -11)
            }
        }
        .frame(width: 148, height: 148)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { if power.isOn { VisualsController.shared.fullscreenNow() } }
        .onTapGesture { if power.isOn { VisualsController.shared.startManual() } }
        .accessibilityLabel("cover · click for visuals")
    }
}

/// lille rund tast ud for en stream: sort, grøn når den spiller
struct NADStreamKey: View {
    var on: Bool
    var body: some View {
        let c: [Color] = on ? [Color(hex: 0x5fb07a), Color(hex: 0x1d6a3a), Color(hex: 0x0a3018)]
                            : [Color(hex: 0x4a4b4d), Color(hex: 0x1d1e1f), Color(hex: 0x0c0c0d)]
        return ZStack {
            Circle().fill(Color(hex: 0x202122)).frame(width: 19, height: 19)
            Circle().fill(RadialGradient(colors: c, center: UnitPoint(x: 0.38, y: 0.3), startRadius: 0, endRadius: 12))
                .frame(width: 15, height: 15)
            Ellipse().fill(Color.white.opacity(0.18)).frame(width: 7, height: 3.4).offset(x: -2, y: -3.6)
        }
        .frame(width: 22, height: 22)
    }
}
