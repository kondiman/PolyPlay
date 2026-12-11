import Foundation
import AVFoundation
import AppKit

struct Track: Identifiable, Hashable, Codable {
    var id: URL { url }
    let url: URL
    let title: String
    let artist: String
    let album: String
    let number: Int
    let duration: Double
    var year: String = ""
    var genre: String = ""
}

struct Album: Identifiable, Hashable {
    let id: String          // mappens sti
    let name: String
    let artist: String
    let folder: URL
    let tracks: [Track]

    /// årgang: fra tags, ellers slået op på nettet (gemt), 0 hvis ukendt
    var year: Int {
        let t = tagYear
        if t > 0 { return t }
        if let f = AlbumYears.yearIn(folder.lastPathComponent) ?? AlbumYears.yearIn(name) { return f }
        return AlbumYears.cached(artist, name) ?? 0
    }

    /// årgang fra filernes tags (den hyppigste blandt numrene), 0 hvis ingen
    var tagYear: Int {
        var count: [Int: Int] = [:]
        for t in tracks { if let y = Int(t.year.prefix(4)), y > 1800 { count[y, default: 0] += 1 } }
        return count.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }?.key ?? 0
    }
}

extension Album {
    /// ældste først; albums uden årgang til sidst, i alfabetisk rækkefølge
    static func byYear(_ a: Album, _ b: Album) -> Bool {
        let ya = a.year, yb = b.year
        if ya != yb { return ya == 0 ? false : yb == 0 ? true : ya < yb }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

struct Artist: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let albums: [Album]
}

/// En fil på disken: sti, ændringsdato, størrelse
struct FileStamp: Hashable, Codable {
    let url: URL
    let modified: Double
    let size: Int
}

/// Det huskede arkiv (gemmes i ~/Library/Application Support/PolyPlay)
struct LibraryCache: Codable {
    var version = 2
    var folder: String
    var entries: [Entry]
    struct Entry: Codable {
        let stamp: FileStamp
        let track: Track
    }
}

@MainActor
final class Library: ObservableObject {
    nonisolated static let supported: Set<String> = ["mp3", "mp4", "m4a", "wav", "aif", "aiff", "aac", "flac"]

    @Published private(set) var artists: [Artist] = []
    private var yearTask: Task<Void, Never>?

    /// albums uden årgang i tags: slå op (én gang pr. album) og sortér igen
    private func fillYears() {
        yearTask?.cancel()
        let all = artists.flatMap(\.albums)
        yearTask = Task { [weak self] in
            _ = await AlbumYears.fill(all) { [weak self] in
                await MainActor.run {
                    guard let self, !Task.isCancelled else { return }
                    self.artists = self.artists.map { Artist(name: $0.name, albums: $0.albums.sorted(by: Album.byYear)) }
                }
            }
        }
    }
    @Published private(set) var folder: URL?
    /// kun true ved allerførste indlæsning af en mappe (uden huskede data)
    @Published private(set) var isScanning = false
    @Published private(set) var scanned = 0

    private var scanTask: Task<Void, Never>?

    init() {
        if let path = UserDefaults.standard.string(forKey: "musicFolder"),
           FileManager.default.fileExists(atPath: path) {
            folder = URL(fileURLWithPath: path, isDirectory: true)
            loadCacheThenRefresh()
        }
    }

    var folderDisplay: String {
        guard let folder else { return "no folder chosen" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = folder.path
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "choose"
        panel.message = "choose your music folder"
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url.path, forKey: "musicFolder")
            artists = []
            refresh(using: [:])
        }
    }

    /// Vis det huskede arkiv med det samme, og tjek bagefter stille og roligt for ændringer.
    private func loadCacheThenRefresh() {
        guard let root = folder else { return }
        scanTask?.cancel()
        scanTask = Task { [weak self] in
            let cached: [FileStamp: Track] = await Task.detached(priority: .userInitiated) {
                Library.readCache(for: root)
            }.value
            guard let self else { return }
            if !cached.isEmpty {
                let built = await Task.detached(priority: .userInitiated) {
                    Library.build(Array(cached.values))
                }.value
                self.artists = built
            }
            self.refresh(using: cached)
        }
    }

