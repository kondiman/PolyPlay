import SwiftUI
import AppKit

// MARK: - classic: det grønne display med 7-segment tæller, spektrum/eq og cover

struct ClassicDisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter

    // målene fra designet (displayet er 904 × 180)
    static let width: CGFloat = PolyPlayApp.size.width - 56
    static let height: CGFloat = 180
    private let counterX: CGFloat = 192     // flugter med album-stregen
    private let infoX: CGFloat = 368        // flugter med tracks-stregen
    private let vuX: CGFloat = 650          // flugter med favourite streams-stregen
    private let small: Font = Theme.font(12)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            at(cover, 16, top: 16)

            counterBlock
            infoBlock

            // vu / eq: formatlinjen står på samme linje som "next" og "3 of 11"
            at(VUOrEQ(meter: meter, eq: EQSettings.shared, formatLine: formatLine), vuX, lastBaseline: 136)

            at(ProgressBar(meter: meter).frame(width: Self.width - 16 - counterX), counterX, top: 159.5 - 6)
        }
        .frame(width: Self.width, height: Self.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.displayBG))
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x9a9c99), lineWidth: 1))
    }

    // MARK: placering (overlay påvirker ikke størrelsen, så grundlinjer kan sættes præcist)

    private func at<V: View>(_ v: V, _ x: CGFloat, top y: CGFloat) -> some View {
        Color.clear.overlay(v.offset(x: x, y: y), alignment: .topLeading)
    }
    private func at<V: View>(_ v: V, _ x: CGFloat, baseline y: CGFloat) -> some View {
        Color.clear.overlay(v.alignmentGuide(.top) { $0[.firstTextBaseline] }.offset(x: x, y: y),
                            alignment: .topLeading)
    }
    private func at<V: View>(_ v: V, _ x: CGFloat, lastBaseline y: CGFloat) -> some View {
        Color.clear.overlay(v.alignmentGuide(.top) { $0[.lastTextBaseline] }.offset(x: x, y: y),
                            alignment: .topLeading)
    }

    private func text(_ s: String, _ font: Font, _ color: Color, monospaced: Bool = false) -> some View {
        Text(s)
            .font(monospaced ? font.monospacedDigit() : font)
            .foregroundColor(color)
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
    }

    // tæller: 7-segment tal, tid/resttid, track 3 of 11
    private var counterBlock: some View {
        let seg = SegmentDisplay(text: formatTime(meter.position), height: 42)
        return ZStack(alignment: .topLeading) {
            Color.clear
            at(seg, counterX + 2 - seg.slant, top: 28)
            at(text(durationText, small, Theme.lcdDim, monospaced: true), counterX, baseline: 90)
            at(text(trackLabel, small, Theme.lcdDim), counterX, baseline: 112)
            at(text(trackNumberText, Theme.font(20), Theme.lcd), counterX, baseline: 136)
        }
    }

    // kunstner, titel, album · år · genre, næste
    private var infoBlock: some View {
        let w: CGFloat = vuX - infoX - 14
        return ZStack(alignment: .topLeading) {
            Color.clear
            at(text(line1, small, Theme.lcdDim).frame(width: w, alignment: .leading), infoX, baseline: 37)
            at(text(line2, Theme.font(27, .medium), Theme.lcd).frame(width: w, alignment: .leading), infoX, baseline: 70)
            at(text(line3, small, Theme.lcdDim).frame(width: w, alignment: .leading), infoX, baseline: 90)
            at(text(player.nextText, small, Theme.lcdDim).frame(width: w, alignment: .leading), infoX, baseline: 136)
        }
    }

    private var trackNumberText: String {
        guard let tp = player.trackPosition else { return "" }
        return "\(tp.0) of \(tp.1)"
    }

    private var trackLabel: String {
        trackNumberText.isEmpty ? "" : "track"
    }

    /// mp3 · 320 kbps · 44.1 khz · stereo (eller fejl)
    private var formatLine: String {
        if let e = player.errorText { return e }
        return [player.formatInfo, player.formatInfo2].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var durationText: String {
        if player.isLive { return "live" }
        guard player.duration > 0 else { return "/ --:--" }
        let left: Double = max(0, player.duration - meter.position)
        return "/ " + formatTime(player.duration) + "   −" + formatTime(left)
    }

    private var line1: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return player.streamParts?.artist ?? s.name.lowercased() }
        return "poly play"
    }
    private var line2: String {
        if let t = player.current { return t.title.lowercased() }
        if let s = player.currentStream {
            if let p = player.streamParts { return p.title }
            return player.streamTitle.isEmpty ? s.name.lowercased() : player.streamTitle
        }
        return "ready"
    }
    private var line3: String {
        if let t = player.current {
            return [t.album.lowercased(), t.year, t.genre.lowercased()].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if let s = player.currentStream {
            return player.streamParts != nil ? s.name.lowercased() : (URL(string: s.url)?.host ?? "")
        }
        return "choose a track"
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x1a1b1a))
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
                    .fill(LinearGradient(colors: [Color(hex: 0x5d6f55), Color(hex: 0x1e241c)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 148, height: 148)
                Circle().fill(Theme.lcd.opacity(0.55)).frame(width: 64, height: 64).offset(x: 18, y: -11)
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

/// VU / spektrum: almindelige søjler (tegnes om hver gang værdierne ændrer sig)
struct SpectrumView: View {
    var values: [Float]
    var body: some View {
        GeometryReader { geo in
            let n: Int = max(1, values.count)
            let step: CGFloat = geo.size.width / CGFloat(n)
            let barWidth: CGFloat = step * 0.62
            HStack(alignment: .bottom, spacing: step - barWidth) {
                ForEach(0..<values.count, id: \.self) { i in
                    let h: CGFloat = max(2, CGFloat(values[i]) * geo.size.height)
                    Rectangle()
                        .fill(Theme.lcd.opacity(0.85))
                        .frame(width: barWidth, height: h)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
        .accessibilityHidden(true)
    }
}

struct ProgressBar: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter
    @State private var dragFraction: Double?

    private var progress: Double {
        guard player.duration > 0 else { return 0 }
        return min(1, meter.position / player.duration)
    }

    var body: some View {
        GeometryReader { geo in
            let frac: Double = dragFraction ?? progress
            let x: CGFloat = geo.size.width * CGFloat(frac)
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0x1d1f1d)).frame(height: 3)
                if !player.isLive {
                    Capsule().fill(Theme.lcdDim).frame(width: max(0, x), height: 3)
                    Circle().fill(Theme.lcd).frame(width: 9, height: 9).offset(x: x - 4.5)
                }
            }
            .frame(height: 12)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard !player.isLive, player.duration > 0 else { return }
                        let f: Double = Double(g.location.x / geo.size.width)
                        dragFraction = max(0, min(1, f))
                    }
                    .onEnded { g in
                        guard !player.isLive, player.duration > 0 else { return }
                        let f: Double = Double(g.location.x / geo.size.width)
                        player.seek(toFraction: max(0, min(1, f)))
                        dragFraction = nil
                    }
            )
        }
        .frame(height: 12)
    }
}

