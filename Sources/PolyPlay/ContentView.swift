import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var streams: StreamStore
    @EnvironmentObject var video: VideoController
    @ObservedObject var browser: Browser

    /// displayets bredde, og højden når en film vises (filmens format, højst 16:9)
    private let displayWidth: CGFloat = PolyPlayApp.size.width - 56
    private var videoHeight: CGFloat {
        let h = displayWidth / max(0.5, video.aspect)
        return min(h, (displayWidth / 16 * 9).rounded())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.top, 34)
            HLine().padding(.top, 18)

            // displayet: musik, eller rullet ned med film
            Group {
                if video.isActive {
                    VideoDisplayView(video: video, clock: video.clock, width: displayWidth, height: videoHeight)
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity))
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        SectionTitle(text: "player")
                        DisplayView(meter: player.meter)
                    }
                    .transition(.opacity)
                }
            }
            // højden animeres: displayet "ruller ned" til filmens format og op igen
            .frame(height: video.isActive ? videoHeight + 40 : 182, alignment: .top)
            .clipped()
            .acceptsVideoDrop(video)
            .padding(.top, video.isActive ? 16 : 22)

            // venstre: tangenter + bibliotek · højre: favoritstreams hele vejen ned
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    controls
                    if !video.isActive {
                        HLine().padding(.top, 24)
                        LibraryPane(browser: browser)
                            .padding(.top, 20)
                            .transition(.opacity)
                    }
                }
                .frame(width: 626)
                .frame(maxHeight: .infinity, alignment: .top)
                if !video.isActive {
                    VLine().padding(.leading, 24).padding(.trailing, 22)
                    StreamsPane()
                        .transition(.opacity)
                }
            }
            .padding(.top, video.isActive ? 18 : 22)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.front.ignoresSafeArea())
        .foregroundColor(Theme.text)
        .onAppear {
            browser.library = library
            browser.player = player
            browser.video = video
            video.attach(player: player)
            NowPlaying.shared.attach(player: player, video: video, browser: browser)
            browser.ensureSelection()
            browser.installKeyMonitor()
            DispatchQueue.main.async { AppDelegate.lockWindows() }
        }
        .onChange(of: library.artists) { _ in
            browser.ensureSelection()
        }
        .onChange(of: player.current) { t in
            if let t, browser.album?.tracks.contains(t) == true {
                browser.trackID = t.id
                browser.scrollTrack = t.id
            }
        }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("poly play").font(Theme.font(28, .medium)).fixedSize()
                Text("music player").font(Theme.font(12)).foregroundColor(Theme.secondary).fixedSize()
            }
            .frame(width: 240, alignment: .leading)
            Vents()
            Spacer(minLength: 16)
            HStack(spacing: 4) {
                Knob(value: $player.volume, radius: 20, label: "volume", bigScale: false)
                    .frame(width: 92, height: 56)
                Text("volume").font(Theme.font(11)).foregroundColor(Theme.text).fixedSize()
            }
            Spacer(minLength: 16)
            Lamp(on: player.state == .playing || video.isPlaying)
            Text("on").font(Theme.font(11, .medium)).padding(.leading, 10).fixedSize()
        }
    }

    // MARK: tangenter

    /// tangentbankerne: open til venstre, transport fra det store tal i displayet, så shuffle/repeat
    private var controls: some View {
        let v = video.isActive
        // displayets tæller starter 16 (indryk) + 120 (cover) + 18 (afstand) inde i displayet
        let counterX: CGFloat = 154
        let openBankWidth = KeyBank.capW + 2 * KeyBank.gap + 4
        return HStack(alignment: .top, spacing: 0) {
            KeyBank(items: [
                ConsoleKeyItem(symbol: "eject.fill", label: "open") { video.openPanel() }
            ])
            Spacer().frame(width: counterX - openBankWidth)
            KeyBank(items: [
                ConsoleKeyItem(symbol: "backward.end.fill", label: v ? "−10 s" : "prev") {
                    v ? video.skip(-10) : player.previous()
                },
                ConsoleKeyItem(symbol: "play.fill", label: "play",
                               glow: (v ? video.isPlaying : player.state == .playing) ? .green : .off) {
                    v ? video.play() : playOrStart()
                },
                ConsoleKeyItem(symbol: "pause.fill", label: "pause",
                               glow: (v ? !video.isPlaying : player.state == .paused) ? .amber : .off) {
                    if v { video.togglePause() }
                    else if player.state == .paused { player.resume() } else { player.pause() }
                },
                ConsoleKeyItem(symbol: "stop.fill", label: "stop", flashRed: true) {
                    v ? video.close() : player.stop()
                },
                ConsoleKeyItem(symbol: "forward.end.fill", label: v ? "+10 s" : "next") {
                    v ? video.skip(10) : player.next()
                }
            ])
            Spacer().frame(width: 22)
            KeyBank(items: [
                ConsoleKeyItem(symbol: "shuffle", label: "shuffle",
                               glow: player.shuffle && !v ? .green : .off, disabled: v) { player.shuffle.toggle() },
                ConsoleKeyItem(symbol: "repeat", label: "repeat",
                               glow: player.repeatAll && !v ? .green : .off, disabled: v) { player.repeatAll.toggle() }
            ])
            Spacer(minLength: 0)
        }
    }

    /// "afspil" uden noget i gang: spil det markerede nummer eller album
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

