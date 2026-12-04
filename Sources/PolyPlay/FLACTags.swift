import Foundation

/// Læser tags, længde og cover direkte fra en .flac-fil (metadata-blokkene i starten af filen).
/// Lyden afspilles af macOS selv; dette er kun til biblioteket og displayet.
struct FLACInfo {
    var tags: [String: String] = [:]      // nøgler med små bogstaver: title, artist, album, tracknumber, date, genre …
    var duration: Double = 0
    var sampleRate: Int = 0
    var bitsPerSample: Int = 0
    var picture: Data?                    // helst forsidecoveret (type 3)

    static func read(_ url: URL, wantPicture: Bool = false) -> FLACInfo? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let magic = try? fh.read(upToCount: 4), magic == Data("fLaC".utf8) else { return nil }

        var info = FLACInfo()
        var pictureType = Int.max
        var last = false
        var guardCount = 0
        while !last, guardCount < 64 {
            guardCount += 1
            guard let h = try? fh.read(upToCount: 4), h.count == 4 else { break }
            let b = [UInt8](h)
            last = b[0] & 0x80 != 0
            let type = Int(b[0] & 0x7f)
            let length = Int(b[1]) << 16 | Int(b[2]) << 8 | Int(b[3])
            let wanted = type == 0 || type == 4 || (type == 6 && wantPicture)
            if !wanted || length > 16_000_000 {
                guard let pos = try? fh.offset() else { break }
                try? fh.seek(toOffset: pos + UInt64(length))
                continue
            }
            guard let d = try? fh.read(upToCount: length), d.count == length else { break }
            let bytes = [UInt8](d)
            switch type {
            case 0: info.readStreamInfo(bytes)
            case 4: info.readComments(bytes)
            case 6:
                if let (ptype, data) = FLACInfo.readPicture(bytes), ptype == 3 || pictureType != 3 {
                    if ptype == 3 || info.picture == nil { info.picture = data; pictureType = ptype }
                }
            default: break
            }
        }
        return info
    }

    private mutating func readStreamInfo(_ b: [UInt8]) {
        guard b.count >= 18 else { return }
        let rate = Int(b[10]) << 12 | Int(b[11]) << 4 | Int(b[12]) >> 4
        let bits = ((Int(b[12]) & 0x01) << 4 | Int(b[13]) >> 4) + 1
        var total: UInt64 = UInt64(b[13] & 0x0f)
        for i in 14...17 { total = total << 8 | UInt64(b[i]) }
        sampleRate = rate
        bitsPerSample = bits
        if rate > 0 { duration = Double(total) / Double(rate) }
    }

    private mutating func readComments(_ b: [UInt8]) {
        var p = 0
        func u32() -> Int? {
            guard p + 4 <= b.count else { return nil }
            let v = Int(b[p]) | Int(b[p + 1]) << 8 | Int(b[p + 2]) << 16 | Int(b[p + 3]) << 24
            p += 4
            return v
        }
        guard let vendor = u32(), p + vendor <= b.count else { return }
        p += vendor
        guard let count = u32() else { return }
        for _ in 0..<min(count, 1000) {
            guard let len = u32(), p + len <= b.count else { return }
            let s = String(decoding: b[p..<(p + len)], as: UTF8.self)
            p += len
            guard let eq = s.firstIndex(of: "=") else { continue }
            let key = s[..<eq].lowercased()
            let value = String(s[s.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if tags[key] == nil, !value.isEmpty { tags[key] = value }
        }
    }

    private static func readPicture(_ b: [UInt8]) -> (Int, Data)? {
        var p = 0
        func u32() -> Int? {
            guard p + 4 <= b.count else { return nil }
            let v = Int(b[p]) << 24 | Int(b[p + 1]) << 16 | Int(b[p + 2]) << 8 | Int(b[p + 3])
            p += 4
            return v
        }
        guard let type = u32(), let mimeLen = u32() else { return nil }
        p += mimeLen
        guard let descLen = u32() else { return nil }
        p += descLen
        p += 16   // bredde, højde, farvedybde, antal farver
        guard let len = u32(), len > 0, p + len <= b.count else { return nil }
        return (type, Data(b[p..<(p + len)]))
    }
}
