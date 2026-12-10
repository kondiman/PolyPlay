import SwiftUI
import AppKit

/// Holder styr på valgt kunstner/album/nummer, hvilken kolonne der er aktiv,
/// og "hop" via tastaturet (skriv de første bogstaver).
@MainActor
final class Browser: ObservableObject {
    enum Column: Int { case artists, albums, tracks }

    @Published var artistID: String?
    @Published var albumID: String?
    @Published var trackID: URL?
    /// at klikke/bruge listerne tager fokus væk fra streamlink-feltet
    @Published var column: Column = .artists { didSet { Browser.releaseTextFocus() } }

    /// sættes når tastaturet flytter markeringen, så kolonnen scroller med
    @Published var scrollArtist: String?
    @Published var scrollAlbum: String?
    @Published var scrollTrack: URL?

    weak var library: Library?
    weak var player: Player?
    weak var video: VideoController?

    private var typed = ""
    private var lastKey = Date.distantPast
    private var monitor: Any?
    private var windowObserver: NSObjectProtocol?

    var artists: [Artist] { library?.artists ?? [] }
    var artist: Artist? { artists.first { $0.id == artistID } }
    var albums: [Album] { artist?.albums ?? [] }
    var album: Album? { albums.first { $0.id == albumID } }
    var tracks: [Track] { album?.tracks ?? [] }

    func ensureSelection() {
        if artist == nil { selectArtist(artists.first?.id) }
        if album == nil { selectAlbum(albums.first?.id) }
    }

    func selectArtist(_ id: String?) {
        guard artistID != id || album == nil else { return }
        artistID = id
        albumID = albums.first?.id
        trackID = nil
    }

    func selectAlbum(_ id: String?) {
        guard albumID != id else { return }
        albumID = id
        trackID = nil
    }

    /// vis det der spiller (bruges når et nummer starter)
    func reveal(_ t: Track) {
        guard let lib = library else { return }
        for a in lib.artists {
            if let al = a.albums.first(where: { $0.tracks.contains(t) }) {
                artistID = a.id; albumID = al.id; trackID = t.id
                scrollArtist = a.id; scrollAlbum = al.id; scrollTrack = t.id
                return
            }
        }
    }

    // MARK: tastatur

    /// Tag fokus fra et tekstfelt (macOS giver automatisk det første tekstfelt fokus,
    /// og så ville alle taster ende dér i stedet for i listerne).
    static func releaseTextFocus() {
        for w in NSApp.windows where w.firstResponder is NSText {
            w.makeFirstResponder(nil)
        }
    }