    /// Gennemgå mappen. Filer der ikke er ændret, genbruges fra arkivet;
    /// kun nye/ændrede filer læses. Listen opdateres kun hvis noget er ændret.
    func refresh(using known: [FileStamp: Track]) {
        guard let root = folder else { return }
        scanTask?.cancel()
        let quiet = !known.isEmpty
        if !quiet { isScanning = true; scanned = 0 }

        scanTask = Task { [weak self] in
            let stamps: [FileStamp] = await Task.detached(priority: .utility) {
                Library.findAudioFiles(in: root)
            }.value

            var result: [FileStamp: Track] = [:]
            var toRead: [FileStamp] = []
            for st in stamps {
                if let t = known[st] { result[st] = t } else { toRead.append(st) }
            }
            let removed = known.count != result.count

            let chunk = 8
            var i = 0
            while i < toRead.count {
                if Task.isCancelled { return }
                let slice = Array(toRead[i..<min(i + chunk, toRead.count)])
                let loaded = await withTaskGroup(of: (FileStamp, Track).self) { group -> [(FileStamp, Track)] in
                    for st in slice {
                        group.addTask(priority: .utility) { (st, await Library.readTrack(st.url, root: root)) }
                    }
                    var out: [(FileStamp, Track)] = []
                    for await pair in group { out.append(pair) }
                    return out
                }
                for (st, t) in loaded { result[st] = t }
                i += chunk
                if !quiet { self?.scanned = result.count }
            }

            guard let self, !Task.isCancelled else { return }
            if !toRead.isEmpty || removed || !quiet {
                let snapshot = result
                let built = await Task.detached(priority: .utility) {
                    Library.writeCache(snapshot, for: root)
                    return Library.build(Array(snapshot.values))
                }.value
                self.artists = built
            }
            self.isScanning = false
            self.fillYears()
        }
    }

    // MARK: - arkiv på disken

