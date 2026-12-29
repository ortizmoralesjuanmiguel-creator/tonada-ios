import Foundation
import TDLibKit
import UIKit

@MainActor
final class TelegramService: ObservableObject {
    enum AuthStep: Equatable {
        case starting
        case missingKeys
        case phone
        case code
        case password
        case ready
        case unsupported(String)
    }

    struct Profile: Equatable {
        let id: Int64
        let name: String
        let photo: Data?
    }

    @Published var me: Profile? = TelegramService.cachedProfile()
    @Published var auth: AuthStep = .starting
    @Published var errorText: String?
    @Published var messages: [BotMessage] = []
    @Published var downloading: Set<Int> = []
    @Published var botUsername: String
    /// Nombres de los proveedores que resultaron ser canales (no bots).
    @Published private(set) var channelNames: Set<String> =
        Set(UserDefaults.standard.stringArray(forKey: "channelProviders") ?? [])
    /// Nombre del proveedor al que ya estamos conectados (vacío mientras se conecta).
    @Published private(set) var connectedName = ""

    /// El proveedor activo es un canal: se muestran sus audios en vez del buscador.
    var activeIsChannel: Bool { channelNames.contains(ProviderStore.clean(botUsername)) }

    private func setChannel(_ name: String, _ isChannel: Bool) {
        if isChannel { channelNames.insert(name) } else { channelNames.remove(name) }
        UserDefaults.standard.set(Array(channelNames), forKey: "channelProviders")
    }

    private var manager: TDLibClientManager?
    private var client: TDLibClient?
    private var botChatId: Int64?
    private var botUserId: Int64?
    private var sentResults: [Int64: BotMessage] = [:]
    private var sendWaiters: [Int64: CheckedContinuation<BotMessage?, Never>] = [:]

    init() {
        botUsername = UserDefaults.standard.string(forKey: "botUsername") ?? ""
    }

    // MARK: - Arranque

    func start() {
        guard client == nil else { return }

        let idString = Bundle.main.object(forInfoDictionaryKey: "TGApiID") as? String ?? ""
        let hash = Bundle.main.object(forInfoDictionaryKey: "TGApiHash") as? String ?? ""
        guard let apiId = Int(idString), apiId > 0, !hash.isEmpty else {
            auth = .missingKeys
            return
        }

        let mgr = TDLibClientManager()
        manager = mgr
        client = mgr.createClient(updateHandler: Self.makeHandler(for: self))
    }

    /// El manejador se crea fuera del actor porque TDLib lo llama desde otro hilo.
    nonisolated private static func makeHandler(for service: TelegramService) -> (Data, TDLibClient) -> Void {
        return { [weak service] data, client in
            guard let update = try? client.decoder.decode(Update.self, from: data) else { return }
            Task { @MainActor in
                service?.handle(update)
            }
        }
    }

    // MARK: - Updates

    private func handle(_ update: Update) {
        switch update {
        case .updateAuthorizationState(let u):
            handleAuth(u.authorizationState)

        case .updateNewMessage(let u):
            guard u.message.chatId == botChatId else { return }
            let msg = BotMessage.make(from: u.message)
            if let i = messages.firstIndex(where: { $0.id == msg.id }) {
                messages[i] = msg
            } else {
                messages.append(msg)
            }

        case .updateMessageSendSucceeded(let u):
            guard u.message.chatId == botChatId else { return }
            let made = BotMessage.make(from: u.message)
            if let i = messages.firstIndex(where: { $0.id == u.oldMessageId }) {
                messages[i] = made
            }
            if let waiter = sendWaiters.removeValue(forKey: u.oldMessageId) {
                waiter.resume(returning: made)
            } else {
                sentResults[u.oldMessageId] = made
            }

        case .updateMessageContent(let u):
            guard u.chatId == botChatId,
                  let i = messages.firstIndex(where: { $0.id == u.messageId }) else { return }
            let old = messages[i]
            var new = BotMessage.make(id: old.id, isOutgoing: old.isOutgoing,
                                      content: u.newContent, markup: nil)
            new.buttons = old.buttons
            messages[i] = new

        case .updateMessageEdited(let u):
            guard u.chatId == botChatId,
                  let i = messages.firstIndex(where: { $0.id == u.messageId }) else { return }
            messages[i].buttons = BotMessage.buttons(from: u.replyMarkup)

        default:
            break
        }
    }