    func installKeyMonitor() {
        // når vinduet åbner / kommer frem igen: fokus på listerne, ikke på feltet
        Browser.releaseTextFocus()
        for delay in [0.1, 0.4, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { Browser.releaseTextFocus() }
        }
        if windowObserver == nil {
            windowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                                    object: nil, queue: .main) { _ in
                DispatchQueue.main.async { Browser.releaseTextFocus() }
            }
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let consumed = MainActor.assumeIsolated { self.handle(event) }
            return consumed ? nil : event
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        // ⌘F uden film: visuals i fuld skærm med det samme (også hvis de kører i vinduet)
        let isCmdF = e.modifierFlags.intersection([.command, .control, .option, .shift]) == [.command]
            && e.charactersIgnoringModifiers?.lowercased() == "f"
        if isCmdF, !(video?.isActive ?? false) {
            VisualsController.shared.fullscreenNow()
            return true
        }
        // visuals kører: første tast lukker dem bare (og gør ikke andet)
        if VisualsController.shared.mode != .off {
            VisualsController.shared.stop()
            return true
        }
        // skriver man i et tekstfelt (fx streamlink), skal tasterne derhen
        if let w = NSApp.keyWindow, w.firstResponder is NSText {
            // esc i feltet: tilbage til listerne
            if e.keyCode == 53 { w.makeFirstResponder(nil); return true }
            return false
        }
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let cmdOnly = mods == [.command]

        // ⌘ + piletaster: bevæg dig i albumkataloget (musik)
        if cmdOnly, !(video?.isActive ?? false) {
            switch e.keyCode {
            case 125: move(1); return true                                                          // ⌘↓
            case 126: move(-1); return true                                                         // ⌘↑
            case 123: goTo(Column(rawValue: max(0, column.rawValue - 1)) ?? .artists); return true   // ⌘←
            case 124: goTo(Column(rawValue: min(2, column.rawValue + 1)) ?? .tracks); return true    // ⌘→
            default: break
            }
        }

        // ⌘F: fuld skærm (film)
        if cmdOnly, e.charactersIgnoringModifiers?.lowercased() == "f", let v = video, v.isActive {
            v.toggleFullscreen()
            return true
        }

        // øvrige ⌘/ctrl/alt-genveje tilhører menuerne (⌘W, ⌘Q …)
        if !mods.subtracting(.shift).isEmpty { return false }

        // filmtilstand: mellemrum = pause, ← → spol, esc = ud af fuld skærm, return = fuld skærm
        if let v = video, v.isActive {
            switch e.keyCode {
            case 49: v.togglePause(); return true
            case 123: seekKey(e, -1) { v.skip($0) }; return true
            case 124: seekKey(e, 1) { v.skip($0) }; return true
            case 53: v.exitFullscreen(); return true
            case 36, 76: v.toggleFullscreen(); return true
            default: return false
            }
        }

        // musik: ← → spoler i nummeret (5 s, hold nede: 10 s ad gangen)
        if e.keyCode == 123 || e.keyCode == 124 {
            if let p = player { seekKey(e, e.keyCode == 123 ? -1 : 1) { p.skip($0) } }
            return true
        }

        switch e.keyCode {
        case 125: move(1); return true            // ↓ (også uden ⌘ – ingen konflikt)
        case 126: move(-1); return true           // ↑
        case 36, 76: activate(); return true      // return / enter
        case 49: player?.togglePlayPause(); return true   // mellemrum
        default: break
        }

        guard let chars = e.charactersIgnoringModifiers?.lowercased(), !chars.isEmpty,
              chars.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || $0 == " " })
        else { return false }

        let now = Date()
        if now.timeIntervalSince(lastKey) > 1.0 { typed = "" }
        lastKey = now
        typed += chars
        jump(typed)
        return true
    }

    private func names(_ c: Column) -> [(String, AnyHashable)] {
        switch c {
        case .artists: return artists.map { ($0.name.lowercased(), AnyHashable($0.id)) }
        case .albums: return albums.map { ($0.name.lowercased(), AnyHashable($0.id)) }
        case .tracks: return tracks.map { ($0.title.lowercased(), AnyHashable($0.id)) }
        }
    }

    /// Et tryk: 5 sek. Holdes tasten nede: 10 sek ad gangen, ca. 6 gange i sekundet.
    private var lastSeekRepeat = Date.distantPast
    private var seekHeldSince = Date()
    private func seekKey(_ e: NSEvent, _ dir: Double, _ apply: (Double) -> Void) {
        let now = Date()
        if e.isARepeat {
            // holdt nede: hurtigere og hurtigere, som ◀◀/▶▶ på afspilleren
            guard now.timeIntervalSince(lastSeekRepeat) >= 0.1 else { return }
            lastSeekRepeat = now
            let held = now.timeIntervalSince(seekHeldSince)
            apply(dir * (held < 1.2 ? 1 : held < 3 ? 3 : 8))
        } else {
            lastSeekRepeat = now
            seekHeldSince = now
            apply(dir * 5)
        }
    }

    private func strip(_ s: String) -> String {
        s.hasPrefix("the ") ? String(s.dropFirst(4)) : s
    }

    private func jump(_ prefix: String) {
        let list = names(column)
        let hit = list.first { $0.0.hasPrefix(prefix) } ?? list.first { strip($0.0).hasPrefix(prefix) }
        guard let id = hit?.1 else { return }
        setSelection(id)
    }

    private func move(_ d: Int) {
        let list = names(column)
        guard !list.isEmpty else { return }
        let cur: AnyHashable? = {
            switch column {
            case .artists: return artistID.map(AnyHashable.init)
            case .albums: return albumID.map(AnyHashable.init)
            case .tracks: return trackID.map(AnyHashable.init)
            }
        }()
        let i = list.firstIndex { $0.1 == cur } ?? (d > 0 ? -1 : list.count)
        let j = max(0, min(list.count - 1, i + d))
        setSelection(list[j].1)
    }

    private func setSelection(_ id: AnyHashable) {
        switch column {
        case .artists:
            if let s = id.base as? String { selectArtist(s); scrollArtist = s; scrollAlbum = albumID }
        case .albums:
            if let s = id.base as? String { selectAlbum(s); scrollAlbum = s }
        case .tracks:
            if let u = id.base as? URL { trackID = u; scrollTrack = u }
        }
    }

    /// skift kolonne og sørg for at der er noget markeret i den
    func goTo(_ c: Column) {
        column = c
        switch c {
        case .artists:
            if artistID == nil, let a = artists.first { selectArtist(a.id) }
            scrollArtist = artistID
        case .albums:
            if album == nil, let a = albums.first { selectAlbum(a.id) }
            scrollAlbum = albumID
        case .tracks:
            if trackID == nil || !tracks.contains(where: { $0.id == trackID }) {
                trackID = tracks.first?.id
            }
            scrollTrack = trackID
        }
    }

    private func activate() {
        switch column {
        case .artists: goTo(.albums)
        case .albums: if let a = album { player?.playAlbum(a) }
        case .tracks:
            if let t = tracks.first(where: { $0.id == trackID }) ?? tracks.first {
                player?.play(t, queue: tracks)
            }
        }
    }
}
