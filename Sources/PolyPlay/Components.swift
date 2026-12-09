import SwiftUI

// MARK: - linjer (1 px grå med 1 px hvid under / til højre)

struct HLine: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            Rectangle().fill(Theme.lineHi).frame(height: 1)
        }
    }
}

struct VLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(width: 1)
            Rectangle().fill(Theme.lineHi).frame(width: 1)
        }
    }
}

// MARK: - lufthuller

struct Vents: View {
    var columns = 58
    var rows = 6
    var body: some View {
        Canvas { ctx, _ in
            for r in 0..<rows {
                for c in 0..<columns {
                    let x = 2.5 + CGFloat(c) * 8
                    let y = 2.5 + CGFloat(r) * 7.5
                    func dot(_ dx: CGFloat, _ dy: CGFloat, _ rad: CGFloat, _ color: Color) {
                        ctx.fill(Path(ellipseIn: CGRect(x: x + dx - rad, y: y + dy - rad, width: rad * 2, height: rad * 2)),
                                 with: .color(color))
                    }
                    if Skin.isNAD {
                        dot(0, 0.6, 1.8, Color(hex: 0x56585b))     // mørkt perforeret gitter
                        dot(0, 0, 1.8, Color(hex: 0x161718))
                    } else {
                        dot(0, 0.8, 2.1, .white)
                        dot(0, 0, 2.1, Color(hex: 0x454745))
                        dot(0, -0.35, 1.5, Color(hex: 0x232423))
                    }
                }
            }
        }
        .frame(width: CGFloat(columns - 1) * 8 + 5, height: CGFloat(rows - 1) * 7.5 + 6)
        .accessibilityHidden(true)
    }
}

// MARK: - kontrollampe

struct Lamp: View {
    var on: Bool = true
    var body: some View {
        ZStack {
            Circle().fill(Theme.bezel).frame(width: 14, height: 14)
            Circle().fill(on ? Color(hex: 0x8fd16a) : Color(hex: 0x6b6d6a)).frame(width: 10, height: 10)
            if on {
                Circle().fill(Color(hex: 0x8fd16a).opacity(0.25)).frame(width: 18, height: 18).blur(radius: 1.6)
            }
            Circle().fill(Color.white.opacity(0.7)).frame(width: 3.2, height: 3.2).offset(x: -1.5, y: -1.5)
        }
        .frame(width: 18, height: 18)
    }
}

// MARK: - trykknap

struct PushCap: View {
    var on: Bool
    var body: some View {
        ZStack {
            Circle().fill(Theme.bezel).frame(width: 21.2, height: 21.2)
            Circle().fill(Color.black.opacity(0.38)).frame(width: 17.6, height: 17.6)
                .offset(x: 1.4, y: 3).blur(radius: 1.6)
            Circle().fill(on ? Theme.greenSide : Theme.knobSide).frame(width: 17.6, height: 17.6)
            Circle().fill(on ? Theme.greenTop : Theme.knobTop).frame(width: 14.6, height: 14.6)
                .offset(x: -0.2, y: -0.5)
        }
        .frame(width: 24, height: 24)
    }
}

struct PushButton: View {
    var label: String?
    var on: Bool = false
    var action: () -> Void

    @State private var pressed = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                PushCap(on: on)
                    .scaleEffect(pressed ? 0.94 : 1)
                    .offset(y: pressed ? 0.8 : 0)
                if let label {
                    Text(label).font(Theme.font(11)).foregroundColor(Theme.text).fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(pressed: $pressed))
        .accessibilityLabel(label ?? "button")
    }
}

private struct PressStyle: ButtonStyle {
    @Binding var pressed: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { pressed = $0 }
    }
}

// MARK: - drejeknap

struct Knob: View {
    @Binding var value: Double          // 0...1
    var radius: CGFloat
    var label: String
    var bigScale: Bool
    var detent: Double? = nil           // fx 0.5 for balance: dobbeltklik nulstiller

    @State private var dragStart: Double?

    private var pad: CGFloat { radius + 26 }

