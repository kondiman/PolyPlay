import Foundation
import AVFoundation
import AppKit

struct Track: Identifiable, Hashable {
    var id: URL { url }
    let url: URL
    let title: String
    let artist: String
    let album: String
    let number: Int
    let duration: Double
}

struct Album: Identifiable, Hashable {
    let id: String          // mappens sti
    let name: String
    let artist: String
    let folder: URL
    let tracks: [Track]
}

struct Artist: Identifiable, Hashable {
    var id: String { name.lowercased() }
    let name: String
    let albums: [Album]
}

@MainActor
final class Library: ObservableObject {
    nonisolated static let supported: Set<String> = ["mp3", "mp4", "m4a", "wav", "aif", "aiff", "aac"]

    @Published private(set) var artists: [Artist] = []
    @Published private(set) var folder: URL?
    @Published private(set) var isScanning = false
    @Published private(set) var scanned = 0

    private var scanTask: Task<Void, Never>?

    init() {
        if let path = UserDefaults.standard.string(forKey: "musicFolder") {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: path) {
                folder = url
                rescan()
            }
        }
    }

    var folderDisplay: String {
        guard let folder else { return "ingen mappe valgt" }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = folder.path
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "vælg"
        panel.message = "vælg din musikmappe"
        if let folder { panel.directoryURL = folder }
        if panel.runModal() == .OK, let url = panel.url {
            folder = url
            UserDefaults.standard.set(url.path, forKey: "musicFolder")
            rescan()
        }
    }

    func rescan() {
        guard let root = folder else { return }
        scanTask?.cancel()
        isScanning = true
        scanned = 0
        scanTask = Task { [weak self] in
            let files = await Task.detached(priority: .userInitiated) {
                Library.findAudioFiles(in: root)
            }.value

            var tracks: [Track] = []
            tracks.reserveCapacity(files.count)
            let chunk = 16
            var i = 0
            while i < files.count {
                if Task.isCancelled { return }
                let slice = Array(files[i..<min(i + chunk, files.count)])
                let loaded = await withTaskGroup(of: Track.self) { group -> [Track] in
                    for url in slice {
                        group.addTask { await Library.readTrack(url, root: root) }
                    }
                    var out: [Track] = []
                    for await t in group { out.append(t) }
                    return out
                }
                tracks.append(contentsOf: loaded)
                i += chunk
                self?.scanned = tracks.count
            }
            let built = Library.build(tracks)
            self?.artists = built
            self?.isScanning = false
        }
    }

    // MARK: - scanning (kører udenfor main)

    nonisolated static func findAudioFiles(in root: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: root,
                                                     includingPropertiesForKeys: [.isRegularFileKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in e where supported.contains(url.pathExtension.lowercased()) {
            out.append(url)
        }
        return out
    }

    nonisolated static func readTrack(_ url: URL, root: URL) async -> Track {
        let fileTitle = url.deletingPathExtension().lastPathComponent
        let (fileNumber, cleanTitle) = splitLeadingNumber(fileTitle)
        let parent = url.deletingLastPathComponent()
        let grand = parent.deletingLastPathComponent()
        let isRootParent = parent.standardizedFileURL == root.standardizedFileURL
        let folderAlbum = isRootParent ? "løse numre" : parent.lastPathComponent
        let folderArtist = (isRootParent || grand.standardizedFileURL == root.standardizedFileURL)
            ? "ukendt kunstner" : grand.lastPathComponent

        var title = cleanTitle
        var artist = folderArtist
        var album = folderAlbum
        var number = fileNumber ?? 0
        var duration = 0.0

        let asset = AVURLAsset(url: url)
        if let loaded = try? await asset.load(.commonMetadata, .duration) {
            let (common, dur) = loaded
            duration = dur.seconds.isFinite ? dur.seconds : 0
            for item in common {
                guard let key = item.commonKey else { continue }
                switch key {
                case .commonKeyTitle:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { title = s }
                case .commonKeyArtist:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { artist = s }
                case .commonKeyAlbumName:
                    if let s = try? await item.load(.stringValue), !s.isEmpty { album = s }
                default: break
                }
            }
        }
        if number == 0, let n = await trackNumber(asset) { number = n }
        return Track(url: url, title: title, artist: artist, album: album, number: number, duration: duration)
    }

    nonisolated static func trackNumber(_ asset: AVURLAsset) async -> Int? {
        guard let all = try? await asset.load(.metadata) else { return nil }
        for item in all {
            guard let id = item.identifier else { continue }
            if id == .id3MetadataTrackNumber {
                if let s = try? await item.load(.stringValue),
                   let n = Int(s.split(separator: "/").first?.trimmingCharacters(in: .whitespaces) ?? "") { return n }
            } else if id == .iTunesMetadataTrackNumber {
                if let d = try? await item.load(.dataValue), d.count >= 4 {
                    let b = [UInt8](d)
                    let n = Int(b[2]) << 8 | Int(b[3])
                    if n > 0 { return n }
                }
            }
        }
        return nil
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
                artistName = "diverse kunstnere"
            }
            let albumCounts = Dictionary(grouping: ts, by: { $0.album })
            let albumName = albumCounts.max { $0.value.count < $1.value.count }?.key ?? URL(fileURLWithPath: path).lastPathComponent
            albums.append(Album(id: path, name: albumName, artist: artistName,
                                folder: URL(fileURLWithPath: path, isDirectory: true), tracks: sorted))
        }
        let byArtist = Dictionary(grouping: albums) { $0.artist.lowercased() }
        return byArtist.values.map { als in
            Artist(name: als[0].artist,
                   albums: als.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - cover

    nonisolated static func loadArtwork(for track: Track) async -> NSImage? {
        let folder = track.url.deletingLastPathComponent()
        // 1) indlejret cover
        let asset = AVURLAsset(url: track.url)
        if let common = try? await asset.load(.commonMetadata) {
            for item in common where item.commonKey == .commonKeyArtwork {
                if let d = try? await item.load(.dataValue), let img = NSImage(data: d) { return img }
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
