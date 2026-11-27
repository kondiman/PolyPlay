import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @EnvironmentObject var streams: StreamStore
    @StateObject private var browser = Browser()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.top, 34)
            HLine().padding(.top, 18)
            playerSection
                .padding(.top, 22)
            HLine().padding(.top, 18)
            HStack(alignment: .top, spacing: 0) {
                LibraryPane(browser: browser)
                    .frame(width: 624)
                VLine().padding(.leading, 24).padding(.trailing, 24)
                StreamsPane()
            }
            .padding(.top, 20)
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
            browser.ensureSelection()
            browser.installKeyMonitor()
            DispatchQueue.main.async { AppDelegate.lockWindows() }
        }
        .onChange(of: library.isScanning) { scanning in
            if !scanning { browser.ensureSelection() }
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
                Text("poly play").font(Theme.font(28, .medium))
                Text("music player").font(Theme.font(12)).foregroundColor(Theme.secondary)
            }
            .frame(width: 274, alignment: .leading)
            Vents()
            Spacer()
            Lamp(on: player.state == .playing)
            Text("on").font(Theme.font(11, .medium)).padding(.leading, 10)
        }
    }

    // MARK: afspiller

    private var playerSection: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "afspiller")
                DisplayView(meter: player.meter)
                transport.padding(.top, 6)
            }
            .frame(width: 600, alignment: .leading)

            Spacer(minLength: 0)

            HStack(alignment: .top, spacing: 8) {
                Knob(value: $player.volume, radius: 36, label: "volume", bigScale: true)
                Knob(value: $player.balance, radius: 18, label: "balance", bigScale: false, detent: 0.5)
                    .padding(.top, 14)
            }
            .padding(.top, 28)

            Spacer(minLength: 24)

            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "kilde")
                PushButton(label: "bibliotek", on: player.source == .library && player.hasSomething) {
                    player.switchToLibrary()
                }
                .padding(.top, 8)
                PushButton(label: "streams", on: player.source == .stream) {
                    if player.source != .stream, let s = player.lastStream ?? streams.items.first {
                        player.playStream(s)
                    }
                }
            }
            .frame(width: 100, alignment: .leading)
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            PushButton(label: "forrige") { player.previous() }
                .frame(width: 92, alignment: .leading)
            PushButton(label: "afspil", on: player.state == .playing) { playOrStart() }
                .frame(width: 92, alignment: .leading)
            PushButton(label: "pause", on: player.state == .paused) {
                player.state == .paused ? player.resume() : player.pause()
            }
            .frame(width: 92, alignment: .leading)
            PushButton(label: "stop") { player.stop() }
                .frame(width: 92, alignment: .leading)
            PushButton(label: "næste") { player.next() }
                .frame(width: 84, alignment: .leading)
            VLine().frame(height: 28).padding(.trailing, 26)
            PushButton(label: "bland", on: player.shuffle) { player.shuffle.toggle() }
                .frame(width: 80, alignment: .leading)
            PushButton(label: "gentag", on: player.repeatAll) { player.repeatAll.toggle() }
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
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(formatTime(meter.position))
                            .font(.system(size: 32, weight: .light).monospacedDigit())
                            .foregroundColor(Theme.lcd)
                        Text(durationText)
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundColor(Theme.lcdDim)
                    }
                    Text(player.errorText ?? player.formatInfo)
                        .font(Theme.font(10))
                        .foregroundColor(Theme.lcdDim)
                        .lineLimit(1)
                }
                .frame(width: 176, alignment: .leading)

                VStack(alignment: .leading, spacing: 2) {
                    Text(line1).font(Theme.font(11)).foregroundColor(Theme.lcdDim)
                    Text(line2).font(Theme.font(17, .medium)).foregroundColor(Theme.lcd)
                    Text(line3).font(Theme.font(11)).foregroundColor(Theme.lcdDim)
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

                cover

                SpectrumView(values: meter.spectrum)
                    .frame(width: 122, height: 54)
                    .padding(.top, 6)
            }
            ProgressBar(meter: meter)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .frame(width: 560, height: 98)
        .background(
            RoundedRectangle(cornerRadius: 4).fill(Theme.displayBG)
        )
        .background(
            RoundedRectangle(cornerRadius: 5).fill(Color.white).offset(y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4).stroke(Color(hex: 0x9a9c99), lineWidth: 1)
        )
    }

    private var durationText: String {
        if player.isLive { return "live" }
        let d: String = player.duration > 0 ? formatTime(player.duration) : "--:--"
        return "/ " + d
    }

    private var line1: String {
        if let t = player.current { return t.artist.lowercased() }
        if let s = player.currentStream { return s.name.lowercased() }
        return "poly play"
    }
    private var line2: String {
        if let t = player.current { return t.title.lowercased() }
        if let s = player.currentStream { return player.streamTitle.isEmpty ? s.name.lowercased() : player.streamTitle }
        return "klar"
    }
    private var line3: String {
        if let t = player.current {
            return t.number > 0 ? "\(t.album.lowercased()) · \(String(format: "%02d", t.number))" : t.album.lowercased()
        }
        if let s = player.currentStream { return URL(string: s.url)?.host ?? "" }
        return "vælg et nummer"
    }

    private var cover: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x1a1b1a))
            if let img = player.artwork {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 58, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 2))
            } else {
                // tomt cover i samme stil som displayet
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(hex: 0x5d6f55), Color(hex: 0x1e241c)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 58, height: 58)
                Circle().fill(Theme.lcd.opacity(0.55)).frame(width: 25, height: 25).offset(x: 7, y: -5)
            }
        }
        .frame(width: 60, height: 60)
        .accessibilityLabel("cover")
    }
}

