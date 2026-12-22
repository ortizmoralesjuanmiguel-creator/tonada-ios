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

    /// Busca una canción ya existente (mismo título, artista y duración parecida).
    func existing(title: String, artist: String, duration: Double) -> Track? {
        tracks.first {
            $0.title.lowercased() == title.lowercased()
                && $0.artist.lowercased() == artist.lowercased()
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
    func register(fileName: String, title: String, artist: String, duration: Double, cover: Data?) -> Track {
        let track = Track(title: title, artist: artist, fileName: fileName,
                          duration: duration, sourceKey: nil)
        if let cover { try? cover.write(to: track.coverURL, options: .atomic) }
        tracks.insert(track, at: 0)
        save()
        return track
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

    init(activeBot: String) {
        var list = UserDefaults.standard.stringArray(forKey: "botProviders") ?? []
        let active = Self.clean(activeBot)
        if !active.isEmpty, !list.contains(active) { list.insert(active, at: 0) }
        usernames = list
    }

    static func clean(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://t.me/", with: "")
            .replacingOccurrences(of: "@", with: "")
    }

    func add(_ raw: String) -> String? {
        let name = Self.clean(raw)
        guard !name.isEmpty else { return nil }
        if !usernames.contains(name) { usernames.append(name) }
        persist()
        return name
    }

    func remove(_ name: String) {
        usernames.removeAll { $0 == name }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(usernames, forKey: "botProviders")
    }
}