    nonisolated static var cacheURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PolyPlay", isDirectory: true)
            .appendingPathComponent("library.json")
    }

    nonisolated static func readCache(for root: URL) -> [FileStamp: Track] {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(LibraryCache.self, from: data),
              cache.version == 2, cache.folder == root.path else { return [:] }
        var out: [FileStamp: Track] = [:]
        let english = ["ukendt kunstner": "unknown artist", "løse numre": "loose tracks"]
        for e in cache.entries {
            var t = e.track
            if english[t.artist] != nil || english[t.album] != nil {
                t = Track(url: t.url, title: t.title,
                          artist: english[t.artist] ?? t.artist, album: english[t.album] ?? t.album,
                          number: t.number, duration: t.duration, year: t.year, genre: t.genre)
            }
            out[e.stamp] = t
        }
        return out
    }

    nonisolated static func writeCache(_ map: [FileStamp: Track], for root: URL) {
        let cache = LibraryCache(folder: root.path,
                                 entries: map.map { LibraryCache.Entry(stamp: $0.key, track: $0.value) })
        guard let data = try? JSONEncoder().encode(cache) else { return }
        let url = cacheURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - scanning (kører udenfor main)

    nonisolated static func findAudioFiles(in root: URL) -> [FileStamp] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let e = FileManager.default.enumerator(at: root,
                                                     includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [FileStamp] = []
        for case let url as URL in e where supported.contains(url.pathExtension.lowercased()) {
            let v = try? url.resourceValues(forKeys: Set(keys))
            let modified: Double = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size: Int = v?.fileSize ?? 0
            out.append(FileStamp(url: url, modified: modified, size: size))
        }
        return out
    }

    nonisolated static func readTrack(_ url: URL, root: URL) async -> Track {
        let fileTitle = url.deletingPathExtension().lastPathComponent
        let (fileNumber, cleanTitle) = splitLeadingNumber(fileTitle)
        let parent = url.deletingLastPathComponent()
        let grand = parent.deletingLastPathComponent()
        let isRootParent = parent.standardizedFileURL == root.standardizedFileURL
        let folderAlbum = isRootParent ? "loose tracks" : parent.lastPathComponent
        let folderArtist = (isRootParent || grand.standardizedFileURL == root.standardizedFileURL)
            ? "unknown artist" : grand.lastPathComponent

        var title = cleanTitle
        var artist = folderArtist
        var album = folderAlbum
        var number = fileNumber ?? 0
        var duration = 0.0
        var year = ""

        let asset = AVURLAsset(url: url)
        if url.pathExtension.lowercased() != "flac", let loaded = try? await asset.load(.commonMetadata, .duration) {
            let (common, dur) = loaded
            duration = dur.seconds.isFinite ? dur.seconds : 0
            for item in common {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let s = item.stringValue, !s.isEmpty { title = s }
                case .commonKeyArtist:
                    if let s = item.stringValue, !s.isEmpty { artist = s }
                case .commonKeyAlbumName:
                    if let s = item.stringValue, !s.isEmpty { album = s }
                case .commonKeyCreationDate:
                    if let s = item.stringValue { year = String(s.prefix(4)) }
                default: break
                }
            }
        }
        // flac: tags (vorbis comments) og længde læses direkte fra filen
        if url.pathExtension.lowercased() == "flac", let f = FLACInfo.read(url) {
            if let s = f.tags["title"] { title = s }
            if let s = f.tags["artist"] ?? f.tags["albumartist"] { artist = s }
            if let s = f.tags["album"] { album = s }
            if let s = f.tags["tracknumber"], let n = Int(s.split(separator: "/").first ?? ""), n > 0 { number = n }
            if let s = f.tags["date"] ?? f.tags["year"], Int(s.prefix(4)) != nil { year = String(s.prefix(4)) }
            if f.duration > 0 { duration = f.duration }
            return Track(url: url, title: title, artist: artist, album: album, number: number,
                         duration: duration, year: year, genre: cleanGenre(f.tags["genre"] ?? ""))
        }
        let extra = await extraTags(asset)
        if number == 0, let n = extra.number { number = n }
        if year.isEmpty { year = extra.year }
        return Track(url: url, title: title, artist: artist, album: album, number: number,
                     duration: duration, year: year, genre: extra.genre)
    }

    /// nummer, genre og år fra id3 / itunes-tags
    nonisolated static func extraTags(_ asset: AVURLAsset) async -> (number: Int?, genre: String, year: String) {
        guard let all = try? await asset.load(.metadata) else { return (nil, "", "") }
        var number: Int?
        var genre = ""
        var year = ""
        for item in all {
            guard let id = item.identifier else { continue }
            switch id {
            case .id3MetadataTrackNumber:
                if number == nil, let s = item.stringValue {
                    let first = s.split(separator: "/").first.map(String.init) ?? ""
                    number = Int(first.trimmingCharacters(in: .whitespaces))
                }
            case .iTunesMetadataTrackNumber:
                if number == nil, let d = item.dataValue, d.count >= 4 {
                    let b = [UInt8](d)
                    let n = Int(b[2]) << 8 | Int(b[3])
                    if n > 0 { number = n }
                }
            case .id3MetadataContentType, .iTunesMetadataUserGenre, .quickTimeMetadataGenre:
                if genre.isEmpty, let s = item.stringValue { genre = cleanGenre(s) }
            case .id3MetadataYear, .id3MetadataRecordingTime, .iTunesMetadataReleaseDate, .quickTimeMetadataYear:
                if year.isEmpty, let s = item.stringValue {
                    let y = String(s.prefix(4))
                    if Int(y) != nil { year = y }
                }
            default: break
            }
        }
        return (number, genre, year)
    }

    /// id3 skriver nogle gange "(17)" eller "(17)Rock" – behold kun teksten
    nonisolated static func cleanGenre(_ s: String) -> String {
        let t = s.replacingOccurrences(of: #"^\(\d+\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        if t.isEmpty || Int(t) != nil { return "" }
        return t
    }

    nonisolated static func splitLeadingNumber(_ s: String) -> (Int?, String) {
        let digits = s.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3, let n = Int(digits) else { return (nil, s) }
        var rest = s.dropFirst(digits.count)
        while let c = rest.first, c == " " || c == "-" || c == "." || c == "_" { rest = rest.dropFirst() }
        return (n, rest.isEmpty ? s : String(rest))
    }

    /// Album = én mappe. Albumkunstner = den hyppigste kunstner, eller "diverse kunstnere".
    nonisolated static func build(_ tracks: [Track]) -> [Artist] {
        let byFolder = Dictionary(grouping: tracks) { $0.url.deletingLastPathComponent().path }
        var albums: [Album] = []
        for (path, ts) in byFolder {
            let sorted = ts.sorted {
                if $0.number != $1.number { return $0.number < $1.number }
                return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
            }
            let artistCounts = Dictionary(grouping: ts, by: { $0.artist.lowercased() })
            let top = artistCounts.max { $0.value.count < $1.value.count }
            let artistName: String
            if let top, Double(top.value.count) / Double(ts.count) >= 0.5 {
                artistName = top.value[0].artist
            } else {
                artistName = "various artists"
            }
            let albumCounts = Dictionary(grouping: ts, by: { $0.album })
            let albumName = albumCounts.max { $0.value.count < $1.value.count }?.key ?? URL(fileURLWithPath: path).lastPathComponent
            albums.append(Album(id: path, name: albumName, artist: artistName,
                                folder: URL(fileURLWithPath: path, isDirectory: true), tracks: sorted))
        }
        let byArtist = Dictionary(grouping: albums) { $0.artist.lowercased() }
        return byArtist.values.map { als in
            Artist(name: als[0].artist,
                   albums: als.sorted(by: Album.byYear))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - cover

    nonisolated static func loadArtwork(for track: Track) async -> NSImage? {
        let folder = track.url.deletingLastPathComponent()
        // 1) indlejret cover (flac: picture-blokken)
        if track.url.pathExtension.lowercased() == "flac",
           let d = FLACInfo.read(track.url, wantPicture: true)?.picture, let img = NSImage(data: d) { return img }
        let asset = AVURLAsset(url: track.url)
        if let common = try? await asset.load(.commonMetadata) {
            for item in common where item.commonKey == .commonKeyArtwork {
                if let d = item.dataValue, let img = NSImage(data: d) { return img }
            }
        }
        // 2) billedfil i mappen
        let names = ["cover", "folder", "front", "album", "artwork"]
        let exts = ["jpg", "jpeg", "png"]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let images = files.filter { exts.contains($0.pathExtension.lowercased()) }
        if let named = images.first(where: { names.contains($0.deletingPathExtension().lastPathComponent.lowercased()) }),
           let img = NSImage(contentsOf: named) { return img }
        if let any = images.first, let img = NSImage(contentsOf: any) { return img }
        return nil
    }
}
