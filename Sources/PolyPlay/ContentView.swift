import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var streams: StreamStore
    @EnvironmentObject var video: VideoController
    @ObservedObject var browser: Browser
    /// classic (grønt display med eq) eller mpc (lcd) – vælges i menuen display
    @AppStorage("displayStyle") private var displayStyle = DisplayStyle.classic.rawValue
    @ObservedObject private var visuals = VisualsController.shared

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
            if Skin.isDN {
                DNStep().padding(.horizontal, -28).padding(.top, 14)
            } else {
                HLine().padding(.top, 18)
            }

            // displayet: musik, eller rullet ned med film
            Group {
                if video.isActive {
                    VideoDisplayView(video: video, clock: video.clock, width: displayWidth, height: videoHeight)
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity))
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if displayStyle == DisplayStyle.dn.rawValue {
                            DNLedge()
                        } else {
                            SectionTitle(text: "player")
                        }
                        if displayStyle == DisplayStyle.dn.rawValue {
                            DNDisplayView(meter: player.meter, power: PowerController.shared)
                        } else if displayStyle == DisplayStyle.nad.rawValue {
                            NADDisplayView(meter: player.meter, power: PowerController.shared)
                        } else if displayStyle == DisplayStyle.mpc.rawValue {
                            MPCDisplayView(meter: player.meter)
                        } else {
                            ClassicDisplayView(meter: player.meter)
                        }
                    }
                    .transition(.opacity)
                }
            }
            // højden animeres: displayet "ruller ned" til filmens format og op igen
            .frame(height: video.isActive ? videoHeight + 40 : 212, alignment: .top)
            .clipped()
            .acceptsVideoDrop(video)
            .padding(.top, video.isActive ? 16 : 22)

            // venstre: tangenter + bibliotek · højre: favoritstreams hele vejen ned
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if displayStyle == DisplayStyle.dn.rawValue && !video.isActive {
                        DNControls(browser: browser, power: PowerController.shared)
                    } else if displayStyle == DisplayStyle.nad.rawValue && !video.isActive {
                        NADControls(browser: browser, power: PowerController.shared)
                    } else {
                        controls
                    }
                    if !video.isActive {
                        HLine().padding(.top, 24)
                        LibraryPane(browser: browser)
                            .padding(.top, 26)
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
        .id(displayStyle)                      // nyt "apparat": alt tegnes om med de nye farver
        .foregroundColor(Theme.text)
        // visuals overtager vinduet (efter 2 min uden aktivitet, eller klik på coveret)
        .overlay(
            Group {
                if visuals.mode == .window {
                    VisualsScreen(engine: visuals.engine, player: player)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }
        )
        .onAppear {
            browser.library = library
            browser.player = player
            browser.video = video
            video.attach(player: player)
            NowPlaying.shared.attach(player: player, video: video, browser: browser)
            VisualsController.shared.attach(player: player, video: video)
            browser.ensureSelection()
            browser.installKeyMonitor()
            DispatchQueue.main.async { AppDelegate.lockWindows() }
            askForFolderOnFirstLaunch()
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

    @ViewBuilder private var header: some View {
        if Skin.isDN {
            HStack(alignment: .top, spacing: 0) {
                Text("poly play").font(Theme.font(34, .medium)).fixedSize()
                    .frame(width: 272, alignment: .leading)
                DNVents().padding(.top, 2)
                Spacer(minLength: 16)
                DNEjectKey { video.openPanel() }
            }
        } else {
            classicHeader
        }
    }

    private var classicHeader: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("poly play").font(Theme.font(28, .medium)).fixedSize()
                Text("music player").font(Theme.font(12))
                    .foregroundColor(Skin.isNAD ? Color(hex: 0xd8392e) : Theme.secondary).fixedSize()
            }
            .frame(width: 240, alignment: .leading)
            Vents()
            Spacer(minLength: 16)
            if Skin.isNAD {
                Text("volume").font(Theme.font(11)).foregroundColor(Theme.secondary).fixedSize()
                    .padding(.trailing, 10)
                NADVolumeKnob(value: $player.volume)
            } else {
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
    }

    // MARK: tangenter

    /// tangentbankerne: open til venstre, transport fra det store tal i displayet, så shuffle/repeat
    private var controls: some View {
        let v = video.isActive
        // transport-banken flugter med album-stregen og tælleren i displayet
        let counterX: CGFloat = 188
        let openBankWidth = KeyBank.capW + 2 * KeyBank.gap + 4
        return HStack(alignment: .top, spacing: 0) {
            KeyBank(items: [
                ConsoleKeyItem(symbol: "eject.fill", label: "open") { video.openPanel() }
            ])
            // lille kontrastknap (som på akai s1000) – kun til mpc-displayet.
            // gemt finesse: ⌘-klik eller højreklik skifter lcd-farven
            ContrastKnob(visible: displayStyle == DisplayStyle.mpc.rawValue && !v)
                .frame(width: counterX - openBankWidth)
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
            Spacer(minLength: 16)
            // shuffle/repeat: højre kant flugter med track-længderne nedenunder
            KeyBank(items: [
                ConsoleKeyItem(symbol: "shuffle", label: "shuffle",
                               glow: player.shuffle && !v ? .amber : .off, disabled: v) { player.shuffle.toggle() },
                ConsoleKeyItem(symbol: "repeat", label: "repeat",
                               glow: player.repeatAll && !v ? .amber : .off, disabled: v) { player.repeatAll.toggle() }
            ])
        }
    }

    /// første gang (ingen musikmappe valgt): spørg efter mappen én gang pr. opstart
    private static var askedForFolder = false
    private func askForFolderOnFirstLaunch() {
        guard library.folder == nil, !Self.askedForFolder else { return }
        Self.askedForFolder = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if library.folder == nil { library.chooseFolder() }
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

// MARK: - kontrastknap til mpc-displayet

struct ContrastKnob: View {
    var visible: Bool
    @AppStorage("lcdContrast") private var contrast = 0.6
    @AppStorage("lcdColor") private var lcdColor = LCDPalette.green.rawValue

    var body: some View {
        VStack(spacing: 10) {
            Knob(value: $contrast, radius: 14, label: "contrast", bigScale: false, detent: 0.6)
                .frame(width: 80, height: 56)
                .simultaneousGesture(TapGesture().onEnded {
                    if NSEvent.modifierFlags.contains(.command) { nextColor() }
                })
                .contextMenu {
                    ForEach(LCDPalette.allCases, id: \.self) { p in
                        Button((p.rawValue == lcdColor ? "✓ " : "   ") + name(p)) { lcdColor = p.rawValue }
                    }
                }
            Text("contrast")
                .font(Theme.font(11))
                .foregroundColor(Theme.text)
                .fixedSize()
        }
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
    }

    private func nextColor() {
        lcdColor = (LCDPalette(rawValue: lcdColor) ?? .green).next.rawValue
    }

    private func name(_ p: LCDPalette) -> String {
        switch p {
        case .green: return "green"
        case .yellow: return "yellow (mpc1000)"
        case .red: return "red"
        case .blue: return "blue"
        case .white: return "white on black"
        case .arctic: return "black on white"
        case .oled: return "oled (mpc500)"
        }
    }
}

// MARK: - display: DisplayClassic.swift (classic) og LCD.swift (mpc)

enum DisplayStyle: String {
    case classic, mpc, nad, dn
}

// MARK: - bibliotek

struct LibraryPane: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject var browser: Browser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // stien står lysegrå ved album-stregen; mappen vælges i menuen (file › choose music folder … ⌘O)
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                SectionTitle(text: "library")
                    .frame(width: 204, alignment: .leading)
                Text(library.folderDisplay)
                    .font(Theme.font(12))
                    .foregroundColor(Color(hex: 0x9a9c99))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                Text(status)
                    .font(Theme.font(11))
                    .foregroundColor(Theme.secondary)
                    .lineLimit(1)
            }
            .padding(.bottom, 22)

            HStack(spacing: 0) {
                header("artist", .artists).frame(width: 204, alignment: .leading)
                header("album", .albums).frame(width: 176, alignment: .leading)
                header("tracks", .tracks)
                Spacer()
            }
            HLine().padding(.top, 8)

            HStack(alignment: .top, spacing: 0) {
                artistColumn.frame(width: 190)
                VLine().padding(.trailing, 12)
                albumColumn.frame(width: 162)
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
                        Text("choose a music folder · ⌘O").font(Theme.font(12)).foregroundColor(Theme.secondary).padding(.top, 6)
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
        if Skin.isNAD || Skin.isDN {
            // nad: lille firkantet lysdiode
            NADLed(on: on).frame(width: 9, height: 5)
        } else {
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
                            if Skin.isNAD { NADStreamKey(on: on) } else { SquareKey(on: on, size: 22) }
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
            .background(RoundedRectangle(cornerRadius: Skin.isNAD ? 13 : 3).fill(Skin.isNAD ? Color(hex: 0x1c1d1e) : Color(hex: 0xf4f5f3)))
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