    /// kun selve drejeknappen inkl. skala (label sættes af den der bruger den)
    var body: some View {
        ZStack {
            scale
            body3D
            indicator
        }
        .frame(width: pad * 2, height: pad * 2)
        .contentShape(Circle().inset(by: 18))
        .gesture(drag)
        .simultaneousGesture(TapGesture(count: 2).onEnded { if let d = detent { value = d } })
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(value * 10)) of 10")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(1, value + 0.05)
            case .decrement: value = max(0, value - 0.05)
            @unknown default: break
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                if dragStart == nil { dragStart = value }
                let delta = Double(-g.translation.height + g.translation.width) / 220
                value = min(1, max(0, (dragStart ?? value) + delta))
            }
            .onEnded { _ in dragStart = nil }
    }

    private var body3D: some View {
        let r = radius
        return ZStack {
            Circle().fill(Color.black.opacity(0.38))
                .frame(width: r * 1.96, height: r * 1.96)
                .offset(x: r * 0.14, y: r * 0.28)
                .blur(radius: r >= 30 ? 4 : 1.6)
            Circle().fill(Theme.knobSide).frame(width: r * 2, height: r * 2)
            Circle().fill(Theme.knobTop).frame(width: r * 1.82, height: r * 1.82)
                .offset(x: -r * 0.015, y: -r * 0.03)
        }
    }

    private var indicator: some View {
        let r = radius
        return Capsule()
            .fill(Theme.indicator)
            .frame(width: r >= 30 ? 3 : 2.4, height: r * 0.52)
            .offset(y: -r * 0.9 + r * 0.26)
            .rotationEffect(.degrees(-135 + 270 * value))
    }

    /// punkt på skalaen: trin 0...10, afstand fra centrum
    private static func scalePoint(_ step: Int, _ distance: CGFloat, _ center: CGPoint) -> CGPoint {
        let degrees: Double = -225.0 + 27.0 * Double(step)
        let rad: Double = degrees * Double.pi / 180.0
        let dx: CGFloat = distance * CGFloat(cos(rad))
        let dy: CGFloat = distance * CGFloat(sin(rad))
        return CGPoint(x: center.x + dx, y: center.y + dy)
    }

    private var scale: some View {
        let r: CGFloat = radius
        let big: Bool = bigScale
        return Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let numberFont: Font = Theme.font(9)
            let endFont: Font = Theme.font(8)
            for i in 0...10 {
                if big {
                    let p = Knob.scalePoint(i, r + 12, c)
                    let label = Text(String(i)).font(numberFont).foregroundColor(Theme.secondary)
                    ctx.draw(label, at: p)
                } else {
                    let p = Knob.scalePoint(i, r + 8, c)
                    let dot = CGRect(x: p.x - 1, y: p.y - 1, width: 2, height: 2)
                    ctx.fill(Path(ellipseIn: dot), with: .color(Theme.secondary))
                    if i == 0 || i == 10 {
                        let q = Knob.scalePoint(i, r + 16, c)
                        let s: String = i == 0 ? "0" : "10"
                        let label = Text(s).font(endFont).foregroundColor(Theme.secondary)
                        ctx.draw(label, at: q)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - sektion-overskrift

struct SectionTitle: View {
    var text: String
    var body: some View {
        Text(text).font(Theme.font(15, .semibold)).foregroundColor(Theme.text).fixedSize()
    }
}

// MARK: - braun-agtig tangent

struct BraunKey: View {
    var symbol: String          // sf symbol
    var label: String
    var on: Bool = false
    var width: CGFloat = 64
    var height: CGFloat = 42
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            EmptyView()
        }
        .buttonStyle(BraunKeyStyle(symbol: symbol, label: label, on: on, width: width, height: height))
        .accessibilityLabel(label)
    }
}

private struct BraunKeyStyle: ButtonStyle {
    var symbol: String
    var label: String
    var on: Bool
    var width: CGFloat
    var height: CGFloat

    private static let side = LinearGradient(colors: [Color(hex: 0xc9cac6), Color(hex: 0x8f918d)],
                                             startPoint: .top, endPoint: .bottom)
    private static let top = LinearGradient(colors: [Color(hex: 0xf7f7f5), Color(hex: 0xdcddda)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)
    private static let gSide = LinearGradient(colors: [Color(hex: 0x8aa477), Color(hex: 0x4f6343)],
                                              startPoint: .top, endPoint: .bottom)
    private static let gTop = LinearGradient(colors: [Color(hex: 0xb3c6a2), Color(hex: 0x8aa477)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)

    func makeBody(configuration: Configuration) -> some View {
        let down: CGFloat = configuration.isPressed ? 3 : (on ? 2 : 0)
        return VStack(spacing: 12) {
            ZStack(alignment: .top) {
                // brønd i fronten
                RoundedRectangle(cornerRadius: 5)
                    .fill(Theme.line)
                    .frame(width: width + 6, height: height + 8)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 1).offset(x: 0.5, y: 1))
                    .offset(y: -3)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: 0x3b3d3c))
                    .frame(width: width + 4, height: height + 6)
                    .offset(y: -2)
                // skygge + selve tangenten
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.black.opacity(0.35))
                    .frame(width: width, height: height)
                    .offset(x: 1, y: 5 + down)
                    .blur(radius: 1.6)
                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(on ? Self.gSide : Self.side)
                        .frame(width: width, height: height)
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(on ? Self.gTop : Self.top)
                        .frame(width: width - 3, height: height - 5)
                        .offset(y: 1)
                    Image(systemName: symbol)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color(hex: 0x2c2e2d))
                        .frame(width: width - 3, height: height - 5)
                        .offset(y: 1)
                }
                .offset(y: down)
            }
            .frame(width: width + 6, height: height + 5, alignment: .top)

            Text(label)
                .font(Theme.font(11))
                .foregroundColor(Theme.text)
                .fixedSize()
        }
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.06), value: configuration.isPressed)
    }
}

