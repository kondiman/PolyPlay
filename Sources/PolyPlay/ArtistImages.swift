import Foundation
import AppKit
import AVFoundation

/// Billeder omkring det album og nummer der spiller, til visuals:
/// - koncertfotos fra albummets tid (turnéen), fra Wikimedia Commons (frie billeder, ingen konto)
/// - singler og udgivelser fra samme periode (Apples musikdatabase)
/// Hentes kun når visuals kører, og huskes mens appen er åben.
struct ArtistImage {
    var image: NSImage
    var year: Int
    var label: String          // fx "live · 2003" eller "mezzanine · 1998"
    var isLive: Bool
}

/// en kort stump bevægelse fra den officielle video (en række billeder i rækkefølge)
struct MotionLoop {
    var frames: [NSImage]      // ~1,5 s af videoen, så man ser bevægelsen
    var fps: Double
}

/// alt visuals får om nummeret: billeder + et par linjer af historien bag nummeret
struct TrackWorld {
    var images: [ArtistImage] = []
    var story: [String] = []
    var motion: [MotionLoop] = []     // korte levende stumper fra den officielle video
}

/// ingen politiske billeder: titel/beskrivelse med disse ord springes over
enum ImageFilter {
    static let blocked = [
        "protest", "politic", "election", "campaign", "rally", "parliament", "president", "minister",
        "government", "senate", "congress", "party conference", "demonstration", "demonstrator", "march for",
        "referendum", "vote", "voting", "activist", "activism", "petition", "strike", "riot", "police",
        "military", "army", "soldier", "war ", "anti-war", "weapon", "flag", "banner", "brexit", "trump",
        "biden", "palestin", "gaza", "israel", "ukrain", "russia", "putin", "refugee", "summit", "un general",
        "labour party", "conservative party", "democrat", "republican", "climate march", "extinction rebellion"]

    static func isOK(_ text: String) -> Bool {
        let t = text.lowercased()
        return !blocked.contains { t.contains($0) }
    }
}