// MARK: - display

struct DisplayView: View {
    @EnvironmentObject var player: Player
    @ObservedObject var meter: Meter

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            cover
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 18) {
                    counter.frame(width: 150, alignment: .leading)
                    info.frame(maxWidth: .infinity, alignment: .leading)
                    vu.frame(width: 238)
                }
                .frame(height: 104, alignment: .top)
                ProgressBar(meter: meter)
                    .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .frame(height: 150)
        .background(RoundedRectangle(cornerRadius: 4).fill(Theme.displayBG))
        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x9a9c99), lineWidth: 1))
    }

    // tid, resttid, nummer x af y, format
    private var counter: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(formatTime(meter.position))
                .font(.system(size: 40, weight: .light).monospacedDigit())
                .foregroundColor(Theme.lcd)
                .fixedSize()
            Text(durationText)
                .font(.system(size: 12).monospacedDigit())
                .foregroundColor(Theme.lcdDim)
                .fixedSize()
            Text(player.trackOfText)
                .font(Theme.font(12)).foregroundColor(Theme.lcdDim)
                .padding(.top, 10)
            Spacer(minLength: 0)
        }
        .lineLimit(1)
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

    // kunstner, titel, album · år, genre, næste
    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(line1).font(Theme.font(13)).foregroundColor(Theme.lcdDim)
            Text(line2).font(Theme.font(22, .medium)).foregroundColor(Theme.lcd)
            Text(line3).font(Theme.font(13)).foregroundColor(Theme.lcdDim)
            Text(line4).font(Theme.font(11)).foregroundColor(Theme.lcdDim)
            Spacer(minLength: 0)
            Text(player.nextText).font(Theme.font(10)).foregroundColor(Theme.lcdDim)
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.top, 4)
    }

    private var line1: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return s.name.lowercased() }
        return "poly play"
    }
    private var line2: String {
        if let t = player.current { return t.title.lowercased() }
        if let s = player.currentStream { return player.streamTitle.isEmpty ? s.name.lowercased() : player.streamTitle }
        return "ready"
    }
    private var line3: String {
        if let t = player.current {
            return t.year.isEmpty ? t.album.lowercased() : t.album.lowercased() + " · " + t.year
        }
        if let s = player.currentStream { return URL(string: s.url)?.host ?? "" }
        return "choose a track"
    }
    private var line4: String {
        if let t = player.current { return t.genre.lowercased() }
        return ""
    }

    private var vu: some View {
        VUOrEQ(meter: meter, eq: EQSettings.shared, formatLine: formatLine)
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x1a1b1a))
            if let img = player.artwork {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 118, height: 118)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x5d6f55), Color(hex: 0x1e241c)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 118, height: 118)
                Circle().fill(Theme.lcd.opacity(0.55)).frame(width: 52, height: 52).offset(x: 14, y: -9)
            }
        }
        .frame(width: 120, height: 120)
        .accessibilityLabel("cover")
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

// MARK: - bibliotek

