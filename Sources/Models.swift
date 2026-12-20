import Foundation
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

    var url: URL { Storage.musicDir.appendingPathComponent(fileName) }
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

    func remove(_ track: Track) {
        try? FileManager.default.removeItem(at: track.url)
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
}

struct BotButton: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let callbackData: Data?  // nil si es un botón que no soportamos (por ejemplo, un enlace)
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
                fileName: au.fileName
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
