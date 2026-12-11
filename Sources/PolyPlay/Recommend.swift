import SwiftUI
import AVFoundation

// MARK: - anbefaling: en kunstner og et album ud fra ens eget bibliotek
// Kilde: Deezers åbne musikdatabase (ingen konto). Der spørges kun, når vinduet åbnes.

struct Recommendation {
    let artist: String
    let album: String
    let year: String
    let genre: String
    let cover: URL?
    let link: URL?
    let reason: String
    let style: String          // kunstnere i ens bibliotek, forslaget minder om
    let previews: [(title: String, number: Int, url: URL)]
}

private enum Deezer {
    struct List<T: Decodable>: Decodable { let data: [T] }
    struct ArtistHit: Decodable { let id: Int; let name: String; let nb_fan: Int? }
    struct AlbumHit: Decodable { let id: Int; let title: String; let record_type: String?; let fans: Int?; let release_date: String? }
    struct AlbumFull: Decodable {
        let title: String
        let link: String?
        let cover_xl: String?
        let release_date: String?
        let fans: Int?
        let genres: List<Genre>?
        let tracks: List<Track>?
        struct Genre: Decodable { let name: String }
        struct Track: Decodable { let title: String; let preview: String?; let rank: Int? }
    }

    static func get<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async -> T? {
        var c = URLComponents(string: "https://api.deezer.com" + path)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = c.url,
              let (data, res) = try? await URLSession.shared.data(from: url),
              (res as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

@MainActor
final class Recommender: ObservableObject {
    @Published private(set) var current: Recommendation?
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    @Published private(set) var previewIndex = 0
    @Published private(set) var previewTime = 0.0
    @Published private(set) var previewing = false

    weak var player: Player?
    private var shown: Set<String> = []
    private var relatedCache: [String: [Deezer.ArtistHit]] = [:]
    private var task: Task<Void, Never>?
    private var av: AVPlayer?
    private var timer: Timer?
    private var endObserver: NSObjectProtocol?

    private static func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    func next(from library: [Artist]) {
        stopPreview()
        task?.cancel()
        loading = true; failed = false
        task = Task { [weak self] in
            let r = await self?.find(in: library)
            guard let self, !Task.isCancelled else { return }
            self.loading = false
            if let r { self.current = r; self.shown.insert(Self.norm(r.artist)) } else { self.failed = true }
        }
    }

    private func find(in library: [Artist]) async -> Recommendation? {
        let skip: Set<String> = ["unknownartist", "variousartists", "ukendtkunstner", "diversekunstnere", ""]
        let mine = library.filter { !skip.contains(Self.norm($0.name)) }
        guard !mine.isEmpty else { return nil }
        let owned = Set(mine.map { Self.norm($0.name) })
        // frø: tilfældige kunstnere, dem med flest albums oftere
        let weighted = mine.map { ($0, Double($0.albums.count) * .random(in: 0.4...1.6)) }
        let seeds = weighted.sorted { $0.1 > $1.1 }.prefix(6).map(\.0)

        var score: [String: (hit: Deezer.ArtistHit, points: Double, via: [Artist])] = [:]
        for s in seeds {
            if Task.isCancelled { return nil }
            let rel = await related(s.name)
            for (i, a) in rel.enumerated() {
                let k = Self.norm(a.name)
                guard !owned.contains(k), !shown.contains(k) else { continue }
                var e = score[k] ?? (a, 0, [])
                e.points += 1 + Double(rel.count - i) / Double(rel.count * 2)   // højere på listen = tættere på
                e.via.append(s)
                score[k] = e
            }
        }
        let ranked = score.values.sorted { $0.points > $1.points }
        guard !ranked.isEmpty else { return nil }
        for pick in ranked.prefix(4).shuffled() + ranked.dropFirst(4) {
            if Task.isCancelled { return nil }
            if let r = await build(pick.hit, via: pick.via) { return r }
        }
        return nil
    }

    private func related(_ name: String) async -> [Deezer.ArtistHit] {
        let k = Self.norm(name)
        if let c = relatedCache[k] { return c }
        guard let found: Deezer.List<Deezer.ArtistHit> = await Deezer.get("/search/artist", ["q": name, "limit": "3"]),
              let me = found.data.first(where: { Self.norm($0.name) == k }) ?? found.data.first,
              let rel: Deezer.List<Deezer.ArtistHit> = await Deezer.get("/artist/\(me.id)/related", ["limit": "25"])
        else { return [] }
        relatedCache[k] = rel.data
        return rel.data
    }

    private func build(_ a: Deezer.ArtistHit, via: [Artist]) async -> Recommendation? {
        guard let list: Deezer.List<Deezer.AlbumHit> = await Deezer.get("/artist/\(a.id)/albums", ["limit": "100"]) else { return nil }
        let albums = list.data.filter { $0.record_type == "album" }
        // det mest elskede album (flest fans)
        guard let best = (albums.isEmpty ? list.data : albums).max(by: { ($0.fans ?? 0) < ($1.fans ?? 0) }),
              let full: Deezer.AlbumFull = await Deezer.get("/album/\(best.id)") else { return nil }

        let tracks = full.tracks?.data ?? []
        var previews: [(String, Int, URL)] = []
        for (i, t) in tracks.enumerated() {
            if let p = t.preview, !p.isEmpty, let u = URL(string: p) { previews.append((t.title, i + 1, u)) }
        }
        // de mest spillede numre først
        let rank = Dictionary(uniqueKeysWithValues: tracks.enumerated().map { ($0.offset + 1, $0.element.rank ?? 0) })
        previews.sort { (rank[$0.1] ?? 0) > (rank[$1.1] ?? 0) }

        // beskrivelsen: et par linjer om albummet (eller kunstneren) fra Wikipedia,
        // og til sidst kort hvem i ens bibliotek forslaget kommer fra
        var seen = Set<String>(), uniq: [Artist] = []
        for v in via where seen.insert(v.name).inserted { uniq.append(v) }
        let style = uniq.prefix(3).map(\.name).joined(separator: ", ")
        let reason = await Wiki.blurb(artist: a.name, album: full.title, maxChars: 600) ?? ""

        return Recommendation(
            artist: a.name, album: full.title,
            year: String((full.release_date ?? best.release_date ?? "").prefix(4)),
            genre: (full.genres?.data.map(\.name) ?? []).prefix(2).joined(separator: " / "),
            cover: full.cover_xl.flatMap(URL.init(string:)),
            link: full.link.flatMap(URL.init(string:)),
            reason: reason,
            style: style,
            previews: Array(previews.prefix(5)).map { (title: $0.0, number: $0.1, url: $0.2) })
    }

    // MARK: prøvelytning (30 sek. pr. nummer; går selv videre)

    func togglePreview() {
        if previewing { stopPreview() } else { playPreview(previewIndex) }
    }

    func skipPreview() {
        guard let r = current, !r.previews.isEmpty else { return }
        playPreview((previewIndex + 1) % r.previews.count)
    }

    private func playPreview(_ i: Int) {
        guard let r = current, i < r.previews.count else { return }
        stopAV()
        previewIndex = i
        previewTime = 0
        let item = AVPlayerItem(url: r.previews[i].url)
        let p = AVPlayer(playerItem: item)
        av = p
        player?.duck(true)
        p.play()
        previewing = true
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let r = self.current else { return }
                if self.previewIndex + 1 < r.previews.count { self.playPreview(self.previewIndex + 1) } else { self.stopPreview() }
            }
        }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let p = self.av else { return }
                let s = p.currentTime().seconds
                if s.isFinite { self.previewTime = s }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopAV() {
        av?.pause(); av = nil
        timer?.invalidate(); timer = nil
        if let o = endObserver { NotificationCenter.default.removeObserver(o); endObserver = nil }
    }

    func stopPreview() {
        stopAV()
        if previewing { player?.duck(false) }
        previewing = false
        previewTime = 0
    }

    func close() {
        task?.cancel()
        stopPreview()
    }
}

// MARK: - vinduet

struct RecoPanel: View {
    @ObservedObject var reco: Recommender
    var onNext: () -> Void
    var onClose: () -> Void

    static let orange = Color(hex: 0xde7814)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Listen to this").font(Theme.font(15, .semibold)).foregroundColor(Theme.text)
                Spacer()
                Vents(columns: 14, rows: 3)
                    .frame(width: 112, height: 22)
                    .onTapGesture { onClose() }
            }
            HLine().padding(.top, 12)

            Group {
                if let r = reco.current, !reco.loading {
                    content(r)
                } else {
                    Text(reco.failed ? "Couldn't find a suggestion right now." : "Searching your library …")
                        .font(Theme.font(12).italic())
                        .foregroundColor(Theme.secondary)
                        .frame(maxWidth: .infinity, minHeight: 128, alignment: .center)
                }
            }
            .padding(.top, 16)

            HStack(alignment: .top, spacing: 0) {
                KeyBank(items: [ConsoleKeyItem(symbol: reco.previewing ? "pause.fill" : "play.fill", label: "Preview",
                                               glow: reco.previewing ? .green : .off,
                                               disabled: reco.current?.previews.isEmpty ?? true) { reco.togglePreview() }])
                previewInfo
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                KeyBank(items: [
                    ConsoleKeyItem(symbol: "arrow.clockwise", label: "Another") { onNext() },
                    ConsoleKeyItem(symbol: "arrow.up.right", label: "Open", disabled: reco.current?.link == nil) {
                        if let u = reco.current?.link { NSWorkspace.shared.open(u) }
                    }
                ])
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
        .frame(width: 530)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [Color(hex: 0xecedec), Color(hex: 0xdbdcda)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6))
    }

