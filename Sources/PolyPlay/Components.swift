import SwiftUI

// MARK: - linjer (1 px grå med 1 px hvid under / til højre)

struct HLine: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(height: 1)
            Rectangle().fill(Color.white).frame(height: 1)
        }
    }
}

struct VLine: View {
    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Theme.line).frame(width: 1)
            Rectangle().fill(Color.white).frame(width: 1)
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
                    dot(0, 0.8, 2.1, .white)
                    dot(0, 0, 2.1, Color(hex: 0x454745))
                    dot(0, -0.35, 1.5, Color(hex: 0x232423))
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
                    Text(label).font(Theme.font(11)).foregroundColor(Theme.text)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(pressed: $pressed))
        .accessibilityLabel(label ?? "knap")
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

    var body: some View {
        VStack(spacing: bigScale ? 6 : 8) {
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
            .accessibilityValue("\(Int(value * 10)) af 10")
            .accessibilityAdjustableAction { dir in
                switch dir {
                case .increment: value = min(1, value + 0.05)
                case .decrement: value = max(0, value - 0.05)
                @unknown default: break
                }
            }
            Text(label).font(Theme.font(11, .medium)).foregroundColor(Theme.text)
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
        Text(text).font(Theme.font(15, .semibold)).foregroundColor(Theme.text)
    }
}