struct SpectrumView: View {
    var values: [Float]
    var body: some View {
        Canvas { ctx, size in
            let n = values.count
            guard n > 0 else { return }
            let step = size.width / CGFloat(n)
            let w = step * 0.64
            for (i, v) in values.enumerated() {
                let h = max(2, CGFloat(v) * size.height)
                let r = CGRect(x: CGFloat(i) * step, y: size.height - h, width: w, height: h)
                ctx.fill(Path(r), with: .color(Theme.lcd.opacity(0.85)))
            }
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
                SectionTitle(text: "bibliotek")
                Text(library.folderDisplay)
                    .font(Theme.font(12, .semibold))
                    .foregroundColor(Theme.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Text(status)
                    .font(Theme.font(11))
                    .foregroundColor(Theme.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                PushButton(label: "vælg mappe") { library.chooseFolder() }
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 4 }
            }
            .padding(.bottom, 16)

            HStack(spacing: 0) {
                header("kunstner", .artists).frame(width: 190, alignment: .leading)
                header("album", .albums).frame(width: 190, alignment: .leading)
                header("numre", .tracks)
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
        if library.isScanning { return "indlæser … \(library.scanned) numre" }
        if library.folder == nil { return "" }
        return "dobbeltklik for at spille · skriv for at hoppe"
    }

    private func header(_ s: String, _ c: Browser.Column) -> some View {
        Text(s)
            .font(Theme.font(11, .semibold))
            .foregroundColor(browser.column == c ? Theme.text : Theme.secondary)
            .onTapGesture { browser.column = c }
    }

    // kunstnere
    private var artistColumn: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if library.folder == nil {
                        Text("vælg en musikmappe").font(Theme.font(12)).foregroundColor(Theme.secondary).padding(.top, 6)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionTitle(text: "favoritstreams").padding(.bottom, 16)
            Text("station").font(Theme.font(11, .semibold)).foregroundColor(Theme.secondary)
            HLine().padding(.top, 8)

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
                        }
                        .frame(height: 40)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if on { player.stop() } else { player.playStream(s) }
                        }
                        .contextMenu {
                            Button("omdøb") { rename(s) }
                            Button("kopiér link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(s.url, forType: .string)
                            }
                            Divider()
                            Button("slet") { streams.remove(s) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            HStack(spacing: 8) {
                TextField(invalid ? "ugyldigt link – prøv igen" : "indsæt streamlink …", text: $newLink)
                    .textFieldStyle(.plain)
                    .font(Theme.font(11))
                    .onSubmit(add)
                Button(action: add) {
                    Text("+ tilføj").font(Theme.font(11, .semibold)).foregroundColor(Theme.text)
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
        alert.messageText = "omdøb stream"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = item.name
        alert.accessoryView = field
        alert.addButton(withTitle: "gem")
        alert.addButton(withTitle: "annullér")
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn {
            streams.rename(item, to: field.stringValue)
        }
    }

    private func add() {
        if streams.add(newLink) {
            newLink = ""
            invalid = false
        } else {
            newLink = ""
            invalid = true
        }
    }

    private func shortURL(_ s: String) -> String {
        s.replacingOccurrences(of: #"^[a-z]+://"#, with: "", options: .regularExpression)
    }
}
