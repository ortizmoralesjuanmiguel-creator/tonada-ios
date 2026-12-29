import SwiftUI
import Foundation
import AVFoundation
import TDLibKit

// MARK: - Almacenamiento

enum Storage {
    static let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static let musicDir: URL = {
        let url = docs.appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let libraryFile = docs.appendingPathComponent("library.json")

    static let coversDir: URL = {
        let url = docs.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static let lyricsDir: URL = {
        let url = docs.appendingPathComponent("Lyrics", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}

// MARK: - Artistas y álbumes

func splitArtists(_ text: String) -> [String] {
    var t = text
    for sep in [" feat. ", " feat ", " ft. ", " ft ", " & ", ";", " / "] {
        t = t.replacingOccurrences(of: sep, with: ",", options: .caseInsensitive)
    }
    return t.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
}

extension Track {
    var artistParts: [String] { splitArtists(artist) }
    var primaryArtist: String { artistParts.first ?? (artist.isEmpty ? "Artista desconocido" : artist) }
    var albumKey: String? {
        guard let a = album, !a.isEmpty else { return nil }
        return a.folded + "|" + primaryArtist.folded
    }
    /// Calidad aproximada calculada con el tamaño del archivo.
    var kbps: Int? {
        guard duration > 5,
              let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        else { return nil }
        let raw = Double(truncating: size) * 8 / duration / 1000
        let common: [Double] = [96, 128, 160, 192, 224, 256, 320]
        if let near = common.first(where: { abs($0 - raw) / $0 < 0.06 }) { return Int(near) }
        return Int(raw.rounded())
    }
}

struct Album: Identifiable, Hashable {
    let key: String
    let title: String
    let artist: String
    let year: Int?
    let tracks: [Track]
    var id: String { key }
    var seconds: Double { tracks.reduce(0) { $0 + $1.duration } }

    static func == (a: Album, b: Album) -> Bool { a.key == b.key }
    func hash(into hasher: inout Hasher) { hasher.combine(key) }
}

enum AlbumLookup {
    case found(String, Int?)
    case none
    case failed
}

// MARK: - Biblioteca

struct Track: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var artist: String
    var fileName: String
    var duration: Double
    var sourceKey: String?
    var addedAt = Date()
    var favorite: Bool?
    var album: String?
    var year: Int?
    var albumChecked: Bool?
    var customCover: Bool?
    /// El usuario le quitó el álbum a propósito: no se le vuelve a poner solo.
    var noAlbum: Bool?

    var url: URL { Storage.musicDir.appendingPathComponent(fileName) }
    var coverURL: URL { Storage.coversDir.appendingPathComponent(id.uuidString + ".jpg") }
    var isFavorite: Bool { favorite ?? false }
    var isImported: Bool { sourceKey == nil }
    var format: String {
        let ext = (fileName as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "AUDIO" : ext
    }
}

@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var tracks: [Track] = []

    init() { load() }

    private func load() {
        guard let data = try? Data(contentsOf: Storage.libraryFile),
              let list = try? JSONDecoder().decode([Track].self, from: data) else { return }
        // Descarta entradas cuyo archivo ya no existe.
        tracks = list.filter { FileManager.default.fileExists(atPath: $0.url.path) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tracks) {
            try? data.write(to: Storage.libraryFile, options: .atomic)
        }
    }

    /// Quita el álbum a las canciones de esos álbumes (las canciones se quedan en la biblioteca).
    func removeAlbums(keys: Set<String>) {
        var changed = false
        for i in tracks.indices {
            if let k = tracks[i].albumKey, keys.contains(k) {
                tracks[i].album = nil
                tracks[i].year = nil
                tracks[i].albumChecked = true
                tracks[i].noAlbum = true
                changed = true
            }
        }
        if changed { save() }
    }

    /// Álbumes agrupados a partir de las etiquetas de cada canción.
    var albums: [Album] {
        var groups: [String: [Track]] = [:]
        for t in tracks {
            if let k = t.albumKey { groups[k, default: []].append(t) }
        }
        return groups.map { key, list in
            let sorted = list.sorted { $0.addedAt < $1.addedAt }
            let artists = sorted.map { $0.primaryArtist }
            let top = Dictionary(grouping: artists, by: { $0 }).max { $0.value.count < $1.value.count }?.key
            return Album(key: key, title: sorted[0].album ?? "Álbum",
                         artist: top ?? sorted[0].primaryArtist,
                         year: sorted.compactMap { $0.year }.min(), tracks: sorted)
        }
        .sorted { $0.title.folded < $1.title.folded }
    }

    private var fillingAlbums = false

    /// Rellena álbumes y luego junta en el mismo álbum las canciones que tienen la misma carátula.
    func autoAlbums() async {
        await fillAlbums()
        guard !LowPower.isOn else { return }
        let covers = CoverSignatures.shared
        covers.ensure(tracks)
        var waited = 0
        while covers.isRunning && waited < 600 {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            waited += 1
        }
        unifyByCover(covers.sig)
    }

    /// Canciones del mismo artista principal con la misma carátula pasan a tener el mismo álbum
    /// (el nombre más repetido entre ellas; si ninguna tiene nombre, no se inventa uno).
    func unifyByCover(_ sig: [UUID: CoverSig]) {
        func clean(_ s: String?) -> String { (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        var byArtist: [String: [Int]] = [:]
        for (i, t) in tracks.enumerated() where sig[t.id] != nil && t.noAlbum != true {
            byArtist[t.primaryArtist.trimmingCharacters(in: .whitespaces).folded, default: []].append(i)
        }
        var changed = false
        for (_, idx) in byArtist {
            let n = idx.count
            guard n > 1 else { continue }
            var parent = Array(0..<n)
            func find(_ x: Int) -> Int {
                var x = x
                while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
                return x
            }
            for p in 0..<n {
                guard let a = sig[tracks[idx[p]].id] else { continue }
                for q in (p + 1)..<n {
                    guard let b = sig[tracks[idx[q]].id] else { continue }
                    if a.similar(b) { parent[find(p)] = find(q) }
                }
            }
            var clusters: [Int: [Int]] = [:]
            for p in 0..<n { clusters[find(p), default: []].append(idx[p]) }
            for (_, members) in clusters where members.count > 1 {
                var count: [String: Int] = [:]
                for i in members {
                    let name = clean(tracks[i].album)
                    if !name.isEmpty { count[name, default: 0] += 1 }
                }
                guard let best = count.max(by: { a, b in
                    a.value != b.value ? a.value < b.value : a.key.count > b.key.count
                })?.key else { continue }
                let year = members.compactMap { tracks[$0].year }.min()
                for i in members where clean(tracks[i].album) != best {
                    tracks[i].album = best
                    if tracks[i].year == nil { tracks[i].year = year }
                    tracks[i].albumChecked = true
                    changed = true
                }
            }
        }
        if changed { save() }
    }

    /// Lee el álbum de cada archivo (y, si falta, lo busca en iTunes) sin bloquear la interfaz.
    func fillAlbums() async {
        guard !fillingAlbums, !LowPower.isOn else { return }
        fillingAlbums = true
        defer { fillingAlbums = false }

        let pending = tracks.filter { $0.albumChecked != true }.map { $0.id }
        var updates: [UUID: (String?, Int?)] = [:]

        func flush() {
            guard !updates.isEmpty else { return }
            for (id, value) in updates {
                guard let i = tracks.firstIndex(where: { $0.id == id }) else { continue }
                if let cur = tracks[i].album, !cur.trimmingCharacters(in: .whitespaces).isEmpty {
                    tracks[i].albumChecked = true
                    continue
                }
                tracks[i].album = value.0
                tracks[i].year = value.1
                tracks[i].albumChecked = true
            }
            updates = [:]
            save()
        }

        var offline = false
        for id in pending {
            guard let t = tracks.first(where: { $0.id == id }) else { continue }
            let asset = AVURLAsset(url: t.url)
            let items = (try? await asset.load(.commonMetadata)) ?? []
            var album = await Self.text(.commonIdentifierAlbumName, in: items)
            var year: Int? = nil
            if let d = await Self.text(.commonIdentifierCreationDate, in: items), d.count >= 4 {
                year = Int(d.prefix(4))
            }
            if album == nil && !offline {
                switch await Self.lookupAlbum(title: t.title, artist: t.artist) {
                case .found(let name, let y):
                    album = name
                    if year == nil { year = y }
                case .none:
                    break
                case .failed:
                    offline = true
                }
                try? await Task.sleep(nanoseconds: 3_200_000_000)
            }
            if album == nil && offline { continue }
            updates[id] = (album, year)
            if updates.count >= 15 { flush() }
        }
        flush()
    }

    private static func lookupAlbum(title: String, artist: String) async -> AlbumLookup {
        let term = [artist, title].filter { !$0.isEmpty }.joined(separator: " ")
        guard !term.isEmpty else { return .none }
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = comps?.url else { return .none }
        struct Reply: Decodable {
            struct Item: Decodable {
                let trackName: String?
                let collectionName: String?
                let releaseDate: String?
            }
            let results: [Item]
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return .failed }
        let want = title.folded
        let hit = reply.results.first {
            guard let n = $0.trackName?.folded else { return false }
            return n == want || n.contains(want) || want.contains(n)
        }
        guard let item = hit, let name = item.collectionName, !name.isEmpty else { return .none }
        return .found(name, item.releaseDate.flatMap { Int($0.prefix(4)) })
    }

    func track(forKey key: String) -> Track? {
        tracks.first { $0.sourceKey == key }
    }

    func contains(key: String) -> Bool { track(forKey: key) != nil }

    /// Copia un archivo descargado a la carpeta de música y lo registra.
    func importFile(at source: URL, audio: BotAudio) throws -> Track {
        if let existing = track(forKey: audio.key) { return existing }

        var ext = (audio.fileName as NSString).pathExtension.lowercased()
        if ext.isEmpty { ext = source.pathExtension.lowercased() }
        if ext.isEmpty { ext = "mp3" }

        let base = Self.safeName(audio.artist.isEmpty ? audio.title : "\(audio.artist) - \(audio.title)")
        var name = "\(base).\(ext)"
        var n = 1
        while FileManager.default.fileExists(atPath: Storage.musicDir.appendingPathComponent(name).path) {
            n += 1
            name = "\(base) \(n).\(ext)"
        }

        try FileManager.default.copyItem(at: source, to: Storage.musicDir.appendingPathComponent(name))

        let track = Track(title: audio.title, artist: audio.artist, fileName: name,
                          duration: audio.duration, sourceKey: audio.key)
        tracks.insert(track, at: 0)
        save()
        return track
    }

    /// Añade ya a la biblioteca una canción que todavía se está descargando (el archivo llega después).
    func addPlaceholder(audio: BotAudio) -> Track {
        var ext = (audio.fileName as NSString).pathExtension.lowercased()
        if ext.isEmpty { ext = "mp3" }
        let base = Self.safeName(audio.artist.isEmpty ? audio.title : "\(audio.artist) - \(audio.title)")
        var name = "\(base).\(ext)"
        var n = 1
        while FileManager.default.fileExists(atPath: Storage.musicDir.appendingPathComponent(name).path)
                || tracks.contains(where: { $0.fileName == name }) {
            n += 1
            name = "\(base) \(n).\(ext)"
        }
        let track = Track(title: audio.title, artist: audio.artist, fileName: name,
                          duration: audio.duration, sourceKey: audio.key)
        tracks.insert(track, at: 0)
        save()
        return track
    }

    /// La descarga terminó: se copia el archivo a su sitio.
    func completeDownload(_ track: Track, from source: URL) throws {
        if FileManager.default.fileExists(atPath: track.url.path) {
            try? FileManager.default.removeItem(at: track.url)
        }
        try FileManager.default.copyItem(at: source, to: track.url)
        save()
    }

    /// La descarga falló o se canceló: se quita la canción a medias.
    func removePlaceholder(_ track: Track) {
        tracks.removeAll { $0.id == track.id }
        save()
    }

    func contains(_ id: UUID) -> Bool { tracks.contains { $0.id == id } }

    /// Busca una canción ya existente (mismo título, artista y duración parecida).
    func existing(title: String, artist: String, duration: Double) -> Track? {
        tracks.first {
            $0.title.folded == title.folded
                && $0.artist.folded == artist.folded
                && abs($0.duration - duration) < 2.5
        }
    }

    /// Reserva un nombre de archivo libre en la carpeta de música.
    func freshMusicFile(base: String, ext: String) -> (name: String, url: URL) {
        let clean = Self.safeName(base)
        var name = "\(clean).\(ext)"
        var n = 1
        while FileManager.default.fileExists(atPath: Storage.musicDir.appendingPathComponent(name).path) {
            n += 1
            name = "\(clean) \(n).\(ext)"
        }
        return (name, Storage.musicDir.appendingPathComponent(name))
    }

    /// Registra un archivo que ya está dentro de la carpeta de música.
    func register(fileName: String, title: String, artist: String, duration: Double, cover: Data?,
                  album: String? = nil, year: Int? = nil) -> Track {
        var track = Track(title: title, artist: artist, fileName: fileName,
                          duration: duration, sourceKey: nil)
        if let album, !album.isEmpty {
            track.album = album
            track.year = year
            track.albumChecked = true
        }
        if let cover { try? cover.write(to: track.coverURL, options: .atomic) }
        tracks.insert(track, at: 0)
        save()
        return track
    }

    struct NewTrack {
        let fileName: String
        let title: String
        let artist: String
        let album: String?
        let year: Int?
        let duration: Double
        let cover: Data?
    }

    /// Registra muchas canciones de una sola vez (una sola actualización y un solo guardado).
    @discardableResult
    func registerBatch(_ items: [NewTrack]) -> [Track] {
        var added: [Track] = []
        for n in items {
            var t = Track(title: n.title, artist: n.artist, fileName: n.fileName,
                          duration: n.duration, sourceKey: nil)
            if let a = n.album, !a.isEmpty {
                t.album = a
                t.year = n.year
                t.albumChecked = true
            }
            if let c = n.cover { try? c.write(to: t.coverURL, options: .atomic) }
            added.append(t)
        }
        tracks.insert(contentsOf: added.reversed(), at: 0)
        save()
        return added
    }

    /// Cambia los datos de una canción (la edición manual manda sobre lo que se detecte solo).
    @discardableResult
    func update(_ id: UUID, title: String, artist: String, album: String?, year: Int?,
                customCover: Bool) -> Track? {
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return nil }
        tracks[i].title = title
        tracks[i].artist = artist
        tracks[i].album = (album?.isEmpty ?? true) ? nil : album
        tracks[i].year = year
        tracks[i].albumChecked = true
        if !(album?.isEmpty ?? true) { tracks[i].noAlbum = nil }
        if customCover { tracks[i].customCover = true }
        save()
        return tracks[i]
    }

    /// Recupera datos de una copia de seguridad: actualiza las canciones que ya están
    /// y añade las que tienen su archivo en la carpeta de música. Devuelve cuántas tocó.
    @discardableResult
    func restore(_ backup: [Track]) -> Int {
        var touched = 0
        for b in backup {
            if let i = tracks.firstIndex(where: { $0.fileName == b.fileName }) {
                tracks[i].title = b.title
                tracks[i].artist = b.artist
                tracks[i].album = b.album
                tracks[i].year = b.year
                if b.favorite != nil { tracks[i].favorite = b.favorite }
                touched += 1
            } else if FileManager.default.fileExists(atPath: b.url.path) {
                tracks.append(b)
                touched += 1
            }
        }
        save()
        return touched
    }

    func toggleFavorite(_ track: Track) {
        guard let i = tracks.firstIndex(where: { $0.id == track.id }) else { return }
        tracks[i].favorite = !tracks[i].isFavorite
        save()
    }

    /// Copia canciones de tu iPhone (app Archivos) a la biblioteca. Devuelve cuántas se añadieron.
    @discardableResult
    func importLocal(_ urls: [URL]) async -> Int {
        var added = 0
        for source in urls {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            let ext = source.pathExtension.isEmpty ? "mp3" : source.pathExtension.lowercased()
            let base = Self.safeName(source.deletingPathExtension().lastPathComponent)
            var name = "\(base).\(ext)"
            var n = 1
            while FileManager.default.fileExists(atPath: Storage.musicDir.appendingPathComponent(name).path) {
                n += 1
                name = "\(base) \(n).\(ext)"
            }
            let dest = Storage.musicDir.appendingPathComponent(name)
            do {
                try FileManager.default.copyItem(at: source, to: dest)
            } catch {
                continue
            }

            let asset = AVURLAsset(url: dest)
            let items = (try? await asset.load(.commonMetadata)) ?? []
            let title = await Self.text(.commonIdentifierTitle, in: items) ?? base
            let artist = await Self.text(.commonIdentifierArtist, in: items) ?? ""
            let seconds = ((try? await asset.load(.duration))?.seconds) ?? 0

            let duplicate = tracks.contains {
                $0.title == title && $0.artist == artist && abs($0.duration - seconds) < 1.5
            }
            if duplicate {
                try? FileManager.default.removeItem(at: dest)
                continue
            }

            let track = Track(title: title, artist: artist, fileName: name,
                              duration: seconds.isFinite ? seconds : 0, sourceKey: nil)
            tracks.insert(track, at: 0)
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    private static func text(_ id: AVMetadataIdentifier, in items: [AVMetadataItem]) async -> String? {
        guard let item = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: id).first,
              let value = try? await item.load(.stringValue) else { return nil }
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func remove(_ track: Track) {
        try? FileManager.default.removeItem(at: track.url)
        try? FileManager.default.removeItem(at: track.coverURL)
        try? FileManager.default.removeItem(at: Storage.lyricsDir.appendingPathComponent(track.id.uuidString + ".json"))
        tracks.removeAll { $0.id == track.id }
        save()
    }

    private static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = s.components(separatedBy: bad).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "Pista" : String(cleaned.prefix(80))
    }
}

// MARK: - Mensajes del bot

struct BotAudio: Equatable {
    let fileId: Int
    let key: String          // identificador único remoto, para evitar duplicados
    let title: String
    let artist: String
    let duration: Double
    let fileName: String
    var coverFileId: Int? = nil
}

struct BotButton: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let callbackData: Data?  // nil si es un botón que no soportamos (por ejemplo, un enlace)
    var inlineQuery: String? = nil   // botones que lanzan una búsqueda en línea del bot
}

extension BotMessage {
    /// Mensajes del bot que no sirven en la app: avisos de estado, contenido no compatible o anuncios.
    var isNoise: Bool {
        if audio != nil { return false }
        if isOutgoing { return true }   // lo que escribes tú
        let hasAction = buttons.flatMap { $0 }.contains { $0.callbackData != nil || $0.inlineQuery != nil }
        if hasAction { return false }
        let t = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if t.isEmpty { return true }
        if t.contains("contenido no compatible") { return true }
        for key in ["buscando", "descargando", "descarga finalizada", "descarga completada",
                    "enviando", "procesando"] where t.contains(key) {
            return true
        }
        return false
    }
}

struct BotMessage: Identifiable, Equatable {
    var id: Int64
    var isOutgoing: Bool
    var text: String
    var audio: BotAudio?
    var buttons: [[BotButton]]

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "flac", "ogg", "opus", "wav", "alac"]

    static func make(from m: Message) -> BotMessage {
        make(id: m.id, isOutgoing: m.isOutgoing, content: m.content, markup: m.replyMarkup)
    }

    static func make(id: Int64, isOutgoing: Bool, content: MessageContent, markup: ReplyMarkup?) -> BotMessage {
        var text = ""
        var audio: BotAudio?

        switch content {
        case .messageText(let t):
            text = t.text.text
        case .messageAudio(let a):
            text = a.caption.text
            let au = a.audio
            let fallback = ((au.fileName as NSString).deletingPathExtension)
            audio = BotAudio(
                fileId: au.audio.id,
                key: au.audio.remote.uniqueId,
                title: au.title.isEmpty ? (fallback.isEmpty ? "Sin título" : fallback) : au.title,
                artist: au.performer,
                duration: Double(au.duration),
                fileName: au.fileName,
                coverFileId: au.albumCoverThumbnail?.file.id
            )
        case .messageDocument(let d):
            text = d.caption.text
            let doc = d.document
            let ext = (doc.fileName as NSString).pathExtension.lowercased()
            if doc.mimeType.hasPrefix("audio/") || audioExtensions.contains(ext) {
                audio = BotAudio(
                    fileId: doc.document.id,
                    key: doc.document.remote.uniqueId,
                    title: (doc.fileName as NSString).deletingPathExtension,
                    artist: "",
                    duration: 0,
                    fileName: doc.fileName
                )
            }
        default:
            text = "(contenido no compatible con esta app)"
        }

        return BotMessage(id: id, isOutgoing: isOutgoing, text: text, audio: audio, buttons: buttons(from: markup))
    }

    static func buttons(from markup: ReplyMarkup?) -> [[BotButton]] {
        guard case .replyMarkupInlineKeyboard(let kb)? = markup else { return [] }
        return kb.rows.map { row in
            row.map { b -> BotButton in
                if case .inlineKeyboardButtonTypeCallback(let c) = b.type {
                    return BotButton(text: b.text, callbackData: c.data)
                }
                if case .inlineKeyboardButtonTypeSwitchInline(let s) = b.type {
                    return BotButton(text: b.text, callbackData: nil, inlineQuery: s.query)
                }
                return BotButton(text: b.text, callbackData: nil)
            }
        }
    }
}

enum AppError: LocalizedError {
    case notReady
    case noBot
    case incompleteDownload

    var errorDescription: String? {
        switch self {
        case .notReady: return "Telegram todavía no está listo."
        case .noBot: return "Primero configura el usuario del bot en Ajustes."
        case .incompleteDownload: return "La descarga no se completó. Inténtalo de nuevo."
        }
    }
}


// MARK: - Proveedores (bots)

@MainActor
final class ProviderStore: ObservableObject {
    @Published private(set) var usernames: [String]
    /// Nombres que tú les pones a los bots y canales (solo se ven en la app).
    @Published private(set) var aliases: [String: String] =
        UserDefaults.standard.dictionary(forKey: "providerAliases") as? [String: String] ?? [:]

    /// Identificador del proveedor integrado de YouTube (viene con la app y no se puede borrar).
    static let youtubeID = "__youtube__"

    /// Si el proveedor activo es YouTube en vez de un bot o canal de Telegram.
    @Published private(set) var youtubeOn: Bool = UserDefaults.standard.bool(forKey: "youtubeOn")

    func isYouTube(_ name: String) -> Bool { name == Self.youtubeID }

    func useYouTube() {
        youtubeOn = true
        UserDefaults.standard.set(true, forKey: "youtubeOn")
    }

    func useTelegram() {
        guard youtubeOn else { return }
        youtubeOn = false
        UserDefaults.standard.set(false, forKey: "youtubeOn")
    }

    /// El nombre que se muestra: el que le pusiste, o su @usuario.
    func label(_ name: String) -> String {
        if name == Self.youtubeID { return aliases[name] ?? "YouTube" }
        return aliases[name] ?? ("@" + name)
    }

    /// Cambia el orden de la lista (arrastrando).
    func move(from: IndexSet, to: Int) {
        usernames.move(fromOffsets: from, toOffset: to)
        persist()
    }

    /// Cambia el nombre que se muestra. Vacío = volver al @usuario.
    func rename(_ name: String, to newName: String) {
        let clean = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { aliases.removeValue(forKey: name) } else { aliases[name] = clean }
        UserDefaults.standard.set(aliases, forKey: "providerAliases")
    }

    init(activeBot: String) {
        var list = UserDefaults.standard.stringArray(forKey: "botProviders") ?? []
        let active = Self.clean(activeBot)
        if !active.isEmpty, !list.contains(active) { list.insert(active, at: 0) }
        if !list.contains(Self.youtubeID) { list.append(Self.youtubeID) }
        usernames = list
    }

    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://t.me/", "http://t.me/", "https://telegram.me/", "t.me/", "telegram.me/"]
        where s.lowercased().hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        // Un enlace a una publicación (canal/123) se queda solo con el canal.
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let q = s.firstIndex(of: "?") { s = String(s[..<q]) }
        return s.replacingOccurrences(of: "@", with: "")
    }

    func add(_ raw: String) -> String? {
        let name = Self.clean(raw)
        guard !name.isEmpty else { return nil }
        if !usernames.contains(name) { usernames.append(name) }
        persist()
        return name
    }

    func remove(_ name: String) {
        guard name != Self.youtubeID else { return }
        usernames.removeAll { $0 == name }
        aliases.removeValue(forKey: name)
        UserDefaults.standard.set(aliases, forKey: "providerAliases")
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(usernames, forKey: "botProviders")
    }
}