    private func handleAuth(_ state: AuthorizationState) {
        switch state {
        case .authorizationStateWaitTdlibParameters:
            sendParameters()
        case .authorizationStateWaitPhoneNumber:
            auth = .phone
        case .authorizationStateWaitCode:
            auth = .code
        case .authorizationStateWaitPassword:
            auth = .password
        case .authorizationStateReady:
            auth = .ready
            Task { await loadMe() }
            Task { await connectBot() }
        case .authorizationStateWaitEmailAddress, .authorizationStateWaitEmailCode:
            auth = .unsupported("Telegram pide verificar un correo electrónico. Esta versión no lo soporta todavía.")
        case .authorizationStateWaitRegistration:
            auth = .unsupported("Esta cuenta no está registrada en Telegram. Regístrala primero con la app oficial.")
        case .authorizationStateWaitOtherDeviceConfirmation:
            auth = .unsupported("Telegram pide confirmar desde otro dispositivo. Esta versión no lo soporta todavía.")
        case .authorizationStateLoggingOut, .authorizationStateClosing, .authorizationStateClosed:
            break
        default:
            break
        }
    }

    private func sendParameters() {
        let idString = Bundle.main.object(forInfoDictionaryKey: "TGApiID") as? String ?? ""
        let hash = Bundle.main.object(forInfoDictionaryKey: "TGApiHash") as? String ?? ""
        let apiId = Int(idString) ?? 0

        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("tdlib", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        run { client in
            try await client.setTdlibParameters(
                apiHash: hash,
                apiId: apiId,
                applicationVersion: "1.0",
                databaseDirectory: base.path,
                databaseEncryptionKey: Data(),
                deviceModel: "iPhone",
                filesDirectory: base.appendingPathComponent("files").path,
                systemLanguageCode: "es",
                systemVersion: "",
                useChatInfoDatabase: true,
                useFileDatabase: true,
                useMessageDatabase: true,
                useSecretChats: false,
                useTestDc: false
            )
        }
    }

    // MARK: - Acciones de cuenta

    func submitPhone(_ phone: String) {
        let p = phone.trimmingCharacters(in: .whitespaces)
        run { client in
            _ = try await client.setAuthenticationPhoneNumber(phoneNumber: p, settings: nil)
        }
    }

    func submitCode(_ code: String) {
        let c = code.trimmingCharacters(in: .whitespaces)
        run { client in
            _ = try await client.checkAuthenticationCode(code: c)
        }
    }

    func submitPassword(_ password: String) {
        run { client in
            _ = try await client.checkAuthenticationPassword(password: password)
        }
    }

    func logOut() {
        messages = []
        botChatId = nil
        botUserId = nil
        me = nil
        for k in ["tgUserId", "tgUserName", "tgUserPhoto"] { UserDefaults.standard.removeObject(forKey: k) }
        run { client in
            _ = try await client.logOut()
        }
    }

    // MARK: - Bot

    func setBot(_ username: String) {
        botUsername = username
        UserDefaults.standard.set(username, forKey: "botUsername")
        Task { await connectBot() }
    }

    private static func cachedProfile() -> Profile? {
        let d = UserDefaults.standard
        let id = Int64(d.integer(forKey: "tgUserId"))
        guard id != 0, let name = d.string(forKey: "tgUserName") else { return nil }
        return Profile(id: id, name: name, photo: d.data(forKey: "tgUserPhoto"))
    }

    /// Nombre, número de usuario y foto de la cuenta de Telegram iniciada.
    func loadMe() async {
        guard let client, let user = try? await client.getMe() else { return }
        let name = [user.firstName, user.lastName].filter { !$0.isEmpty }.joined(separator: " ")
        var photo: Data? = me?.photo
        if let big = user.profilePhoto?.big {
            var path = big.local.isDownloadingCompleted ? big.local.path : ""
            if path.isEmpty,
               let done = try? await client.downloadFile(
                fileId: big.id, limit: 0, offset: 0, priority: 16, synchronous: true),
               done.local.isDownloadingCompleted {
                path = done.local.path
            }
            if !path.isEmpty, let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                photo = data
            }
        }
        let d = UserDefaults.standard
        d.set(user.id, forKey: "tgUserId")
        d.set(name, forKey: "tgUserName")
        d.set(photo, forKey: "tgUserPhoto")
        me = Profile(id: user.id, name: name, photo: photo)
    }