actor ArtistImages {
    static let shared = ArtistImages()
    private var worlds: [String: TrackWorld] = [:]

    /// KUN billeder der er specifikke for netop dette nummer og album:
    /// nummerets egen Wikipedia-side + albummets egen Wikipedia-side. Intet fra kunstneren bredt.
    /// (Coveret bruges altid – det fletter motoren selv ind mellem disse.)
    func world(artist: String, title: String, album: String, year: Int) async -> TrackWorld {
        let key = [artist, title, album].map(CoverFetcher.normalize).joined(separator: "|")
        if let w = worlds[key] { return w }

        // nummerets OFFICIELLE musikvideo (Apples klip): stills + korte levende stumper
        async let trackPage = Self.findPage(name: title, artist: artist, kind: "song")
        async let albumPage = Self.findPage(name: album, artist: artist, kind: "album")
        let (tp, ap) = await (trackPage, albumPage)

        var story: [String] = []
        var trackImgs: [ArtistImage] = []
        var albumImgs: [ArtistImage] = []
        if let tp {
            story = await Self.intro(page: tp)
            trackImgs = await Self.pageImages(page: tp, label: "track")
        }
        if let ap {
            if story.isEmpty { story = await Self.intro(page: ap) }
            albumImgs = await Self.pageImages(page: ap, label: "album")
        }
        // billeder fra den officielle video FØRST (nummerets eget billedsprog),
        // derefter nummerets og albummets sider, og til sidst kunstnerens univers
        var imgs: [ArtistImage] = []
        for i in 0..<max(trackImgs.count, albumImgs.count) {
            if i < trackImgs.count { imgs.append(trackImgs[i]) }
            if i < albumImgs.count { imgs.append(albumImgs[i]) }
        }
        // kunstnerens bredere univers (koncertfotos, kunstnerside, pressefoto) – hentes kun her, på klik
        let w = TrackWorld(images: imgs, story: story, motion: [])
        if !Task.isCancelled { worlds[key] = w }     // gem ikke et halvt hentet resultat
        return w
    }

    // MARK: historien bag nummeret (Wikipedia)

    private struct WikiSearch: Decodable {
        struct Q: Decodable { let search: [Hit]? }
        struct Hit: Decodable { let title: String }
        let query: Q?
    }
    private struct WikiPages: Decodable {
        struct Q: Decodable { let pages: [String: Page]? }
        struct Page: Decodable {
            let title: String?
            let extract: String?
            let imageinfo: [Info]?
        }
        struct Info: Decodable {
            let thumburl: String?; let width: Int?; let height: Int?; let mime: String?
            let extmetadata: [String: CommonsResponse.Meta]?
        }
        let query: Q?
    }

    private static func wiki(_ items: [URLQueryItem]) async -> Data? {
        var c = URLComponents(string: "https://en.wikipedia.org/w/api.php")!
        c.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "action", value: "query")] + items
        guard let u = c.url else { return nil }
        var r = URLRequest(url: u)
        r.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    // MARK: nummerets officielle musikvideo (Apples klip)

    private var videos: [String: (stills: [ArtistImage], motion: [MotionLoop])] = [:]

    /// hentes separat, så resten af billederne ikke venter på videoen
    func video(artist: String, title: String) async -> (stills: [ArtistImage], motion: [MotionLoop]) {
        let key = CoverFetcher.normalize(artist) + "|" + CoverFetcher.normalize(title)
        if let v = videos[key] { return v }
        let v = await Self.officialVideo(artist: artist, title: title)
        if videos.count >= 2 { videos.removeAll() }      // hold hukommelsen nede
        if !Task.isCancelled { videos[key] = v }
        return v
    }

    /// "Time (2011 Remaster)" -> "time"
    private static func cleanTitle(_ t: String) -> String {
        var s = t
        for open in ["(", "[", " - "] {
            if let r = s.range(of: open) { s = String(s[..<r.lowerBound]) }
        }
        return CoverFetcher.normalize(s.trimmingCharacters(in: .whitespaces))
    }

    private struct MVResult: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let artistName: String?
            let trackName: String?
            let previewUrl: String?
            let kind: String?
        }
    }

    /// Finder nummerets officielle musikvideo i Apples database og trækker ud af
    /// forhåndsvisningsklippet (~30 s): både enkeltbilleder OG korte levende stumper,
    /// så man ser en snert af bevægelsen (urene der tikker, robotterne på trappen, Beasties der løber).
    private static func officialVideo(artist: String, title: String) async -> (stills: [ArtistImage], motion: [MotionLoop]) {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [URLQueryItem(name: "term", value: "\(artist) \(cleanTitle(title))"),
                        URLQueryItem(name: "entity", value: "musicVideo"),
                        URLQueryItem(name: "limit", value: "12")]
        guard let u = c.url,
              let (d, _) = try? await URLSession.shared.data(from: u),
              let res = try? JSONDecoder().decode(MVResult.self, from: d) else { return ([], []) }
        let wantA = CoverFetcher.normalize(artist), wantT = cleanTitle(title)
        guard !wantT.isEmpty, let hit = res.results.first(where: {
            let a = CoverFetcher.normalize($0.artistName ?? ""), t = cleanTitle($0.trackName ?? "")
            let aOK = a == wantA || (!a.isEmpty && (a.contains(wantA) || wantA.contains(a)))
            let tOK = t == wantT || (!t.isEmpty && (t.contains(wantT) || wantT.contains(t)))
            return aOK && tOK
        }), let p = hit.previewUrl, let vu = URL(string: p) else { return ([], []) }

        // hent klippet (~30 s, få MB) til en lokal fil først – at søge i en fjern fil
        // billede for billede er meget langsomt og giver ofte ingen frames
        guard let (tmp, resp) = try? await URLSession.shared.download(from: vu),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return ([], []) }
        let local = FileManager.default.temporaryDirectory
            .appendingPathComponent("polyplay-mv-\(UUID().uuidString).m4v")
        try? FileManager.default.moveItem(at: tmp, to: local)
        defer { try? FileManager.default.removeItem(at: local) }

        // ÉN gennemlæsning af klippet på en egen tråd (ikke tusind søgninger), i lille opløsning,
        // så hverken netværk, CPU eller hukommelse bliver blokeret for resten af appen
        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .utility).async {
                cont.resume(returning: Self.decode(url: local))
            }
        }
    }

    private static let decodeCtx = CIContext(options: [.cacheIntermediates: false])

    private static func decode(url: URL) -> (stills: [ArtistImage], motion: [MotionLoop]) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return ([], []) }
        let nat = track.naturalSize.applying(track.preferredTransform)
        let w = abs(nat.width), h = abs(nat.height)
        let sc = min(1, 640 / max(1, max(w, h)))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(w * sc), kCVPixelBufferHeightKey as String: Int(h * sc)])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return ([], []) }
        reader.add(out)
        guard reader.startReading() else { return ([], []) }
        let dur = max(2, asset.duration.seconds.isFinite ? asset.duration.seconds : 28)

        // 14 stills spredt over klippet + 6 klip á 2,4 s ved 10 billeder/s
        let stillTimes = (0..<14).map { dur * (Double($0) + 0.5) / 14 }
        let loopFPS = 10.0, loopLen = 2.4
        let starts = stride(from: dur * 0.04, to: dur - loopLen, by: (dur - loopLen) / 6).prefix(6).map { $0 }
        var stills: [ArtistImage] = []
        var loops: [[NSImage]] = Array(repeating: [], count: starts.count)
        var nextStill = 0
        var nextLoopT = starts.map { $0 }

        func image(_ sb: CMSampleBuffer) -> NSImage? {
            guard let pb = CMSampleBufferGetImageBuffer(sb),
                  let cg = decodeCtx.createCGImage(CIImage(cvPixelBuffer: pb),
                                                   from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb)))
            else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }

        while let sb = out.copyNextSampleBuffer() {
            let ts = CMSampleBufferGetPresentationTimeStamp(sb).seconds
            var img: NSImage? = nil
            if nextStill < stillTimes.count, ts >= stillTimes[nextStill] {
                img = image(sb)
                if let img { stills.append(ArtistImage(image: img, year: 0, label: "video", isLive: true)) }
                nextStill += 1
            }
            for k in 0..<starts.count where ts >= nextLoopT[k] && ts < starts[k] + loopLen {
                if img == nil { img = image(sb) }
                if let img { loops[k].append(img) }
                nextLoopT[k] += 1 / loopFPS
            }
        }
        reader.cancelReading()
        let motion = loops.filter { $0.count >= 8 }.map { MotionLoop(frames: $0, fps: loopFPS) }.shuffled()
        return (stills, motion)
    }

    /// find den specifikke Wikipedia-side for nummeret eller albummet (fx "Time (Pink Floyd song)").
    /// Returnerer kun en side, hvis titlen passer præcist – ellers intet (så bruges kun coveret).
    private static func findPage(name: String, artist: String, kind: String) async -> String? {
        let a = CoverFetcher.normalize(artist)
        let w = CoverFetcher.normalize(name)
        guard !w.isEmpty, !["loose tracks", "unknown album", "unknown artist"].contains(w) else { return nil }
        guard let d = await wiki([URLQueryItem(name: "list", value: "search"),
                                  URLQueryItem(name: "srsearch", value: "\(name) \(artist) \(kind)"),
                                  URLQueryItem(name: "srlimit", value: "6")]),
              let hits = try? JSONDecoder().decode(WikiSearch.self, from: d).query?.search else { return nil }
        // siden skal hedde præcis nummeret/albummet (evt. med "(... song/album)")
        return hits.first(where: {
            let t = CoverFetcher.normalize($0.title)
            let exact = t == w || t.hasPrefix(w + " ")
            return exact && (t.contains(a) || t.contains(kind))
        })?.title
    }

    /// de første par sætninger af en side – kun til at vælge billeder, vises ikke
    private static func intro(page: String) async -> [String] {
        guard let d = await wiki([URLQueryItem(name: "titles", value: page), URLQueryItem(name: "prop", value: "extracts"),
                                  URLQueryItem(name: "exintro", value: "1"), URLQueryItem(name: "explaintext", value: "1")]),
              let text = try? JSONDecoder().decode(WikiPages.self, from: d).query?.pages?.values.first?.extract
        else { return [] }
        return text.replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: ". ")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.count > 30 && $0.count < 170 }
            .prefix(4).map { ($0.hasSuffix(".") ? $0 : $0 + ".").lowercased() }
    }

    /// fotos fra én bestemt side (ikke ikoner, logoer eller politisk indhold)
    private static func pageImages(page: String, label: String, limit: Int = 8) async -> [ArtistImage] {
        guard let d = await wiki([URLQueryItem(name: "titles", value: page), URLQueryItem(name: "generator", value: "images"),
                                  URLQueryItem(name: "gimlimit", value: "40"), URLQueryItem(name: "prop", value: "imageinfo"),
                                  URLQueryItem(name: "iiprop", value: "url|size|mime|extmetadata"), URLQueryItem(name: "iiurlwidth", value: "960")]),
              let pages = try? JSONDecoder().decode(WikiPages.self, from: d).query?.pages?.values
        else { return [] }
        var out: [ArtistImage] = []
        for p in pages {
            guard let i = p.imageinfo?.first, let t = i.thumburl, let u = URL(string: t),
                  ["image/jpeg", "image/png"].contains(i.mime ?? ""),
                  (i.width ?? 0) >= 500, (i.height ?? 0) >= 300,
                  ImageFilter.isOK((p.title ?? "") + " " + (i.extmetadata?["ImageDescription"]?.value ?? ""))
            else { continue }
            var r = URLRequest(url: u)
            r.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: r),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: data) else { continue }
            out.append(ArtistImage(image: img, year: 0, label: label, isLive: false))
            if out.count >= limit { break }
        }
        return out
    }

    /// kunstnerens univers, leveret kilde for kilde så snart hver er hentet
    /// (så visuals ikke står og venter på den langsomste kilde)
    nonisolated func universe(artist: String, year: Int) -> AsyncStream<[ArtistImage]> {
        AsyncStream { cont in
            let a = CoverFetcher.normalize(artist)
            guard !a.isEmpty, !["unknown artist", "various artists"].contains(a) else { cont.finish(); return }
            let task = Task {
                // samme kunstner igen (næste nummer): brug det der allerede er hentet –
                // ellers bliver Wikimedia træt af os og svarer ikke
                if let hit = await self.cachedUniverse(a) {
                    cont.yield(hit); cont.finish(); return
                }
                var all: [ArtistImage] = []
                await withTaskGroup(of: [ArtistImage].self) { g in
                    g.addTask { await Self.liveImages(artist: artist, near: year) }
                    g.addTask { await Self.artistPageImages(artist: artist) }
                    g.addTask { await Self.anyArtistImages(artist: artist) }
                    g.addTask { await Self.deezerPicture(artist: artist) }
                    // ingen andre albumcovers – kun det aktuelle cover (som motoren selv bruger)
                    for await batch in g where !batch.isEmpty { all += batch; cont.yield(batch) }
                }
                if !Task.isCancelled, !all.isEmpty { await self.storeUniverse(a, all) }
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    private var universeCache: [String: [ArtistImage]] = [:]
    private func cachedUniverse(_ a: String) -> [ArtistImage]? { universeCache[a] }
    private func storeUniverse(_ a: String, _ imgs: [ArtistImage]) {
        if universeCache.count >= 3 { universeCache.removeAll() }    // hold hukommelsen nede
        universeCache[a] = imgs
    }

    private var cache: [String: [ArtistImage]] = [:]
    private var inFlight: [String: Task<[ArtistImage], Never>] = [:]

    /// year: albummets år (0 = ukendt -> alt fra kunstneren)
    func images(for artist: String, title: String, year: Int) async -> [ArtistImage] {
        let key = CoverFetcher.normalize(artist) + "|\(year)|" + CoverFetcher.normalize(title)
        let a = CoverFetcher.normalize(artist)
        guard !a.isEmpty, !["unknown artist", "various artists"].contains(a) else { return [] }
        if let c = cache[key] { return c }
        if let t = inFlight[key] { return await t.value }
        let task = Task<[ArtistImage], Never> {
            async let live = Self.liveImages(artist: artist, near: year)
            async let albums = Self.albumImages(artist: artist, near: year)
            // kunstnerens verden: koncertfotos, kunstnerens egen Wikipedia-side, pressefoto,
            // alle frie billeder af kunstneren og udgivelser fra perioden – flettet
            async let page = Self.artistPageImages(artist: artist)
            async let press = Self.deezerPicture(artist: artist)
            async let any = Self.anyArtistImages(artist: artist)
            let l = await live, al = await albums, pg = await page, pr = await press, an = await any
            let sources = [l, pg, an, pr, al]
            var out: [ArtistImage] = []
            for i in 0..<(sources.map(\.count).max() ?? 0) {
                for src in sources where i < src.count { out.append(src[i]) }
            }
            return out
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        cache[key] = result
        return result
    }

    // MARK: koncertfotos (Wikimedia Commons)

    private struct CommonsResponse: Decodable {
        struct Query: Decodable { let pages: [String: Page]? }
        struct Page: Decodable { let title: String?; let imageinfo: [Info]? }
        struct Info: Decodable {
            let thumburl: String?
            let width: Int?
            let height: Int?
            let extmetadata: [String: Meta]?
        }
        struct Meta: Decodable { let value: String? }
        let query: Query?
    }

    private static func liveImages(artist: String, near year0: Int, limit: Int = 24) async -> [ArtistImage] {
        var comps = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        comps.queryItems = [
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"),
            URLQueryItem(name: "gsrsearch", value: "\"\(artist)\" (concert OR live OR performing OR festival) filetype:bitmap"),
            URLQueryItem(name: "gsrnamespace", value: "6"),
            URLQueryItem(name: "gsrlimit", value: "40"),
            URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|size|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "960"),
        ]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let found = try? JSONDecoder().decode(CommonsResponse.self, from: data),
              let pages = found.query?.pages?.values
        else { return [] }

        let want = CoverFetcher.normalize(artist)
        var picks: [(url: URL, year: Int)] = []
        for p in pages {
            guard let info = p.imageinfo?.first, let t = info.thumburl, let u = URL(string: t) else { continue }
            // kun liggende og ikke for små billeder
            if let w = info.width, let h = info.height, (w < 800 || h > w) { continue }
            // kunstnernavnet skal stå i titel eller beskrivelse
            let desc = (info.extmetadata?["ImageDescription"]?.value ?? "") + " " + (p.title ?? "")
            guard CoverFetcher.normalize(desc).contains(want), ImageFilter.isOK(desc) else { continue }
            let dateText = info.extmetadata?["DateTimeOriginal"]?.value ?? info.extmetadata?["DateTime"]?.value ?? ""
            let year = Self.year(in: dateText) ?? 0
            picks.append((u, year))
        }
        // fra albummets tid: året før til to år efter (turnéen); for få -> de nærmeste år
        if year0 > 0 {
            let near = picks.filter { $0.year >= year0 - 1 && $0.year <= year0 + 2 }
            picks = near.count >= 4 ? near
                : picks.filter { $0.year > 0 }.sorted { abs($0.year - year0) < abs($1.year - year0) }
        }
        picks.sort { $0.year < $1.year }
        var out: [ArtistImage] = []
        for p in picks.prefix(limit) {
            var r = URLRequest(url: p.url)
            r.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
            guard let (d, resp) = try? await URLSession.shared.data(for: r),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { continue }
            out.append(ArtistImage(image: img, year: p.year,
                                   label: p.year > 0 ? "live · \(p.year)" : "live", isLive: true))
        }
        return out
    }

    private static func year(in s: String) -> Int? {
        guard let r = s.range(of: "(19|20)\\d\\d", options: .regularExpression) else { return nil }
        return Int(s[r])
    }

    // MARK: mere af kunstneren

    private static func download(_ urls: [URL], label: String, limit: Int) async -> [ArtistImage] {
        var out: [ArtistImage] = []
        for u in urls {
            var r = URLRequest(url: u)
            r.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
            guard let (d, resp) = try? await URLSession.shared.data(for: r),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { continue }
            out.append(ArtistImage(image: img, year: 0, label: label, isLive: false))
            if out.count >= limit { break }
        }
        return out
    }

    /// billederne på kunstnerens egen Wikipedia-side (bandfotos, medlemmer, scener)
    private static func artistPageImages(artist: String) async -> [ArtistImage] {
        let a = CoverFetcher.normalize(artist)
        guard let d = await wiki([URLQueryItem(name: "list", value: "search"),
                                  URLQueryItem(name: "srsearch", value: "\(artist) band musician"),
                                  URLQueryItem(name: "srlimit", value: "5")]),
              let hits = try? JSONDecoder().decode(WikiSearch.self, from: d).query?.search,
              let page = hits.first(where: {
                  let t = CoverFetcher.normalize($0.title)
                  return t == a || t.hasPrefix(a + " ")
              })?.title
        else { return [] }
        guard let d2 = await wiki([URLQueryItem(name: "titles", value: page), URLQueryItem(name: "generator", value: "images"),
                                   URLQueryItem(name: "gimlimit", value: "40"), URLQueryItem(name: "prop", value: "imageinfo"),
                                   URLQueryItem(name: "iiprop", value: "url|size|mime|extmetadata"), URLQueryItem(name: "iiurlwidth", value: "960")]),
              let pages = try? JSONDecoder().decode(WikiPages.self, from: d2).query?.pages?.values
        else { return [] }
        let urls = pages.compactMap { p -> URL? in
            guard let i = p.imageinfo?.first, let t = i.thumburl,
                  ["image/jpeg", "image/png"].contains(i.mime ?? ""),
                  (i.width ?? 0) >= 500, (i.height ?? 0) >= 300,
                  ImageFilter.isOK((p.title ?? "") + " " + (i.extmetadata?["ImageDescription"]?.value ?? ""))
            else { return nil }
            return URL(string: t)
        }
        return await download(urls.shuffled(), label: "artist", limit: 14)
    }

    /// alle frie billeder af kunstneren på Commons (ikke kun koncerter)
    private static func anyArtistImages(artist: String) async -> [ArtistImage] {
        let urls = await commonsSearch("\"\(artist)\" filetype:bitmap", count: 80)
        return await download(urls.shuffled(), label: "artist", limit: 16)
    }

    /// kunstnerens pressefoto (Deezer, åben søgning uden konto)
    private struct DeezerArtists: Decodable {
        struct A: Decodable { let name: String?; let picture_xl: String? }
        let data: [A]?
    }

    private static func deezerPicture(artist: String) async -> [ArtistImage] {
        var c = URLComponents(string: "https://api.deezer.com/search/artist")!
        c.queryItems = [URLQueryItem(name: "q", value: artist), URLQueryItem(name: "limit", value: "3")]
        guard let u = c.url,
              let (d, _) = try? await URLSession.shared.data(from: u),
              let res = try? JSONDecoder().decode(DeezerArtists.self, from: d).data else { return [] }
        let want = CoverFetcher.normalize(artist)
        guard let hit = res.first(where: { CoverFetcher.normalize($0.name ?? "") == want }),
              let p = hit.picture_xl, let pu = URL(string: p),
              !p.contains("/artist//") else { return [] }   // tomt standardbillede
        return await download([pu], label: "artist", limit: 1)
    }

    // MARK: fri Commons-søgning (bruges af den brede kilde images(for:), ikke af visuals)

    /// søgning i Wikimedia Commons: liggende billeder på mindst 800 px, 1280 px udgave
    private static func commonsSearch(_ query: String, count: Int) async -> [URL] {
        var comps = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        comps.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"), URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrnamespace", value: "6"), URLQueryItem(name: "gsrlimit", value: String(count)),
            URLQueryItem(name: "prop", value: "imageinfo"), URLQueryItem(name: "iiprop", value: "url|size|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "960")]
        guard let url = comps.url else { return [] }
        var req = URLRequest(url: url)
        req.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let found = try? JSONDecoder().decode(CommonsResponse.self, from: data),
              let pages = found.query?.pages?.values else { return [] }
        return pages.compactMap { p -> URL? in
            guard let i = p.imageinfo?.first, let t = i.thumburl,
                  let w = i.width, let h = i.height, w >= 800, w >= h,
                  ImageFilter.isOK((p.title ?? "") + " " + (i.extmetadata?["ImageDescription"]?.value ?? ""))
            else { return nil }
            return URL(string: t)
        }.shuffled()
    }

    // MARK: albumcovers gennem tiden (Apples musikdatabase)

    private struct ITunes: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let wrapperType: String?
            let artistId: Int?
            let artistName: String?
            let collectionName: String?
            let artworkUrl100: String?
            let releaseDate: String?
        }
    }

    private static func albumImages(artist: String, near year0: Int, limit: Int = 12) async -> [ArtistImage] {
        // 1) find kunstneren
        var s = URLComponents(string: "https://itunes.apple.com/search")!
        s.queryItems = [URLQueryItem(name: "term", value: artist),
                        URLQueryItem(name: "entity", value: "musicArtist"),
                        URLQueryItem(name: "limit", value: "5")]
        guard let su = s.url,
              let (sd, _) = try? await URLSession.shared.data(from: su),
              let sr = try? JSONDecoder().decode(ITunes.self, from: sd) else { return [] }
        let want = CoverFetcher.normalize(artist)
        guard let id = (sr.results.first { CoverFetcher.normalize($0.artistName ?? "") == want } ?? sr.results.first)?.artistId
        else { return [] }

        // 2) alle albums
        var l = URLComponents(string: "https://itunes.apple.com/lookup")!
        l.queryItems = [URLQueryItem(name: "id", value: String(id)),
                        URLQueryItem(name: "entity", value: "album"),
                        URLQueryItem(name: "limit", value: "200")]
        guard let lu = l.url,
              let (ld, _) = try? await URLSession.shared.data(from: lu),
              let lr = try? JSONDecoder().decode(ITunes.self, from: ld) else { return [] }
        var seen = Set<String>()
        var albums: [(name: String, year: Int, art: String)] = []
        for it in lr.results where it.wrapperType == "collection" {
            guard let name = it.collectionName, let art = it.artworkUrl100 else { continue }
            let k = CoverFetcher.normalize(name)
            guard !k.isEmpty, !seen.contains(k) else { continue }
            seen.insert(k)
            albums.append((name.lowercased(), Int((it.releaseDate ?? "").prefix(4)) ?? 0, art))
        }
        // singler og udgivelser fra samme periode som albummet
        if year0 > 0 { albums = albums.filter { abs($0.year - year0) <= 1 } }
        albums.sort { $0.year < $1.year }
        let pick = Array(albums.prefix(limit))
        var out: [ArtistImage] = []
        for a in pick {
            guard let u = URL(string: a.art.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")),
                  let (d, resp) = try? await URLSession.shared.data(from: u),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { continue }
            out.append(ArtistImage(image: img, year: a.year,
                                   label: a.year > 0 ? "\(a.name) · \(a.year)" : a.name, isLive: false))
        }
        return out
    }
}