// MARK: - konsol-knapper: firkantede hætter i hård plast, samlet i en bank, lyser indefra

enum KeyGlow { case off, green, amber, amberBlink, orange, red }

struct ConsoleKeyItem {
    var symbol: String
    var label: String
    var glow: KeyGlow = .off
    var flashRed = false        // stop: blinker kort rødt ved tryk
    var disabled = false
    /// holdes tasten nede: kaldes gentagne gange med stigende fart (spoling)
    var hold: ((Double) -> Void)? = nil
    var action: () -> Void
}

struct KeyBank: View {
    var items: [ConsoleKeyItem]
    // 10 % højere end før; bredden er hvad der er plads til, når transport flugter med album-stregen
    // og shuffle/repeat med track-længderne
    static let capW: CGFloat = 55
    static let capH: CGFloat = 51
    static let gap: CGFloat = 3

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: Self.gap) {
                ForEach(items.indices, id: \.self) { i in
                    ConsoleKey(item: items[i])
                }
            }
            .padding(Self.gap)
            .background(RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x1f201f)))
            // brønd i fronten
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 3).fill(Theme.line))
            .background(RoundedRectangle(cornerRadius: 3).stroke(Color.white, lineWidth: 1).offset(y: 1))

            HStack(spacing: Self.gap) {
                ForEach(items.indices, id: \.self) { i in
                    Text(items[i].label)
                        .font(Theme.font(11))
                        .foregroundColor(Theme.text)
                        .fixedSize()
                        .frame(width: Self.capW)
                        .opacity(items[i].disabled ? 0.45 : 1)
                }
            }
            .padding(.horizontal, Self.gap + 2)
        }
    }
}

private struct ConsoleKey: View {
    var item: ConsoleKeyItem
    @State private var flash = false
    @State private var shownGlow: KeyGlow = .off
    @State private var holdTimer: Timer?
    @State private var held = false

