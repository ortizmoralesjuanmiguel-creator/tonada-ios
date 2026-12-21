import Foundation
import TDLibKit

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

    @Published var auth: AuthStep = .starting
    @Published var errorText: String?
    @Published var messages: [BotMessage] = []
    @Published var downloading: Set<Int> = []
    @Published var botUsername: String

    private var manager: TDLibClientManager?
    private var client: TDLibClient?
    private var botChatId: Int64?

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
            if let i = messages.firstIndex(where: { $0.id == u.oldMessageId }) {
                messages[i] = BotMessage.make(from: u.message)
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

    func connectBot() async {
        guard auth == .ready, let client else { return }
        let name = botUsername
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: "https://t.me/", with: "")
        guard !name.isEmpty else { return }

        do {
            let chat = try await client.searchPublicChat(username: name)
            botChatId = chat.id
            _ = try await client.openChat(chatId: chat.id)
            let history = try await client.getChatHistory(
                chatId: chat.id, fromMessageId: 0, limit: 30, offset: 0, onlyLocal: false
            )
            messages = (history.messages ?? []).reversed().map { BotMessage.make(from: $0) }
        } catch {
            errorText = "No pude abrir el bot @\(name): \(Self.describe(error))"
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