    @State private var coverSide: CGFloat = 168

    private func content(_ r: Recommendation) -> some View {
        HStack(alignment: .center, spacing: 20) {        // teksten står midt for coveret
            Group {
                if let u = r.cover {
                    AsyncImage(url: u) { img in img.resizable().aspectRatio(contentMode: .fill) }
                        placeholder: { StreamGradientView(key: r.artist + "|" + r.album) }
                } else {
                    StreamGradientView(key: r.artist + "|" + r.album)
                }
            }
            .frame(width: coverSide, height: coverSide)     // flugter med beskrivelsens underkant
            .clipShape(RoundedRectangle(cornerRadius: 2))

            VStack(alignment: .leading, spacing: 0) {
                label("ARTIST")
                Text(r.artist).font(Theme.font(17, .semibold)).foregroundColor(Theme.text).lineLimit(1)
                    .padding(.top, 2)
                label("ALBUM").padding(.top, 9)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(r.album).font(Theme.font(16)).foregroundColor(Theme.text).lineLimit(1)
                    if !r.year.isEmpty {
                        label(r.year).fixedSize()
                    }
                }
                .padding(.top, 2)
                if !r.style.isEmpty {
                    label("STYLE").padding(.top, 9)
                    Text(r.style).font(Theme.font(12)).foregroundColor(Theme.text).lineLimit(1)
                        .padding(.top, 2)
                }
                if !r.reason.isEmpty {
                    // fast højde (tre linjer); resten kan rulles med en lille bjælke til højre
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(r.reason)
                            .font(Theme.font(11.5).italic())
                            .foregroundColor(Color(hex: 0x8a8c89))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.trailing, 10)
                    }
                    .frame(height: 3 * 15.5)
                    .padding(.top, 16)
                }
            }
            .background(GeometryReader { g in
                Color.clear.preference(key: InfoHeightKey.self, value: g.size.height)
            })
        }
        .onPreferenceChange(InfoHeightKey.self) { h in if h > 40 { coverSide = max(168, h) } }
    }


    private struct InfoHeightKey: PreferenceKey {
        static var defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    private func label(_ s: String) -> some View {
        Text(s).font(Theme.font(8.5, .semibold)).foregroundColor(Self.orange).tracking(0.3)
    }

    private var previewInfo: some View {
        let r = reco.current
        let p = (r?.previews.isEmpty ?? true) ? nil : r!.previews[min(reco.previewIndex, r!.previews.count - 1)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(p.map { String(format: "%02d  ", $0.number) + $0.title } ?? "No preview")
                    .font(Theme.font(11)).foregroundColor(Theme.text).lineLimit(1)
                    .contentShape(Rectangle())
                    .onTapGesture { reco.skipPreview() }       // klik på navnet: næste prøve
                Spacer(minLength: 8)
                Text(String(format: "0:%02d / 0:30", Int(min(30, reco.previewTime))))
                    .font(.system(size: 10).monospacedDigit()).foregroundColor(Theme.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: 0x3b3d3c))
                    Capsule().fill(Color(hex: 0x84a072)).frame(width: g.size.width * CGFloat(min(1, reco.previewTime / 30)))
                }
            }
            .frame(height: 2)
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: - Wikipedia: kort tekst om albummet eller kunstneren (ingen konto)