    var body: some View {
        Button {
            if held { held = false; return }          // tasten blev holdt (spolet): intet ekstra tryk
            if item.flashRed {
                flash = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { flash = false }
            }
            item.action()
        } label: {
            EmptyView()
        }
        .buttonStyle(ConsoleKeyStyle(symbol: item.symbol, glow: flash ? .red : shownGlow,
                                     redWhilePressed: item.flashRed,
                                     onPress: { down in pressChanged(down) }))
        // lyset tænder en anelse forsinket, som en rigtig pære
        .onAppear { shownGlow = item.glow }
        .onChange(of: item.glow) { g in
            if g == .off || g == .amberBlink { shownGlow = g }      // pause: orange med det samme
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { shownGlow = g } }
        }
        .disabled(item.disabled)
        .opacity(item.disabled ? 0.45 : 1)
        .accessibilityLabel(item.label)
    }

    private func pressChanged(_ down: Bool) {
        if down {
            KeyClick.play()
            guard let hold = item.hold else { return }
            let start = Date()
            holdTimer?.invalidate()
            // efter 0,4 s: spol, hurtigere jo længere tasten holdes
            let t = Timer(timeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated {
                    let el = Date().timeIntervalSince(start)
                    guard el > 0.4 else { return }
                    held = true
                    hold(el < 1.5 ? 1 : el < 3 ? 3 : 8)     // sekunder pr. tik
                }
            }
            RunLoop.main.add(t, forMode: .common)
            holdTimer = t
        } else {
            holdTimer?.invalidate(); holdTimer = nil
        }
    }
}

private struct ConsoleKeyStyle: ButtonStyle {
    var symbol: String
    var glow: KeyGlow
    var redWhilePressed: Bool
    var onPress: (Bool) -> Void = { _ in }

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if glow == .amberBlink {
                // pause: blinker gult med 1 sekunds interval
                TimelineView(.periodic(from: DockIcon.blinkStart, by: DockIcon.blinkPeriod)) { tl in
                    let on = DockIcon.blinkOn(tl.date.addingTimeInterval(0.02))
                    key(configuration, on ? .amber : .off)
                }
            } else {
                key(configuration, glow)
            }
        }
        .onChange(of: configuration.isPressed) { onPress($0) }
    }

    private func key(_ configuration: Configuration, _ base: KeyGlow) -> some View {
        let pressed = configuration.isPressed
        let lit: KeyGlow = (pressed && redWhilePressed) ? .red : base
        return ZStack {
            RoundedRectangle(cornerRadius: 1.5).fill(fill(lit))
            if pressed && lit == .off {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.black.opacity(0.08))
            }
            // hård plast: skarp lys kant foroven, mørk forneden, svag glans
            VStack(spacing: 0) {
                Rectangle().fill(Color.white.opacity(pressed ? 0.5 : 0.85)).frame(height: 1.2)
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.white.opacity(lit == .off ? 0.3 : 0.22))
                    .frame(height: KeyBank.capH * 0.28)
                    .padding(.horizontal, 3)
                    .padding(.top, 2)
                Spacer(minLength: 0)
                Rectangle().fill(Color.black.opacity(0.25)).frame(height: 1.2)
            }
            Image(systemName: symbol)
                .font(.system(size: 15.5, weight: .bold))
                .foregroundColor(symbolColor(lit))
                .offset(y: 1)
        }
        .frame(width: KeyBank.capW, height: KeyBank.capH)
        .clipShape(RoundedRectangle(cornerRadius: 1.5))
        .shadow(color: haloColor(lit), radius: lit == .off ? 0 : 6)
        .offset(y: pressed ? 1 : 0)
        .contentShape(Rectangle())
        .animation(.easeOut(duration: 0.08), value: pressed)
    }

    private func radial(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> RadialGradient {
        RadialGradient(stops: [.init(color: Color(hex: a), location: 0),
                               .init(color: Color(hex: b), location: 0.45),
                               .init(color: Color(hex: c), location: 1)],
                       center: UnitPoint(x: 0.5, y: 0.45), startRadius: 0, endRadius: 40)
    }

    private func fill(_ g: KeyGlow) -> AnyShapeStyle {
        switch g {
        case .off:
            return AnyShapeStyle(LinearGradient(stops: [.init(color: Color(hex: 0xecedea), location: 0),
                                                        .init(color: Color(hex: 0xdfe0dc), location: 0.5),
                                                        .init(color: Color(hex: 0xcfd0cb), location: 1)],
                                                startPoint: .top, endPoint: .bottom))
        case .green: return AnyShapeStyle(KeyPaint.green(radius: 34))
        case .amber, .amberBlink: return AnyShapeStyle(KeyPaint.amber(radius: 34))
        case .orange: return AnyShapeStyle(radial(0xffe7d0, 0xffa95a, 0xe06a1e))
        case .red: return AnyShapeStyle(radial(0xffe1da, 0xf39582, 0xc4452f))
        }
    }

    private func symbolColor(_ g: KeyGlow) -> Color {
        switch g {
        case .off: return Color(hex: 0x3a3c3b)
        case .green: return Color(hex: 0x173010)
        case .amber, .amberBlink: return Color(hex: 0x3e2b0c)
        case .orange: return Color(hex: 0x40200a)
        case .red: return Color(hex: 0x3d1209)
        }
    }

    private func haloColor(_ g: KeyGlow) -> Color {
        switch g {
        case .off: return .clear
        case .green: return Color(hex: 0x8fe04a).opacity(0.65)
        case .amber, .amberBlink: return Color(hex: 0xffc04a).opacity(0.6)
        case .orange: return Color(hex: 0xff9a3c).opacity(0.6)
        case .red: return Color(hex: 0xff8a70).opacity(0.6)
        }
    }
}

