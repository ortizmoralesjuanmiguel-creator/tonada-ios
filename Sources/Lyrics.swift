import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double
    let text: String
}

struct LyricCandidate: Identifiable {
    let id = UUID()
    let title: String
    let artist: String
    let duration: Double
    let synced: String?
    let plain: String?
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
        defer { if loadedFor == track.id { loading = false } }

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

    /// Letras posibles para elegir a mano.
    func candidates(title: String, artist: String) async -> [LyricCandidate] {
        let t = title.trimmingCharacters(in: .whitespaces)
        let a = artist.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty || !a.isEmpty else { return [] }

        var attempts: [[URLQueryItem]] = []
        if !t.isEmpty && !a.isEmpty {
            attempts.append([URLQueryItem(name: "track_name", value: t), URLQueryItem(name: "artist_name", value: a)])
        }
        attempts.append([URLQueryItem(name: "q", value: [a, t].filter { !$0.isEmpty }.joined(separator: " "))])

        for query in attempts {
            var comps = URLComponents(string: "https://lrclib.net/api/search")
            comps?.queryItems = query
            guard let url = comps?.url else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("JYVEN/1.1.6", forHTTPHeaderField: "User-Agent")
            guard let (data, _) = try? await URLSession.shared.data(for: request),
                  let items = try? JSONDecoder().decode([Item].self, from: data) else { continue }
            let list: [LyricCandidate] = items.compactMap { it in
                let synced = (it.syncedLyrics ?? "").isEmpty ? nil : it.syncedLyrics
                let plain = (it.plainLyrics ?? "").isEmpty ? nil : it.plainLyrics
                guard synced != nil || plain != nil else { return nil }
                return LyricCandidate(title: it.trackName ?? "Sin título", artist: it.artistName ?? "",
                                      duration: it.duration ?? 0, synced: synced, plain: plain)
            }
            .sorted { ($0.synced != nil ? 0 : 1) < ($1.synced != nil ? 0 : 1) }
            if !list.isEmpty { return Array(list.prefix(25)) }
        }
        return []
    }

    /// Letra guardada (con tiempos si los tiene) para mostrarla en el editor.
    func storedText(for track: Track) -> String {
        let file = Storage.lyricsDir.appendingPathComponent(track.id.uuidString + ".json")
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(StoredLyrics.self, from: data) else {
            return loadedFor == track.id ? (plain ?? "") : ""
        }
        if let s = stored.synced, !s.isEmpty { return s }
        return stored.plain ?? ""
    }

    /// Guarda una letra escrita por el usuario (si trae tiempos como [01:23.45], se sincroniza).
    func saveCustom(_ text: String, for track: Track) {
        let file = Storage.lyricsDir.appendingPathComponent(track.id.uuidString + ".json")
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty {
            try? FileManager.default.removeItem(at: file)
            if loadedFor == track.id {
                lines = []
                plain = nil
                notFound = true
            }
            return
        }
        var stored = StoredLyrics(plain: clean, synced: nil)
        if clean.range(of: "\\[\\d{1,3}:\\d{2}", options: .regularExpression) != nil {
            stored.synced = clean
            let stripped = clean.components(separatedBy: .newlines).map {
                $0.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
            }
            stored.plain = stripped.joined(separator: "\n")
        }
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: file, options: .atomic)
        }
        if loadedFor == track.id {
            lines = []
            plain = nil
            notFound = false
            apply(stored)
        }
    }

    /// Descarga y guarda la letra sin tocar lo que se está mostrando.
    func prefetch(_ track: Track) async {
        let file = Storage.lyricsDir.appendingPathComponent(track.id.uuidString + ".json")
        if FileManager.default.fileExists(atPath: file.path) { return }
        if let found = await Self.fetch(track), let data = try? JSONEncoder().encode(found) {
            try? data.write(to: file, options: .atomic)
        }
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
        let artist = firstArtist(track.artist)

        // Primero con título y artista; si no hay nada, solo con el título.
        var attempts: [[URLQueryItem]] = []
        if !artist.isEmpty {
            attempts.append([URLQueryItem(name: "track_name", value: title),
                             URLQueryItem(name: "artist_name", value: artist)])
        }
        attempts.append([URLQueryItem(name: "track_name", value: title)])
        if !artist.isEmpty {
            attempts.append([URLQueryItem(name: "q", value: artist + " " + title)])
        }

        for query in attempts {
            if let found = await search(query, track: track) { return found }
        }
        return nil
    }

    private static func search(_ query: [URLQueryItem], track: Track) async -> StoredLyrics? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        comps?.queryItems = query
        guard let url = comps?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("JYVEN/1.1.6", forHTTPHeaderField: "User-Agent")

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
            .filter { ($0.syncedLyrics ?? "").isEmpty == false && distance($0) <= 8 }
            .min { distance($0) < distance($1) }
            ?? usable.filter { distance($0) <= 8 }.min { distance($0) < distance($1) }

        guard let best else { return nil }
        return StoredLyrics(plain: best.plainLyrics, synced: best.syncedLyrics)
    }

    /// Quita textos como "(Official Video)", "[Letra]", "| @canal" o "ft. alguien".
    private static func clean(_ title: String) -> String {
        var t = title
        if let bar = t.firstIndex(of: "|") { t = String(t[..<bar]) }
        for pattern in ["\\(.*?\\)", "\\[.*?\\]", "@\\S+"] {
            t = t.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? title : trimmed
    }

    /// De "Justym, El Ondure & Otro" deja solo el primer artista.
    private static func firstArtist(_ artist: String) -> String {
        var a = artist
        for sep in [",", "&", " feat.", " ft.", " x ", " X ", " con "] {
            if let r = a.range(of: sep) { a = String(a[..<r.lowerBound]) }
        }
        return a.trimmingCharacters(in: .whitespacesAndNewlines)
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
