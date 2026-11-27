import Foundation

struct StreamItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var url: String
}

@MainActor
final class StreamStore: ObservableObject {
    @Published var items: [StreamItem] = [] { didSet { save() } }

    private let key = "favoriteStreams"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let list = try? JSONDecoder().decode([StreamItem].self, from: data) {
            items = list
        } else {
            items = [
                StreamItem(name: "soma fm · groove salad", url: "https://somafm.com/groovesalad.pls"),
                StreamItem(name: "radio paradise", url: "https://stream.radioparadise.com/aac-320"),
                StreamItem(name: "nts 1", url: "https://stream-relay-geo.ntslive.net/stream"),
            ]
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// Accepterer "https://…" eller "navn https://…"
    @discardableResult
    func add(_ raw: String) -> Bool {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let range = text.range(of: #"(https?|icy)://\S+"#, options: .regularExpression) else { return false }
        var link = String(text[range])
        if link.hasPrefix("icy://") { link = "http://" + link.dropFirst(6) }
        var name = text.replacingCharacters(in: range, with: "").trimmingCharacters(in: .whitespaces)
        if name.isEmpty { name = URL(string: link)?.host?.replacingOccurrences(of: "www.", with: "") ?? link }
        items.append(StreamItem(name: name.lowercased(), url: link))
        return true
    }

    func remove(_ item: StreamItem) { items.removeAll { $0.id == item.id } }

    func rename(_ item: StreamItem, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { items[i].name = n }
    }

    func move(from: IndexSet, to: Int) { items.move(fromOffsets: from, toOffset: to) }

    /// .pls / .m3u peger på den rigtige stream: hent filen og tag første link.
    nonisolated static func resolve(_ link: String) async -> URL? {
        guard let url = URL(string: link) else { return nil }
        let ext = url.pathExtension.lowercased()
        guard ext == "pls" || ext == "m3u" else { return url }
        guard let result = try? await URLSession.shared.data(from: url) else { return url }
        let data = result.0
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return url }
        for line in text.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if ext == "pls" {
                if l.lowercased().hasPrefix("file"), let eq = l.firstIndex(of: "=") {
                    let v = String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if let u = URL(string: v) { return u }
                }
            } else if l.hasPrefix("http"), let u = URL(string: l) {
                return u
            }
        }
        return url
    }
}