struct LibraryPane: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject var browser: Browser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                SectionTitle(text: "library")
                Text(library.folderDisplay)
                    .font(Theme.font(12, .semibold))
                    .foregroundColor(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Text(status)
                    .font(Theme.font(11))
                    .foregroundColor(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                PushButton(label: "choose folder") { library.chooseFolder() }
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 4 }
            }
            .padding(.bottom, 16)

            HStack(spacing: 0) {
                header("artist", .artists).frame(width: 190, alignment: .leading)
                header("album", .albums).frame(width: 190, alignment: .leading)
                header("tracks", .tracks)
                Spacer()
            }
            HLine().padding(.top, 8)

            HStack(alignment: .top, spacing: 0) {
                artistColumn.frame(width: 176)
                VLine().padding(.trailing, 12)
                albumColumn.frame(width: 176)
                VLine().padding(.trailing, 12)
                trackColumn.frame(maxWidth: .infinity)
            }
            .padding(.top, 6)
        }
    }

    private var status: String {
        if library.isScanning { return "loading … \(library.scanned) tracks" }
        if library.folder == nil { return "" }
        return "double-click to play · type to jump"
    }

    /// kolonneoverskrift; den aktive (piletasterne) får en grøn streg
    private func header(_ s: String, _ c: Browser.Column) -> some View {
        let active: Bool = browser.column == c
        return Text(s)
            .font(Theme.font(11, .semibold))
            .foregroundColor(active ? Theme.text : Theme.secondary)
            .fixedSize()
            .overlay(
                Rectangle()
                    .fill(Theme.greenTop)
                    .frame(height: 2)
                    .opacity(active ? 1 : 0)
                    .offset(y: 9),
                alignment: .bottom
            )
            .onTapGesture { browser.goTo(c) }
    }

    // kunstnere
    private var artistColumn: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if library.folder == nil {
                        Text("choose a music folder").font(Theme.font(12)).foregroundColor(Theme.secondary).padding(.top, 6)
                    }
                    ForEach(browser.artists) { a in
                        Row(text: a.name, marked: browser.artistID == a.id, bold: browser.artistID == a.id)
                            .id(a.id)
                            .onTapGesture(count: 2) {
                                if let first = a.albums.first { player.playAlbum(first) }
                            }
                            .simultaneousGesture(TapGesture().onEnded {
                                browser.column = .artists
                                browser.selectArtist(a.id)
                            })
                    }
                }
                .padding(.vertical, 6)
            }
            .onChange(of: browser.scrollArtist) { id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    // album
    private var albumColumn: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(browser.albums) { al in
                        Row(text: al.name, marked: browser.albumID == al.id, bold: browser.albumID == al.id)
                            .id(al.id)
                            .onTapGesture(count: 2) { player.playAlbum(al) }
                            .simultaneousGesture(TapGesture().onEnded {
                                browser.column = .albums
                                browser.selectAlbum(al.id)
                            })
                    }
                }
                .padding(.vertical, 6)
            }
            .onChange(of: browser.scrollAlbum) { id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }

    // numre
    private var trackColumn: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(browser.tracks) { t in
                        let playing: Bool = player.current == t
                        let active: Bool = playing || browser.trackID == t.id
                        HStack(spacing: 0) {
                            Marker(on: playing, selected: browser.trackID == t.id)
                                .frame(width: 16, alignment: .leading)
                            Text(t.number > 0 ? String(format: "%02d", t.number) : "  ")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundColor(Theme.secondary)
                                .frame(width: 24, alignment: .leading)
                            Text(t.title.lowercased())
                                .font(active ? Theme.font(12, .semibold) : Theme.font(12))
                                .foregroundColor(active ? Theme.text : Theme.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(shortTime(t.duration))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundColor(Theme.secondary)
                        }
                        .frame(height: 24)
                        .contentShape(Rectangle())
                        .id(t.id)
                        .onTapGesture(count: 2) { player.play(t, queue: browser.tracks) }
                        .simultaneousGesture(TapGesture().onEnded {
                            browser.column = .tracks
                            browser.trackID = t.id
                        })
                    }
                }
                .padding(.vertical, 6)
                .padding(.trailing, 4)
            }
            .onChange(of: browser.scrollTrack) { id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
    }
}

func shortTime(_ d: Double) -> String {
    guard d > 0 else { return "" }
    let s: String = formatTime(d)
    return s.hasPrefix("0") ? String(s.dropFirst()) : s
}

struct Marker: View {
    var on: Bool
    var selected: Bool = false
    var body: some View {
        ZStack {
            if on {
                Circle().fill(Theme.greenTop)
                Circle().stroke(Color(hex: 0x43553a), lineWidth: 0.6)
            } else if selected {
                Circle().fill(Color(hex: 0x8a8c8c))
            }
        }
        .frame(width: 6.4, height: 6.4)
    }
}