enum Wiki {
    private struct Search: Decodable {
        let query: Q
        struct Q: Decodable { let search: [Hit] }
        struct Hit: Decodable { let title: String }
    }
    private struct Summary: Decodable { let extract: String?; let type: String? }

    private static func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    static func blurb(artist: String, album: String, maxChars: Int) async -> String? {
        // først albummet, så kunstneren
        if let t = await page(query: "\(album) \(artist) album", mustContain: album),
           let x = await extract(t) { return trim(x, maxChars) }
        if let t = await page(query: "\(artist) musician band", mustContain: artist),
           let x = await extract(t) { return trim(x, maxChars) }
        return nil
    }

    private static func page(query: String, mustContain: String) async -> String? {
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [.init(name: "action", value: "query"), .init(name: "list", value: "search"),
                        .init(name: "srsearch", value: query), .init(name: "srlimit", value: "3"),
                        .init(name: "format", value: "json")]
        guard let u = c.url, let (d, _) = try? await URLSession.shared.data(from: u),
              let r = try? JSONDecoder().decode(Search.self, from: d) else { return nil }
        let want = norm(mustContain)
        return r.query.search.first { norm($0.title).contains(want) }?.title
    }

    private static func extract(_ title: String) async -> String? {
        let path = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""
        guard let u = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/" + path),
              let (d, _) = try? await URLSession.shared.data(from: u),
              let s = try? JSONDecoder().decode(Summary.self, from: d),
              s.type != "disambiguation", let x = s.extract, x.count > 40 else { return nil }
        return x
    }

    /// hele sætninger så vidt muligt, ellers klippet ved et ord med …
    private static func trim(_ text: String, _ max: Int) -> String {
        let t = text.replacingOccurrences(of: "\n", with: " ")
        guard t.count > max else { return t }
        var out = ""
        t.enumerateSubstrings(in: t.startIndex..., options: .bySentences) { sub, _, _, stop in
            guard let sub else { return }
            let next = out + sub
            if next.count > max { stop = true } else { out = next }
        }
        out = out.trimmingCharacters(in: .whitespaces)
        if out.isEmpty {
            let cut = t.prefix(max)
            out = (cut.range(of: " ", options: .backwards).map { String(cut[..<$0.lowerBound]) } ?? String(cut)) + " …"
        }
        return out
    }
}