// MARK: - fælles fyld til tasterne (slukket hvid plast / lyser grønt indefra)

enum KeyPaint {
    static let off = LinearGradient(stops: [.init(color: Color(hex: 0xecedea), location: 0),
                                            .init(color: Color(hex: 0xdfe0dc), location: 0.5),
                                            .init(color: Color(hex: 0xcfd0cb), location: 1)],
                                    startPoint: .top, endPoint: .bottom)
    /// grøn med "brændt" lyskegle i midten (som på denon): næsten hvid inderst, mættet grøn ud mod kanten
    static func green(radius: CGFloat) -> RadialGradient {
        RadialGradient(stops: [.init(color: Color(hex: 0xffffff), location: 0),
                               .init(color: Color(hex: 0xf1ffd6), location: 0.22),
                               .init(color: Color(hex: 0xa8e86a), location: 0.5),
                               .init(color: Color(hex: 0x4f9a2c), location: 1)],
                       center: UnitPoint(x: 0.5, y: 0.47), startRadius: 0, endRadius: radius)
    }
    static func amber(radius: CGFloat) -> RadialGradient {
        RadialGradient(stops: [.init(color: Color(hex: 0xffffff), location: 0),
                               .init(color: Color(hex: 0xfff3cf), location: 0.22),
                               .init(color: Color(hex: 0xffc85a), location: 0.5),
                               .init(color: Color(hex: 0xd18a1c), location: 1)],
                       center: UnitPoint(x: 0.5, y: 0.47), startRadius: 0, endRadius: radius)
    }
}

// MARK: - lille firkantet tast (streams): hvid, lyser grønt når den er aktiv

struct SquareKey: View {
    var on: Bool
    var size: CGFloat = 22
    var pressed: Bool = false

    var body: some View {
        let frame: CGFloat = size + 2.8
        return ZStack {
            // tynd sort fatning med lys kant forneden
            RoundedRectangle(cornerRadius: 1.8).fill(Color.white.opacity(0.8))
                .frame(width: frame, height: frame).offset(y: 0.8)
            RoundedRectangle(cornerRadius: 1.5).fill(Color(hex: 0x1f201f))
                .frame(width: frame, height: frame)
            ZStack {
                if on {
                    RoundedRectangle(cornerRadius: 1).fill(KeyPaint.green(radius: size * 0.75))
                } else {
                    RoundedRectangle(cornerRadius: 1).fill(KeyPaint.off)
                }
                VStack(spacing: 0) {
                    Rectangle().fill(Color.white.opacity(0.9)).frame(height: 0.9)
                    RoundedRectangle(cornerRadius: 0.6)
                        .fill(Color.white.opacity(0.25))
                        .frame(height: size * 0.3)
                        .padding(.horizontal, 2)
                        .padding(.top, 1.1)
                    Spacer(minLength: 0)
                    Rectangle().fill(Color.black.opacity(0.25)).frame(height: 0.9)
                }
                if pressed && !on { Color.black.opacity(0.08) }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 1))
            .shadow(color: on ? Color(hex: 0xa9e07f).opacity(0.5) : .clear, radius: on ? 4 : 0)
        }
        .frame(width: frame + 1, height: frame + 1)
    }
}

