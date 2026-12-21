import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

private struct StoredLyrics: Codable {
    var plain: String?
    var synced: String?
}

/// Busca letras en LRCLIB (servicio público y gratuito) y las guarda en el dispositivo.
@MainActor
final class LyricsStore: ObservableObject {
    @Published private(set) var lines: [LyricLine] = []
    @Published private(set) var plain: String?
    @Published private(set) var loading = false
    @Published private(set) var notFound = false

    private var loadedFor: UUID?

    func load(for track: Track) async {
        if loadedFor == track.id, !(lines.isEmpty && plain == nil && !notFound) { return }
        loadedFor = track.id
        lines = []
        plain = nil
        notFound = false
        loading = true
        defer { loading = false }

        let file = Storage.lyricsDir.appendingPathComponent(track.id.uuidString + ".json")
        if let data = try? Data(contentsOf: file),
           let stored = try? JSONDecoder().decode(StoredLyrics.self, from: data) {
            apply(stored)
            return
        }

        guard let found = await Self.fetch(track) else {
            if loadedFor == track.id { notFound = true }
            return
        }
        guard loadedFor == track.id else { return }
        if let data = try? JSONEncoder().encode(found) {
            try? data.write(to: file, options: .atomic)
        }
        apply(found)
    }

    private func apply(_ stored: StoredLyrics) {
        if let synced = stored.synced, !synced.isEmpty {
            let parsed = Self.parseLRC(synced)
            if !parsed.isEmpty {
                lines = parsed
                plain = stored.plain
                return
            }
        }
        if let p = stored.plain, !p.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            plain = p
        } else {
            notFound = true
        }
    }

    // MARK: - Red

    private struct Item: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private static func fetch(_ track: Track) async -> StoredLyrics? {
        let title = clean(track.title)
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        var items = [URLQueryItem(name: "track_name", value: title)]
        if !track.artist.isEmpty {
            items.append(URLQueryItem(name: "artist_name", value: track.artist))
        }
        comps?.queryItems = items
        guard let url = comps?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("SpotyFast/1.0", forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let results = try? JSONDecoder().decode([Item].self, from: data),
              !results.isEmpty else { return nil }

        func distance(_ item: Item) -> Double {
            guard track.duration > 0, let d = item.duration else { return 0 }
            return abs(d - track.duration)
        }

        let usable = results.filter {
            ($0.instrumental ?? false) == false &&
            (($0.syncedLyrics ?? "").isEmpty == false || ($0.plainLyrics ?? "").isEmpty == false)
        }
        // Prefiere letras sincronizadas y la duración más parecida.
        let best = usable
            .filter { ($0.syncedLyrics ?? "").isEmpty == false && distance($0) <= 6 }
            .min { distance($0) < distance($1) }
            ?? usable.filter { distance($0) <= 6 }.min { distance($0) < distance($1) }
            ?? usable.first

        guard let best else { return nil }
        return StoredLyrics(plain: best.plainLyrics, synced: best.syncedLyrics)
    }

    /// Quita textos como "(Official Video)" o "[Letra]" que estorban en la búsqueda.
    private static func clean(_ title: String) -> String {
        var t = title
        for pattern in ["\\(.*?\\)", "\\[.*?\\]"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? title : trimmed
    }

    // MARK: - LRC

    static func parseLRC(_ text: String) -> [LyricLine] {
        guard let regex = try? NSRegularExpression(pattern: "\\[(\\d+):(\\d+(?:\\.\\d+)?)\\]") else { return [] }
        var result: [(Double, String)] = []

        for raw in text.components(separatedBy: .newlines) {
            let line = raw as NSString
            let matches = regex.matches(in: raw, range: NSRange(location: 0, length: line.length))
            guard let last = matches.last else { continue }
            let lyric = line.substring(from: last.range.location + last.range.length)
                .trimmingCharacters(in: .whitespaces)
            for m in matches {
                let minutes = Double(line.substring(with: m.range(at: 1))) ?? 0
                let seconds = Double(line.substring(with: m.range(at: 2))) ?? 0
                result.append((minutes * 60 + seconds, lyric))
            }
        }

        return result
            .sorted { $0.0 < $1.0 }
            .enumerated()
            .map { LyricLine(id: $0.offset, time: $0.element.0, text: $0.element.1) }
    }
}
