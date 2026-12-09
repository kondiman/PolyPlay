import SwiftUI
import Combine

/// 10-bånds EQ (classic-displayet): indstillingerne huskes mellem gangene.
@MainActor
final class EQSettings: ObservableObject {
    static let shared = EQSettings()
    nonisolated static let bandCount = 10
    static let frequencies: [Float] = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let labels = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    static let range: Float = 12

    @Published var gains: [Float] {
        didSet { UserDefaults.standard.set(gains.map { Double($0) }, forKey: "eqGains") }
    }
    /// vis EQ i stedet for VU-meteret
    @Published var showEQ: Bool {
        didSet { UserDefaults.standard.set(showEQ, forKey: "eqShown") }
    }

    private init() {
        let saved = (UserDefaults.standard.array(forKey: "eqGains") as? [Double])?.map { Float($0) }
        gains = (saved?.count == Self.bandCount) ? saved! : Array(repeating: 0, count: Self.bandCount)
        showEQ = UserDefaults.standard.bool(forKey: "eqShown")
    }

    func set(_ i: Int, _ g: Float) {
        guard gains.indices.contains(i) else { return }
        let v = max(-Self.range, min(Self.range, g))
        // lille snap til 0 dB
        gains[i] = abs(v) < 0.4 ? 0 : v
    }

    func flat() { gains = Array(repeating: 0, count: Self.bandCount) }

    var isFlat: Bool { gains.allSatisfy { $0 == 0 } }
}


// MARK: - visningen (i VU-feltet på classic-displayet)

struct EQView: View {
    @ObservedObject var eq: EQSettings
    @State private var dragStart: [Int: Float] = [:]

    private let knob: CGFloat = 9

    var body: some View {
        GeometryReader { geo in
            let n = EQSettings.labels.count
            let labelH: CGFloat = 14
            let trackTop: CGFloat = knob / 2
            let trackBottom: CGFloat = geo.size.height - labelH - knob / 2
            let mid = (trackTop + trackBottom) / 2
            let half = (trackBottom - trackTop) / 2
            let step = (geo.size.width - knob) / CGFloat(n - 1)
            let xs: [CGFloat] = (0..<n).map { knob / 2 + CGFloat($0) * step }
            let ys: [CGFloat] = (0..<n).map { mid - CGFloat(eq.gains[$0] / EQSettings.range) * half }

            ZStack(alignment: .topLeading) {
                // 0 dB-linje
                Rectangle().fill(Theme.lcdDim.opacity(0.35))
                    .frame(width: geo.size.width, height: 1)
                    .offset(y: mid - 0.5)
                // kurve gennem håndtagene
                Path { p in
                    p.move(to: CGPoint(x: xs[0], y: ys[0]))
                    for i in 1..<n { p.addLine(to: CGPoint(x: xs[i], y: ys[i])) }
                }
                .stroke(Theme.lcd.opacity(0.35), lineWidth: 1)

                ForEach(0..<n, id: \.self) { i in
                    band(i, x: xs[i], y: ys[i], top: trackTop, bottom: trackBottom, mid: mid, half: half)
                    Text(EQSettings.labels[i])
                        .font(Theme.font(8))
                        .foregroundColor(Theme.lcdDim)
                        .fixedSize()
                        .position(x: xs[i], y: geo.size.height - labelH / 2 + 2)
                }
            }
        }
    }

    private func band(_ i: Int, x: CGFloat, y: CGFloat, top: CGFloat, bottom: CGFloat, mid: CGFloat, half: CGFloat) -> some View {
        let fillTop = min(mid, y), fillBottom = max(mid, y)
        return ZStack(alignment: .topLeading) {
            // skinne
            Capsule().fill(Color(hex: 0x1d1f1d))
                .frame(width: 2, height: bottom - top)
                .position(x: x, y: (top + bottom) / 2)
            // fyld fra 0 dB til værdien
            Rectangle().fill(Theme.lcdDim)
                .frame(width: 2, height: max(0, fillBottom - fillTop))
                .position(x: x, y: (fillTop + fillBottom) / 2)
            // rundt håndtag som på tidslinjen
            Circle().fill(Theme.lcd)
                .frame(width: knob, height: knob)
                .position(x: x, y: y)
            // greb-område (bredere end selve skinnen)
            Rectangle().fill(Color.white.opacity(0.001))
                .frame(width: 20, height: bottom - top + knob)
                .position(x: x, y: (top + bottom) / 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if dragStart[i] == nil { dragStart[i] = eq.gains[i] }
                            let delta = Float(-g.translation.height / max(1, half)) * EQSettings.range
                            eq.set(i, (dragStart[i] ?? 0) + delta)
                        }
                        .onEnded { _ in dragStart[i] = nil }
                )
                .simultaneousGesture(TapGesture(count: 2).onEnded { eq.set(i, 0) })
                .accessibilityElement()
                .accessibilityLabel("eq \(EQSettings.labels[i]) hz")
                .accessibilityValue(String(format: "%+.1f db", eq.gains[i]))
                .accessibilityAdjustableAction { dir in
                    switch dir {
                    case .increment: eq.set(i, eq.gains[i] + 1)
                    case .decrement: eq.set(i, eq.gains[i] - 1)
                    @unknown default: break
                    }
                }
        }
    }
}