// MARK: - 7-segment tal (counteren i displayet), let skråt som på et gammelt deck

struct SegmentDisplay: View {
    var text: String
    var height: CGFloat = 42
    var color: Color = Theme.lcd

    private var w: CGFloat { height * 23 / 42 }
    private var th: CGFloat { height * 4.8 / 42 }
    private var gap: CGFloat { height * 6.6 / 42 }
    /// hvor meget toppen hælder til højre
    var slant: CGFloat { height * CGFloat(tan(6.0 * Double.pi / 180.0)) }

    private static let segments: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc",
        "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg", "-": "g"
    ]

    var totalWidth: CGFloat {
        var x: CGFloat = 0
        for ch in text { x += (ch == ":" ? th + gap : w + gap) }
        return max(0, x - gap) + slant
    }

    var body: some View {
        Canvas { ctx, _ in
            var cx: CGFloat = 0
            for ch in text {
                if ch == ":" {
                    for fy in [0.3, 0.72] as [CGFloat] {
                        let yy: CGFloat = height * fy
                        ctx.fill(poly([(cx, yy - th / 2), (cx + th, yy - th / 2), (cx + th, yy + th / 2), (cx, yy + th / 2)]),
                                 with: .color(color))
                    }
                    cx += th + gap
                    continue
                }
                let lit: String = Self.segments[ch] ?? ""
                for k in "abcdefg" {
                    let on: Bool = lit.contains(k)
                    ctx.fill(segment(k, cx), with: .color(color.opacity(on ? 1 : 0.08)))
                }
                cx += w + gap
            }
        }
        .frame(width: totalWidth, height: height)
        .accessibilityLabel(text)
    }

    /// skråt: toppen rykkes slant til højre, bunden står stille
    private func poly(_ pts: [(CGFloat, CGFloat)]) -> Path {
        var p = Path()
        for (i, pt) in pts.enumerated() {
            let x: CGFloat = pt.0 + slant * (1 - pt.1 / height)
            let q = CGPoint(x: x, y: pt.1)
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.closeSubpath()
        return p
    }

    private func segment(_ k: Character, _ x: CGFloat) -> Path {
        let g: CGFloat = 1.0
        let t2: CGFloat = th / 2
        let hh: CGFloat = height / 2
        let x0: CGFloat = x + t2
        let x1: CGFloat = x + w - t2
        func hz(_ yc: CGFloat) -> [(CGFloat, CGFloat)] {
            [(x0 + g, yc), (x0 + g + t2, yc - t2), (x1 - g - t2, yc - t2),
             (x1 - g, yc), (x1 - g - t2, yc + t2), (x0 + g + t2, yc + t2)]
        }
        func vt(_ xc: CGFloat, _ y0: CGFloat, _ y1: CGFloat) -> [(CGFloat, CGFloat)] {
            [(xc, y0 + g), (xc + t2, y0 + g + t2), (xc + t2, y1 - g - t2),
             (xc, y1 - g), (xc - t2, y1 - g - t2), (xc - t2, y0 + g + t2)]
        }
        switch k {
        case "a": return poly(hz(t2))
        case "g": return poly(hz(hh))
        case "d": return poly(hz(height - t2))
        case "f": return poly(vt(x + t2, t2, hh))
        case "b": return poly(vt(x + w - t2, t2, hh))
        case "e": return poly(vt(x + t2, hh, height - t2))
        default:  return poly(vt(x + w - t2, hh, height - t2))   // c
        }
    }
}
