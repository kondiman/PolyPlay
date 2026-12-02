import Foundation

struct SubtitleCue {
    let start: Double
    let end: Double
    let text: String
}

/// .srt ved siden af filmen: "film.srt" (eller fx "film.da.srt")
enum Subtitles {
    static func find(for video: URL) -> URL? {
        let folder = video.deletingLastPathComponent()
        let base = video.deletingPathExtension().lastPathComponent
        let exact = folder.appendingPathComponent(base + ".srt")
        if FileManager.default.fileExists(atPath: exact.path) { return exact }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let prefix = base.lowercased() + "."
        let candidates = files.filter {
            let n = $0.lastPathComponent.lowercased()
            return n.hasPrefix(prefix) && n.hasSuffix(".srt")
        }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        // dansk først, hvis der er flere
        return candidates.first { $0.lastPathComponent.lowercased().contains(".da") } ?? candidates.first
    }

    static func load(for video: URL) -> [SubtitleCue] {
        guard let url = find(for: video), let data = try? Data(contentsOf: url) else { return [] }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
            ?? ""
        return parse(text)
    }

    static func parse(_ raw: String) -> [SubtitleCue] {
        let s = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var cues: [SubtitleCue] = []
        var lines: [String] = []

        func flush() {
            defer { lines.removeAll() }
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { return }
            let parts = lines[i].components(separatedBy: "-->")
            guard parts.count == 2,
                  let a = time(parts[0]), let b = time(parts[1]) else { return }
            let body = lines[(i + 1)...]
                .map(clean)
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            if !body.isEmpty { cues.append(SubtitleCue(start: a, end: b, text: body)) }
        }

        for line in s.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else {
                lines.append(line)
            }
        }
        flush()
        return cues.sorted { $0.start < $1.start }
    }

    /// "00:01:02,345" (også med punktum)
    private static func time(_ str: String) -> Double? {
        let t = str.trimmingCharacters(in: .whitespaces)
            .components(separatedBy: " ").first ?? ""
        let hms = t.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard hms.count == 3,
              let h = Double(hms[0]), let m = Double(hms[1]), let sec = Double(hms[2]) else { return nil }
        return h * 3600 + m * 60 + sec
    }

    /// fjern <i>, <font …> og {\an8} m.m.
    private static func clean(_ line: String) -> String {
        line.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{[^}]*\\}", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Teksten der skal vises på tidspunktet t (binær søgning).
    static func text(at t: Double, in cues: [SubtitleCue]) -> String {
        guard !cues.isEmpty else { return "" }
        var lo = 0, hi = cues.count - 1, found = -1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if cues[mid].start <= t { found = mid; lo = mid + 1 } else { hi = mid - 1 }
        }
        guard found >= 0 else { return "" }
        // tjek også et par stykker før (overlappende linjer)
        var shown: [String] = []
        var i = found
        while i >= 0 && i >= found - 2 {
            if t <= cues[i].end { shown.insert(cues[i].text, at: 0) }
            i -= 1
        }
        return shown.joined(separator: "\n")
    }
}