struct Row: View {
    var text: String
    var marked: Bool
    var bold: Bool
    var body: some View {
        HStack(spacing: 0) {
            Marker(on: marked).frame(width: 16, alignment: .leading)
            Text(text.lowercased())
                .font(Theme.font(12, bold ? .semibold : .regular))
                .foregroundColor(bold ? Theme.text : Theme.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .frame(height: 24)
        .contentShape(Rectangle())
    }
}

// MARK: - streams

struct StreamsPane: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var streams: StreamStore

    @State private var newLink = ""
    @State private var invalid = false
    @State private var dragging: StreamItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "favourite streams").padding(.bottom, 12)

            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(streams.items) { s in
                        let on = player.currentStream?.id == s.id && player.state == .playing
                        HStack(alignment: .center, spacing: 10) {
                            PushCap(on: on)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name.lowercased()).font(Theme.font(12)).lineLimit(1)
                                Text(shortURL(s.url))
                                    .font(Theme.font(9.5))
                                    .foregroundColor(Theme.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 0)
                            Grip()
                        }
                        .frame(height: 38)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if on { player.stop() } else { player.playStream(s) }
                        }
                        .onDrag {
                            dragging = s
                            return NSItemProvider(object: s.id.uuidString as NSString)
                        }
                        .onDrop(of: [UTType.text],
                                delegate: StreamDropDelegate(target: s, store: streams, dragging: $dragging))
                        .contextMenu {
                            Button("rename") { rename(s) }
                            Button("copy link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(s.url, forType: .string)
                            }
                            Divider()
                            Button("delete") { streams.remove(s) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            HStack(spacing: 8) {
                TextField(invalid ? "invalid link – try again" : "paste stream link …", text: $newLink)
                    .textFieldStyle(.plain)
                    .font(Theme.font(11))
                    .onSubmit(add)
                Button(action: add) {
                    Text("+ add").font(Theme.font(11, .semibold)).foregroundColor(Theme.text)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0xf4f5f3)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Theme.line, lineWidth: 1))
            .padding(.top, 8)
        }
    }

    private func rename(_ item: StreamItem) {
        let alert = NSAlert()
        alert.messageText = "rename stream"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = item.name
        alert.accessoryView = field
        alert.addButton(withTitle: "save")
        alert.addButton(withTitle: "cancel")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            streams.rename(item, to: field.stringValue)
        }
    }

    private func add() {
        if streams.add(newLink) {
            newLink = ""
            invalid = false
            Browser.releaseTextFocus()
        } else {
            newLink = ""
            invalid = true
        }
    }

    private func shortURL(_ s: String) -> String {
        s.replacingOccurrences(of: #"^[a-z]+://"#, with: "", options: .regularExpression)
    }
}

// MARK: - træk streams op og ned

struct Grip: View {
    var body: some View {
        VStack(spacing: 2.4) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 0.8).fill(Color(hex: 0x8a8c8a)).frame(width: 12, height: 1.6)
            }
        }
        .frame(width: 20, height: 20)
        .accessibilityLabel("drag to move")
    }
}

struct StreamDropDelegate: DropDelegate {
    let target: StreamItem
    let store: StreamStore
    @Binding var dragging: StreamItem?

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d.id != target.id,
              let from = store.items.firstIndex(where: { $0.id == d.id }),
              let to = store.items.firstIndex(where: { $0.id == target.id }) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            store.items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

// MARK: - vu-meter eller eq (skiftes med den lille tekst nederst til højre)

struct VUOrEQ: View {
    @ObservedObject var meter: Meter
    @ObservedObject var eq: EQSettings
    var formatLine: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if eq.showEQ {
                EQView(eq: eq)
                    .frame(width: 238, height: 86)
            } else {
                SpectrumView(values: meter.spectrum)
                    .frame(width: 238, height: 72)
            }
            HStack(spacing: 8) {
                if eq.showEQ {
                    Button(action: { eq.flat() }) {
                        Text("flat").font(Theme.font(10))
                            .foregroundColor(eq.isFlat ? Theme.lcdDim.opacity(0.5) : Theme.lcdDim)
                    }
                    .buttonStyle(.plain)
                    .disabled(eq.isFlat)
                } else {
                    Text(formatLine)
                        .font(Theme.font(10)).foregroundColor(Theme.lcdDim)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Button(action: { eq.showEQ.toggle() }) {
                    Text(eq.showEQ ? "vu" : "eq")
                        .font(Theme.font(10, .semibold))
                        .foregroundColor(eq.isFlat || eq.showEQ ? Theme.lcdDim : Theme.lcd)
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel(eq.showEQ ? "show vu meter" : "show equalizer")
            }
            .frame(width: 238)
        }
        .padding(.top, eq.showEQ ? 0 : 10)
    }
}
