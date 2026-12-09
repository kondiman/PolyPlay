import Foundation
import CryptoKit

/// Henter manglende albumcovers fra Apples musikdatabase (iTunes Search API, gratis, ingen konto).
/// Covers gemmes i ~/Library/Application Support/PolyPlay/covers – musikmappen røres ikke.
actor CoverFetcher {
    static let shared = CoverFetcher()

    private var inFlight: [String: Task<Data?, Never>] = [:]
    private let retryAfter: TimeInterval = 30 * 24 * 3600   // "ikke fundet" huskes i 30 dage

    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("PolyPlay/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Billeddata (jpg) for albummet, eller nil.
    func cover(artist: String, album: String) async -> Data? {
        let a = artist.trimmingCharacters(in: .whitespaces)
        let al = album.trimmingCharacters(in: .whitespaces)
        let ignored: Set<String> = ["unknown artist", "loose tracks", "ukendt kunstner", "løse numre", ""]
        guard !ignored.contains(al.lowercased()) else { return nil }

        let key = Self.key(a, al)
        let file = folder.appendingPathComponent(key + ".jpg")
        let miss = folder.appendingPathComponent(key + ".none")
        let fm = FileManager.default

        if let d = try? Data(contentsOf: file) { return d }
        if let attrs = try? fm.attributesOfItem(atPath: miss.path),
           let date = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(date) < retryAfter {
            return nil
        }
        if let t = inFlight[key] { return await t.value }

        let task = Task<Data?, Never> { await Self.download(artist: a, album: al, file: file, miss: miss) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    /// streams: cover ud fra "kunstner - titel" (sangsøgning). Huskes kun mens appen kører.
    private var songCache: [String: Data?] = [:]

    func songCover(artist: String, title: String) async -> Data? {
        let key = Self.normalize(artist) + "|" + Self.normalize(title)
        if let hit = songCache[key] { return hit }
        let data = await Self.downloadSong(artist: artist, title: title)
        songCache[key] = .some(data)
        return data
    }

    private static func downloadSong(artist: String, title: String) async -> Data? {
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: "\(artist) \(title)"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "limit", value: "10")
        ]
        guard let url = comps.url,
              let res = try? await URLSession.shared.data(from: url),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let found = try? JSONDecoder().decode(SongResult.self, from: res.0)
        else { return nil }
        let wantArtist = normalize(artist), wantTitle = normalize(title)
        var best: (score: Int, art: String)?
        for item in found.results {
            guard let art = item.artworkUrl100 else { continue }
            let ar = normalize(item.artistName ?? ""), tr = normalize(item.trackName ?? "")
            let artistScore = ar == wantArtist ? 3 : ((!ar.isEmpty && (ar.contains(wantArtist) || wantArtist.contains(ar))) ? 1 : 0)
            guard artistScore > 0 else { continue }          // kunstneren skal passe
            let titleScore = tr == wantTitle ? 3 : ((!tr.isEmpty && (tr.contains(wantTitle) || wantTitle.contains(tr))) ? 1 : 0)
            let score = artistScore + titleScore
            if best == nil || score > best!.score { best = (score, art) }
        }
        guard let pick = best,
              let imgURL = URL(string: pick.art.replacingOccurrences(of: "100x100bb", with: "600x600bb")),
              let got = try? await URLSession.shared.data(from: imgURL),
              (got.1 as? HTTPURLResponse)?.statusCode == 200, !got.0.isEmpty
        else { return nil }
        return got.0
    }

    private struct SongResult: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let artistName: String?
            let trackName: String?
            let artworkUrl100: String?
        }
    }

    private static func key(_ artist: String, _ album: String) -> String {
        let s = normalize(artist) + "|" + normalize(album)
        return SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    // MARK: søgning

    private struct SearchResult: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let artistName: String?
            let collectionName: String?
            let artworkUrl100: String?
        }
    }

    private static func download(artist: String, album: String, file: URL, miss: URL) async -> Data? {
        let various = ["various artists", "diverse kunstnere", "unknown artist", "ukendt kunstner"].contains(artist.lowercased())
        let term = various ? album : "\(artist) \(album)"
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "limit", value: "15")
        ]
        guard let url = comps.url,
              let res = try? await URLSession.shared.data(from: url),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let found = try? JSONDecoder().decode(SearchResult.self, from: res.0)
        else { return nil }   // netfejl: prøv igen næste gang (ingen "ikke fundet"-markering)

        // bedste match: albumnavnet skal passe, og kunstneren (medmindre "various artists")
        let wantAlbum = normalize(album)
        let wantArtist = normalize(artist)
        var best: (score: Int, art: String)?
        for item in found.results {
            guard let art = item.artworkUrl100, let col = item.collectionName else { continue }
            let c = normalize(col)
            let albumScore: Int = c == wantAlbum ? 3 : ((c.contains(wantAlbum) || wantAlbum.contains(c)) && !c.isEmpty ? 1 : 0)
            guard albumScore > 0 else { continue }
            let ar = normalize(item.artistName ?? "")
            let artistScore: Int = ar == wantArtist ? 3 : ((ar.contains(wantArtist) || wantArtist.contains(ar)) && !ar.isEmpty ? 1 : 0)
            if !various && artistScore == 0 { continue }
            let score = albumScore + artistScore
            if best == nil || score > best!.score { best = (score, art) }
        }
        guard let pick = best else {
            try? Data().write(to: miss)       // intet passende cover: husk det i 30 dage
            return nil
        }

        // større udgave af billedet (600×600)
        let bigURL = pick.art.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        guard let imgURL = URL(string: bigURL),
              let got = try? await URLSession.shared.data(from: imgURL),
              (got.1 as? HTTPURLResponse)?.statusCode == 200,
              !got.0.isEmpty
        else { return nil }
        let img = got.0
        try? img.write(to: file, options: .atomic)
        return img
    }

    /// små bogstaver, uden tegnsætning og uden "(deluxe edition)", "[remastered]" osv.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: "\\([^)]*\\)|\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        for w in [" - remastered", " remastered", " deluxe edition", " deluxe", " expanded edition", " special edition"] {
            t = t.replacingOccurrences(of: w, with: " ")
        }
        t = t.replacingOccurrences(of: "&", with: " and ")
        t = t.folding(options: .diacriticInsensitive, locale: nil)
        let allowed = CharacterSet.alphanumerics.union(.whitespaces)
        t = String(t.unicodeScalars.filter { allowed.contains($0) })
        if t.hasPrefix("the ") { t = String(t.dropFirst(4)) }
        return t.split(separator: " ").joined(separator: " ")
    }
}