    func connectBot() async {
        guard auth == .ready, let client else { return }
        let name = ProviderStore.clean(botUsername)
        guard !name.isEmpty else { return }
        connectedName = ""

        do {
            let chat = try await client.searchPublicChat(username: name)
            botChatId = chat.id
            var isChannel = true
            if case .chatTypePrivate(let p) = chat.type {
                botUserId = p.userId
                isChannel = false
            } else {
                botUserId = chat.id
                if case .chatTypeSecret = chat.type { isChannel = false }
            }
            setChannel(name, isChannel)
            _ = try await client.openChat(chatId: chat.id)
            if isChannel {
                messages = []
            } else {
                let history = try await client.getChatHistory(
                    chatId: chat.id, fromMessageId: 0, limit: 30, offset: 0, onlyLocal: false
                )
                messages = (history.messages ?? []).reversed().map { BotMessage.make(from: $0) }
            }
            // Solo si el usuario no cambió de proveedor mientras tanto.
            if ProviderStore.clean(botUsername) == name { connectedName = name }
        } catch {
            errorText = "No pude abrir @\(name): \(Self.describe(error))"
        }
    }

    func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        guard let chatId = botChatId else {
            errorText = AppError.noBot.localizedDescription
            return
        }
        run { client in
            let content = InputMessageContent.inputMessageText(
                InputMessageText(clearDraft: true, linkPreviewOptions: nil,
                                 text: FormattedText(entities: [], text: t))
            )
            _ = try await client.sendMessage(
                chatId: chatId, inputMessageContent: content,
                options: nil, replyMarkup: nil, replyTo: nil, topicId: nil
            )
        }
    }

    func press(_ button: BotButton, in message: BotMessage) {
        guard let data = button.callbackData, let chatId = botChatId else { return }
        run { client in
            _ = try await client.getCallbackQueryAnswer(
                chatId: chatId,
                messageId: message.id,
                payload: .callbackQueryPayloadData(CallbackQueryPayloadData(data: data))
            )
        }
    }

    // MARK: - Búsqueda en línea (la que usan los botones "Buscar por…")

    struct InlineItem: Identifiable, Hashable {
        let id: String            // identificador del resultado
        let queryId: Int64
        let title: String
        let subtitle: String
        let duration: Double
        let thumbFileId: Int?
        let isAudio: Bool
    }

    struct InlinePage {
        var items: [InlineItem]
        var nextOffset: String
    }

    /// Envía el texto al bot y espera su respuesta con los botones de búsqueda.
    /// Devuelve el texto de cada botón con su consulta en línea.
    func startSearch(_ text: String) async -> [(title: String, query: String)] {
        guard let client, let chatId = botChatId else {
            errorText = AppError.noBot.localizedDescription
            return []
        }
        let startIndex = messages.count
        do {
            let content = InputMessageContent.inputMessageText(
                InputMessageText(clearDraft: true, linkPreviewOptions: nil,
                                 text: FormattedText(entities: [], text: text))
            )
            _ = try await client.sendMessage(
                chatId: chatId, inputMessageContent: content,
                options: nil, replyMarkup: nil, replyTo: nil, topicId: nil
            )
        } catch {
            errorText = Self.describe(error)
            return []
        }
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if messages.count > startIndex {
                for m in messages[startIndex...] where !m.isOutgoing {
                    let found = m.buttons.flatMap { $0 }.compactMap { b -> (title: String, query: String)? in
                        guard let q = b.inlineQuery else { return nil }
                        return (b.text, q)
                    }
                    if !found.isEmpty { return found }
                }
            }
        }
        return []
    }

    func inlineResults(query: String, offset: String) async -> InlinePage? {
        guard let client, let chatId = botChatId, let userId = botUserId else { return nil }
        do {
            let r = try await client.getInlineQueryResults(
                botUserId: userId, chatId: chatId, offset: offset, query: query, userLocation: nil
            )
            let qid = r.inlineQueryId.rawValue
            let items: [InlineItem] = r.results.compactMap { res in
                switch res {
                case .inlineQueryResultAudio(let a):
                    let name = (a.audio.fileName as NSString).deletingPathExtension
                    return InlineItem(
                        id: a.id, queryId: qid,
                        title: a.audio.title.isEmpty ? (name.isEmpty ? "Sin título" : name) : a.audio.title,
                        subtitle: a.audio.performer, duration: Double(a.audio.duration),
                        thumbFileId: a.audio.albumCoverThumbnail?.file.id, isAudio: true)
                case .inlineQueryResultArticle(let a):
                    return InlineItem(id: a.id, queryId: qid, title: a.title, subtitle: a.description,
                                      duration: 0, thumbFileId: a.thumbnail?.file.id, isAudio: false)
                case .inlineQueryResultDocument(let d):
                    return InlineItem(id: d.id, queryId: qid, title: d.title, subtitle: d.description,
                                      duration: 0, thumbFileId: d.document.thumbnail?.file.id, isAudio: false)
                default:
                    return nil
                }
            }
            return InlinePage(items: items, nextOffset: r.nextOffset)
        } catch {
            errorText = Self.describe(error)
            return nil
        }
    }

    /// Envía el resultado elegido al chat del bot y devuelve el mensaje ya enviado.
    func sendInline(_ item: InlineItem) async -> BotMessage? {
        guard let client, let chatId = botChatId else { return nil }
        do {
            let sent = try await client.sendInlineQueryResultMessage(
                chatId: chatId, hideViaBot: false, options: nil,
                queryId: TdInt64(item.queryId), replyTo: nil, resultId: item.id, topicId: nil
            )
            if let done = sentResults.removeValue(forKey: sent.id) { return done }
            let id = sent.id
            Task {
                try? await Task.sleep(nanoseconds: 40_000_000_000)
                if let w = self.sendWaiters.removeValue(forKey: id) { w.resume(returning: nil) }
            }
            return await withCheckedContinuation { (c: CheckedContinuation<BotMessage?, Never>) in
                sendWaiters[id] = c
            }
        } catch {
            errorText = Self.describe(error)
            return nil
        }
    }

    /// Miniatura pequeña de un resultado.
    func thumbnail(fileId: Int) async -> UIImage? {
        if let hit = thumbCache.object(forKey: NSNumber(value: fileId)) { return hit }
        guard let client else { return nil }
        guard let file = try? await client.downloadFile(
            fileId: fileId, limit: 0, offset: 0, priority: 8, synchronous: true
        ), file.local.isDownloadingCompleted, !file.local.path.isEmpty,
              let data = try? Data(contentsOf: URL(fileURLWithPath: file.local.path)),
              let img = ArtworkCache.downsample(data, maxPixel: 240) else { return nil }
        thumbCache.setObject(img, forKey: NSNumber(value: fileId))
        return img
    }

    private let thumbCache = NSCache<NSNumber, UIImage>()

    // MARK: - Canales

    struct ChannelItem: Identifiable, Equatable {
        let id: Int64
        let audio: BotAudio
        let caption: String
    }

    /// Una página de audios de un canal (de los más nuevos a los más viejos).
    /// `next` es desde dónde pedir la siguiente; 0 significa que ya no hay más.
    func channelPage(from: Int64, documents: Bool) async -> (items: [ChannelItem], next: Int64)? {
        guard let client, let chatId = botChatId else { return nil }
        do {
            let found = try await client.searchChatMessages(
                chatId: chatId,
                filter: documents ? .searchMessagesFilterDocument : .searchMessagesFilterAudio,
                fromMessageId: from,
                limit: 50,
                offset: 0,
                query: "",
                senderId: nil,
                topicId: nil
            )
            let items = found.messages.compactMap { m -> ChannelItem? in
                let bm = BotMessage.make(from: m)
                guard let audio = bm.audio else { return nil }
                return ChannelItem(id: m.id, audio: audio, caption: bm.text)
            }
            return (items, found.nextFromMessageId)
        } catch {
            errorText = "No pude leer el canal: \(Self.describe(error))"
            return nil
        }
    }

    /// Una página de audios de TODOS tus chats (para importarlos a la biblioteca).
    /// `next` vacío significa que ya no hay más.
    func audioPage(documents: Bool, offset: String) async -> (audios: [BotAudio], next: String)? {
        guard let client else { return nil }
        do {
            let found = try await client.searchMessages(
                chatList: .chatListMain,
                chatTypeFilter: nil,
                filter: documents ? .searchMessagesFilterDocument : .searchMessagesFilterAudio,
                limit: 100,
                maxDate: 0,
                minDate: 0,
                offset: offset,
                query: ""
            )
            let audios = found.messages.compactMap { BotMessage.make(from: $0).audio }
            return (audios, found.nextOffset)
        } catch {
            return nil
        }
    }

    // MARK: - Descargas

    func download(_ audio: BotAudio) async throws -> URL {
        guard let client else { throw AppError.notReady }
        downloading.insert(audio.fileId)
        defer { downloading.remove(audio.fileId) }

        let file = try await client.downloadFile(
            fileId: audio.fileId, limit: 0, offset: 0, priority: 16, synchronous: true
        )
        guard file.local.isDownloadingCompleted, !file.local.path.isEmpty else {
            throw AppError.incompleteDownload
        }
        return URL(fileURLWithPath: file.local.path)
    }

    /// Añade la canción a la biblioteca ya mismo y empieza a descargarla en segundo plano.
    /// Se puede reproducir mientras se descarga.
    func startTrack(_ audio: BotAudio, library: LibraryStore) -> Track {
        if let existing = library.track(forKey: audio.key) { return existing }
        let track = library.addPlaceholder(audio: audio)
        if NetworkMonitor.shared.online {
            ToastCenter.show("Se añadió «\(track.title)» a la biblioteca")
        } else {
            ToastCenter.show("«\(track.title)» se descargará cuando vuelva la conexión")
        }
        Task {
            do {
                try await runDownload(track, audio: audio, library: library)
            } catch {
                errorText = TelegramService.describe(error)
            }
        }
        return track
    }

    /// Igual que `startTrack`, pero espera a que la descarga termine.
    func fetchTrack(_ audio: BotAudio, library: LibraryStore) async throws -> Track {
        if let existing = library.track(forKey: audio.key) { return existing }
        let track = library.addPlaceholder(audio: audio)
        try await runDownload(track, audio: audio, library: library)
        return track
    }

    private func runDownload(_ track: Track, audio: BotAudio, library: LibraryStore) async throws {
        guard let client else {
            library.removePlaceholder(track)
            throw AppError.notReady
        }
        let center = DownloadCenter.shared
        var ext = (audio.fileName as NSString).pathExtension.lowercased()
        if ext.isEmpty { ext = "mp3" }
        downloading.insert(audio.fileId)
        defer { downloading.remove(audio.fileId) }

        do {
            var file = try await client.getFile(fileId: audio.fileId)
            let state = center.begin(track.id, total: Int(max(file.size, file.expectedSize)), ext: ext, fileId: audio.fileId)
            center.boost = { [weak self] id in self?.boost(fileId: id) }
            _ = try await client.downloadFile(
                fileId: audio.fileId, limit: 0, offset: 0, priority: 16, synchronous: false
            )
            // La carátula que Telegram adjunta, para que se vea mientras baja.
            if let cover = await downloadCover(audio) {
                ArtworkCache.shared.saveCover(from: cover, for: track)
            }

            var idle = 0
            var retries = 0
            var lastSize: Int64 = -1
            var lastChange = Date()
            while true {
                if !library.contains(track.id) {
                    // La quitaron de la biblioteca mientras bajaba: se cancela.
                    _ = try? await client.cancelDownloadFile(fileId: audio.fileId, onlyIfPending: false)
                    center.end(track.id)
                    return
                }
                // Sin internet no se cuenta como fallo: se espera y se sigue cuando vuelva.
                if !NetworkMonitor.shared.online {
                    idle = 0
                    lastChange = Date()
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    continue
                }
                file = try await client.getFile(fileId: audio.fileId)
                let total = max(file.size, file.expectedSize)
                state.update(path: file.local.path, prefix: Int(file.local.downloadedPrefixSize), total: Int(total))
                center.setProgress(track.id, total > 0 ? Double(file.local.downloadedSize) / Double(total) : 0)
                if file.local.isDownloadingCompleted, !file.local.path.isEmpty { break }

                if file.local.downloadedSize != lastSize {
                    lastSize = file.local.downloadedSize
                    lastChange = Date()
                }
                if file.local.isDownloadingActive { idle = 0 } else { idle += 1 }

                // Descarga cortada (parada o sin avanzar 20 s): se reintenta desde donde iba.
                if idle > 6 || Date().timeIntervalSince(lastChange) > 20 {
                    retries += 1
                    if retries > 5 { throw AppError.incompleteDownload }
                    idle = 0
                    lastChange = Date()
                    let priority = center.boosted.contains(track.id) ? 32 : 16
                    _ = try? await client.downloadFile(
                        fileId: audio.fileId, limit: 0, offset: 0, priority: priority, synchronous: false
                    )
                    try await Task.sleep(nanoseconds: UInt64(retries) * 1_000_000_000)
                    continue
                }
                try await Task.sleep(nanoseconds: 350_000_000)
            }

            try library.completeDownload(track, from: URL(fileURLWithPath: file.local.path))
            state.finish(finalPath: track.url.path)
            center.end(track.id)
            discardCache(audio)
            ArtworkCache.shared.refresh(track)
        } catch {
            center.end(track.id)
            library.removePlaceholder(track)
            throw error
        }
    }

    /// Sube la prioridad de un archivo que se está descargando (el máximo es 32).
    func boost(fileId: Int) {
        run { client in
            _ = try await client.downloadFile(fileId: fileId, limit: 0, offset: 0, priority: 32, synchronous: false)
        }
    }

    /// Descarga la miniatura de la carátula que Telegram adjunta al audio (si existe).
    func downloadCover(_ audio: BotAudio) async -> URL? {
        guard let client, let id = audio.coverFileId else { return nil }
        guard let file = try? await client.downloadFile(
            fileId: id, limit: 0, offset: 0, priority: 16, synchronous: true
        ), file.local.isDownloadingCompleted, !file.local.path.isEmpty else { return nil }
        return URL(fileURLWithPath: file.local.path)
    }

    /// Borra la copia temporal de TDLib para no ocupar el doble de espacio.
    func discardCache(_ audio: BotAudio) {
        let id = audio.fileId
        run { client in
            _ = try await client.deleteFile(fileId: id)
        }
    }

    // MARK: - Utilidades

    private func run(_ work: @escaping (TDLibClient) async throws -> Void) {
        guard let client else { return }
        Task {
            do {
                try await work(client)
            } catch {
                errorText = Self.describe(error)
            }
        }
    }

    static func describe(_ error: Swift.Error) -> String {
        if let e = error as? TDLibKit.Error { return e.message }
        return error.localizedDescription
    }
}
