import Foundation

/// Årgang for albums uden årgang i tags: slås op én gang i Apples musikdatabase
/// (samme som covers) og gemmes. "Ikke fundet" huskes også, så der ikke spørges igen.
enum AlbumYears {
    private static let storeKey = "albumYears"
    private static let lock = NSLock()
    private static var cache: [String: Int] = UserDefaults.standard.dictionary(forKey: storeKey) as? [String: Int] ?? [:]

    static func key(_ artist: String, _ album: String) -> String {
        (artist + "|" + album).lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// nil = ikke slået op endnu, 0 = ikke fundet
    static func cached(_ artist: String, _ album: String) -> Int? {
        lock.lock(); defer { lock.unlock() }
        return cache[key(artist, album)]
    }

    private static func store(_ artist: String, _ album: String, _ year: Int) {
        lock.lock()
        cache[key(artist, album)] = year
        let copy = cache
        lock.unlock()
        UserDefaults.standard.set(copy, forKey: storeKey)
    }

    /// slå de manglende op, ét ad gangen og roligt; returnerer true hvis noget blev fundet
    static func fill(_ albums: [Album]) async -> Bool {
        let ignored: Set<String> = ["unknown artist", "loose tracks", "ukendt kunstner", "løse numre", ""]
        var found = false
        for al in albums where al.tagYear == 0 && cached(al.artist, al.name) == nil {
            if Task.isCancelled { break }
            guard !ignored.contains(al.name.lowercased()) else { store(al.artist, al.name, 0); continue }
            guard let y = await lookup(artist: al.artist, album: al.name) else { continue }   // netfejl: prøv igen senere
            store(al.artist, al.name, y)
            if y > 0 { found = true }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return found
    }

    private struct Result: Decodable {
        let results: [Item]
        struct Item: Decodable {
            let artistName: String?
            let collectionName: String?
            let releaseDate: String?
        }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    /// nil ved netfejl, 0 hvis intet passende album blev fundet
    private static func lookup(artist: String, album: String) async -> Int? {
        let various = ["various artists", "diverse kunstnere", "unknown artist", "ukendt kunstner"].contains(artist.lowercased())
        var comps = URLComponents(string: "https://itunes.apple.com/search")!
        comps.queryItems = [
            URLQueryItem(name: "term", value: various ? album : "\(artist) \(album)"),
            URLQueryItem(name: "entity", value: "album"),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "limit", value: "15")
        ]
        guard let url = comps.url,
              let res = try? await URLSession.shared.data(from: url),
              (res.1 as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(Result.self, from: res.0)
        else { return nil }
        let wa = norm(album), wr = norm(artist)
        var best: (score: Int, year: Int)?
        for it in r.results {
            guard let d = it.releaseDate, let y = Int(d.prefix(4)), let col = it.collectionName else { continue }
            let c = norm(col), ar = norm(it.artistName ?? "")
            let aScore = c == wa ? 3 : (!c.isEmpty && (c.contains(wa) || wa.contains(c)) ? 1 : 0)
            guard aScore > 0 else { continue }
            let rScore = various ? 1 : (ar == wr ? 3 : (!ar.isEmpty && (ar.contains(wr) || wr.contains(ar)) ? 1 : 0))
            guard rScore > 0 else { continue }
            let score = aScore + rScore
            // ved lige godt match: den ældste udgave (originalen frem for genudgivelser)
            if best == nil || score > best!.score || (score == best!.score && y < best!.year) { best = (score, y) }
        }
        return best?.year ?? 0
    }
}
