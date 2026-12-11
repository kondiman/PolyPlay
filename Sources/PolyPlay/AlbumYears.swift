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

    /// årgang skrevet i mappe- eller albumnavnet, fx "Album (1998)" eller "1998 - Album"
    static func yearIn(_ s: String) -> Int? {
        guard let r = s.range(of: #"(?<!\d)(19[0-9]{2}|20[0-9]{2})(?!\d)"#, options: .regularExpression),
              let y = Int(s[r]), y <= Calendar.current.component(.year, from: Date()) else { return nil }
        return y
    }

    /// navnet uden parenteser, klammer og årstal ("Album (Deluxe) [FLAC] 1998" -> "Album")
    static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: #"[\(\[\{][^\)\]\}]*[\)\]\}]"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"(?<!\d)(19|20)\d{2}(?!\d)"#, with: " ", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " -_.·"))
        return t.isEmpty ? s : t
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
    static func fill(_ albums: [Album], progress: @escaping () async -> Void) async -> Bool {
        let ignored: Set<String> = ["unknown artist", "loose tracks", "ukendt kunstner", "løse numre", ""]
        var found = false
        let todo = albums.filter { $0.year == 0 && cached($0.artist, $0.name) == nil }
        var failures = 0
        var i = 0
        while i < todo.count, !Task.isCancelled {
            let al = todo[i]
            if ignored.contains(al.name.lowercased()) { store(al.artist, al.name, 0); i += 1; continue }
            if let y = await lookup(artist: clean(al.artist), album: clean(al.name)) {
                store(al.artist, al.name, y)
                if y > 0 { found = true; await progress() }     // sortér løbende
                failures = 0
                i += 1
                // Apple tillader ca. 20 opslag i minuttet: rolig takt
                try? await Task.sleep(nanoseconds: 3_200_000_000)
            } else {
                // afvist eller netfejl: vent et minut og prøv samme album igen (giv op efter 3 gange)
                failures += 1
                if failures >= 3 { break }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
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
