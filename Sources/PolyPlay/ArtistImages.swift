import Foundation
import AppKit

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

/// alt visuals får om nummeret: billeder + et par linjer af historien bag nummeret
struct TrackWorld {
    var images: [ArtistImage] = []
    var story: [String] = []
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

    /// billeder og historie om netop dette nummer (Wikipedia), plus koncertfotos, tema og udgivelser
    func world(artist: String, title: String, album: String, year: Int) async -> TrackWorld {
        let key = [artist, title, album].map(CoverFetcher.normalize).joined(separator: "|")
        if let w = worlds[key] { return w }
        async let story = Self.wikiStory(artist: artist, title: title, album: album)
        async let rest = images(for: artist, title: title, year: year)
        let (st, r) = await (story, rest)
        // nummerets egne billeder først, så resten flettet ind
        var imgs: [ArtistImage] = []
        for i in 0..<max(st.images.count, r.count) {
            if i < st.images.count { imgs.append(st.images[i]) }
            if i < r.count { imgs.append(r[i]) }
        }
        let w = TrackWorld(images: imgs, story: st.story)
        worlds[key] = w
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

    /// find siden om nummeret (ellers albummet), hent dens billeder og indledningen
    private static func wikiStory(artist: String, title: String, album: String) async -> TrackWorld {
        let a = CoverFetcher.normalize(artist)
        var page: String?
        for (what, query) in [(title, "\(title) \(artist) song"), (album, "\(album) \(artist) album")] {
            let w = CoverFetcher.normalize(what)
            guard !w.isEmpty, !["loose tracks", "unknown album"].contains(w) else { continue }
            guard let d = await wiki([URLQueryItem(name: "list", value: "search"),
                                      URLQueryItem(name: "srsearch", value: query),
                                      URLQueryItem(name: "srlimit", value: "5")]),
                  let hits = try? JSONDecoder().decode(WikiSearch.self, from: d).query?.search else { continue }
            // siden skal hedde det samme som nummeret/albummet (fx "Time (Pink Floyd song)")
            if let hit = hits.first(where: {
                let t = CoverFetcher.normalize($0.title)
                return t == w || t.hasPrefix(w + " ") && (t.contains(a) || t.contains("song") || t.contains("album"))
            }) {
                page = hit.title
                break
            }
        }
        guard let page else { return TrackWorld() }
        var world = TrackWorld()

        // indledningen: et par korte sætninger
        if let d = await wiki([URLQueryItem(name: "titles", value: page), URLQueryItem(name: "prop", value: "extracts"),
                               URLQueryItem(name: "exintro", value: "1"), URLQueryItem(name: "explaintext", value: "1")]),
           let text = try? JSONDecoder().decode(WikiPages.self, from: d).query?.pages?.values.first?.extract {
            let sentences = text.replacingOccurrences(of: "\n", with: " ")
                .components(separatedBy: ". ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.count > 30 && $0.count < 170 }
            world.story = sentences.prefix(4).map { ($0.hasSuffix(".") ? $0 : $0 + ".").lowercased() }
        }

        // billederne på siden (fotos, ikke ikoner og logoer)
        if let d = await wiki([URLQueryItem(name: "titles", value: page), URLQueryItem(name: "generator", value: "images"),
                               URLQueryItem(name: "gimlimit", value: "40"), URLQueryItem(name: "prop", value: "imageinfo"),
                               URLQueryItem(name: "iiprop", value: "url|size|mime|extmetadata"), URLQueryItem(name: "iiurlwidth", value: "1280")]),
           let pages = try? JSONDecoder().decode(WikiPages.self, from: d).query?.pages?.values {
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
                world.images.append(ArtistImage(image: img, year: 0, label: page.lowercased(), isLive: false))
                if world.images.count >= 8 { break }
            }
        }
        return world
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

    private static func liveImages(artist: String, near year0: Int, limit: Int = 14) async -> [ArtistImage] {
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
            URLQueryItem(name: "iiurlwidth", value: "1280"),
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
                                   URLQueryItem(name: "iiprop", value: "url|size|mime|extmetadata"), URLQueryItem(name: "iiurlwidth", value: "1280")]),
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
        return await download(urls.shuffled(), label: "artist", limit: 8)
    }

    /// alle frie billeder af kunstneren på Commons (ikke kun koncerter)
    private static func anyArtistImages(artist: String) async -> [ArtistImage] {
        let urls = await commonsSearch("\"\(artist)\" filetype:bitmap", count: 40)
        return await download(urls, label: "artist", limit: 8)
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

    // MARK: tema ud fra titlen ("time" -> ure, "money" -> penge …)

    private static let stopWords: Set<String> = [
        "the", "a", "an", "of", "and", "in", "on", "to", "for", "my", "your", "me", "you", "is", "it",
        "remastered", "remaster", "version", "live", "mix", "edit", "radio", "original", "feat", "ft", "pt", "part"]

    private static func themeImages(title: String, limit: Int = 8) async -> [ArtistImage] {
        let words = CoverFetcher.normalize(title).split(separator: " ").map(String.init)
            .filter { $0.count > 2 && !stopWords.contains($0) && Int($0) == nil }
        guard !words.isEmpty else { return [] }
        let q = words.prefix(3).joined(separator: " ")
        // først flotte, udvalgte fotos (Quality images), ellers alle
        var urls = await commonsSearch("\(q) incategory:Quality_images filetype:bitmap", count: 30)
        if urls.count < 4 { urls += await commonsSearch("\(q) filetype:bitmap", count: 30) }
        var out: [ArtistImage] = []
        for u in urls.prefix(limit) {
            var r = URLRequest(url: u)
            r.setValue("PolyPlay/1.0 (macOS music player; visuals)", forHTTPHeaderField: "User-Agent")
            guard let (d, resp) = try? await URLSession.shared.data(for: r),
                  (resp as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { continue }
            out.append(ArtistImage(image: img, year: 0, label: q, isLive: false))
        }
        return out
    }

    /// søgning i Wikimedia Commons: liggende billeder på mindst 800 px, 1280 px udgave
    private static func commonsSearch(_ query: String, count: Int) async -> [URL] {
        var comps = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
        comps.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "generator", value: "search"), URLQueryItem(name: "gsrsearch", value: query),
            URLQueryItem(name: "gsrnamespace", value: "6"), URLQueryItem(name: "gsrlimit", value: String(count)),
            URLQueryItem(name: "prop", value: "imageinfo"), URLQueryItem(name: "iiprop", value: "url|size|extmetadata"),
            URLQueryItem(name: "iiurlwidth", value: "1280")]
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

    private static func albumImages(artist: String, near year0: Int, limit: Int = 6) async -> [ArtistImage] {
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