// MARK: - vu-meter eller eq (skiftes med den lille tekst nederst til højre)

struct VUOrEQ: View {
    @ObservedObject var meter: Meter
    @ObservedObject var eq: EQSettings
    var formatLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if eq.showEQ {
                EQView(eq: eq)
                    .frame(width: 238, height: 86)
            } else {
                // kun spektret; de sidste to værdier er L/R til mpc-displayet
                SpectrumView(values: Array(meter.spectrum.prefix(SpectrumAnalyzer.bands)))
                    .frame(width: 238, height: 66)
            }
            HStack(spacing: 8) {
                if eq.showEQ {
                    Button(action: { eq.flat() }) {
                        Text("flat").font(Theme.font(12))
                            .foregroundColor(eq.isFlat ? Theme.lcdDim.opacity(0.5) : Theme.lcdDim)
                    }
                    .buttonStyle(.plain)
                    .disabled(eq.isFlat)
                } else {
                    Text(formatLine)
                        .font(Theme.font(12)).foregroundColor(Theme.lcdDim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button(action: { eq.showEQ.toggle() }) {
                    Text(eq.showEQ ? "vu" : "eq")
                        .font(Theme.font(12, .semibold))
                        .foregroundColor(eq.isFlat || eq.showEQ ? Theme.lcdDim : Theme.lcd)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(eq.showEQ ? "show vu meter" : "show equalizer")
            }
            .frame(width: 238)
        }
    }
}
