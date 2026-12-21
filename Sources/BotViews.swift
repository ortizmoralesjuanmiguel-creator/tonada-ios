import SwiftUI

// MARK: - Pestaña Buscar

struct BotTab: View {
    @EnvironmentObject var telegram: TelegramService

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                switch telegram.auth {
                case .ready:
                    SearchView()
                case .starting:
                    ProgressView("Conectando con Telegram…")
                        .tint(.white)
                        .foregroundStyle(.white)
                case .missingKeys:
                    InfoMessage(
                        icon: "key.slash",
                        text: "Faltan las claves de Telegram (API ID y API Hash). Añádelas como secretos en GitHub y vuelve a compilar la app."
                    )
                case .unsupported(let message):
                    InfoMessage(icon: "exclamationmark.triangle", text: message)
                case .phone, .code, .password:
                    LoginView()
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
    }
}

struct InfoMessage: View {
    let icon: String
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(accent)
            Text(text)
                .font(.inter(17))
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 32)
        }
    }
}

struct PrimaryButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.inter(18, .bold)).tracking(-0.3)
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background(accent.opacity(enabled ? 1 : 0.4), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// MARK: - Inicio de sesión

struct LoginView: View {
    @EnvironmentObject var telegram: TelegramService
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                switch telegram.auth {
                case .phone:
                    ScreenTitle(text: "Entra con tu número").padding(.top, 30)
                    Text("Escribe tu número con el código de país (por ejemplo +53, +52 o +1). Telegram te enviará un código a tu app de Telegram.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText).lineSpacing(4)
                    FieldBox {
                        TextField("", text: $phone,
                                  prompt: Text("+1 555 000 0000").foregroundColor(Palette.secondaryText))
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                    }
                    PrimaryButton(title: "Enviar código",
                                  enabled: !phone.trimmingCharacters(in: .whitespaces).isEmpty) {
                        telegram.submitPhone(phone)
                    }
                case .code:
                    ScreenTitle(text: "Código de verificación").padding(.top, 30)
                    Text("Revisa tu app de Telegram: te enviamos un código.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    FieldBox {
                        TextField("", text: $code,
                                  prompt: Text("12345").foregroundColor(Palette.secondaryText))
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)
                    }
                    PrimaryButton(title: "Verificar",
                                  enabled: !code.trimmingCharacters(in: .whitespaces).isEmpty) {
                        telegram.submitCode(code)
                    }
                case .password:
                    ScreenTitle(text: "Verificación en dos pasos").padding(.top, 30)
                    Text("Escribe la contraseña de tu cuenta de Telegram para terminar.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    FieldBox {
                        SecureField("", text: $password,
                                    prompt: Text("Contraseña").foregroundColor(Palette.secondaryText))
                    }
                    PrimaryButton(title: "Entrar", enabled: !password.isEmpty) {
                        telegram.submitPassword(password)
                    }
                default:
                    EmptyView()
                }
            }
            .padding(.horizontal, 24)
        }
    }
}

// MARK: - Buscar con el bot

struct SearchView: View {
    @EnvironmentObject var telegram: TelegramService
    @State private var query = ""

    private var hasBot: Bool {
        !ProviderStore.clean(telegram.botUsername).isEmpty
    }

    /// Solo se muestra la conversación desde tu última búsqueda, como una página de resultados.
    private var thread: [BotMessage] {
        guard let i = telegram.messages.lastIndex(where: { $0.isOutgoing }) else { return [] }
        return Array(telegram.messages[i...])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenTitle(text: "Buscar").padding(.top, 14)

                FieldBox {
                    HStack(spacing: 10) {
                        TextField("", text: $query,
                                  prompt: Text("Canción, artista o /start…").foregroundColor(Palette.secondaryText))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(sendQuery)
                        if !query.isEmpty {
                            Button(action: sendQuery) {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 30))
                                    .foregroundStyle(accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                NavigationLink {
                    ProvidersView()
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "cloud")
                        Text(hasBot ? "@" + ProviderStore.clean(telegram.botUsername) : "Elegir proveedor")
                            .lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                    }
                    .font(.inter(16, .semibold)).tracking(-0.3)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18).frame(height: 46)
                    .background(Palette.field, in: Capsule())
                }
                .buttonStyle(.plain)

                if !hasBot {
                    HintCard(
                        title: "Elige un proveedor",
                        text: "Añade el usuario del bot de Telegram con el que quieres buscar música. Antes, ábrelo una vez en Telegram y pulsa Start si hace falta."
                    )
                } else if thread.isEmpty {
                    HintCard(
                        title: "Encuentra tu música",
                        text: "Escribe el nombre de una canción o artista. Las respuestas de tu bot aparecerán aquí y podrás reproducirlas o guardarlas en tu biblioteca."
                    )
                } else {
                    ForEach(thread) { msg in
                        MessageCard(message: msg)
                    }
                }

                BottomSpacer()
            }
            .padding(.horizontal, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func sendQuery() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        telegram.send(q)
    }
}

struct HintCard: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.inter(26, .bold)).tracking(-0.8).foregroundStyle(.white)
            Text(text)
                .font(.inter(17)).foregroundStyle(Palette.secondaryText).lineSpacing(4)
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }
}

// MARK: - Mensajes del bot

struct MessageCard: View {
    @EnvironmentObject var telegram: TelegramService
    let message: BotMessage

    var body: some View {
        if message.isOutgoing {
            Text("Buscando «\(message.text)»")
                .font(.inter(15, .medium))
                .foregroundStyle(Palette.secondaryText)
                .padding(.top, 4)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.inter(16))
                        .foregroundStyle(.white)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                }

                if let audio = message.audio {
                    AudioCard(audio: audio)
                }

                ForEach(Array(message.buttons.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(row) { button in
                            Button {
                                telegram.press(button, in: message)
                            } label: {
                                Text(button.text)
                                    .font(.inter(15, .semibold))
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 8)
                                    .background(Palette.chip, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(button.callbackData == nil)
                            .opacity(button.callbackData == nil ? 0.45 : 1)
                        }
                    }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }
}

struct AudioCard: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let audio: BotAudio

    var body: some View {
        let saved = library.contains(key: audio.key)
        let busy = telegram.downloading.contains(audio.fileId)

        HStack(spacing: 14) {
            ArtworkPlaceholder(size: 58, seed: audio.title)
            VStack(alignment: .leading, spacing: 4) {
                Text(audio.title)
                    .font(.inter(17, .semibold)).tracking(-0.4)
                    .foregroundStyle(.white).lineLimit(2)
                if !audio.artist.isEmpty {
                    Text(audio.artist)
                        .font(.inter(15, .medium))
                        .foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                if saved {
                    Text("En tu biblioteca")
                        .font(.inter(13, .semibold)).foregroundStyle(accent)
                } else if busy {
                    Text("Descargando…")
                        .font(.inter(13, .semibold)).foregroundStyle(accent)
                }
            }
            Spacer(minLength: 0)

            Button { fetch(play: true) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 46, height: 46)
                    .background(Color.white, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(busy)

            Button { fetch(play: false) } label: {
                Group {
                    if busy {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: saved ? "checkmark" : "arrow.down")
                            .font(.system(size: 18, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Palette.chip, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(busy || saved)
        }
    }

    private func fetch(play: Bool) {
        Task {
            do {
                let track: Track
                if let existing = library.track(forKey: audio.key) {
                    track = existing
                } else {
                    let url = try await telegram.download(audio)
                    track = try library.importFile(at: url, audio: audio)
                    telegram.discardCache(audio)
                    if let cover = await telegram.downloadCover(audio) {
                        ArtworkCache.shared.saveCover(from: cover, for: track)
                    }
                }
                if play { player.play(track, in: library.tracks) }
            } catch {
                telegram.errorText = TelegramService.describe(error)
            }
        }
    }
}

// MARK: - Proveedores (bots)

struct ProvidersView: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var providers: ProviderStore
    @State private var field = ""

    private var active: String { ProviderStore.clean(telegram.botUsername) }

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Proveedores de música")
                        .font(.inter(36, .bold)).tracking(-1.4)
                        .foregroundStyle(.white)
                        .padding(.top, 6)
                    Text("Cambia de proveedor manualmente si el actual deja de responder o da error.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText).lineSpacing(3)

                    Text("Proveedor activo")
                        .font(.inter(20, .bold)).tracking(-0.5).foregroundStyle(.white)
                        .padding(.top, 8)

                    if providers.usernames.isEmpty {
                        Text("Todavía no has añadido ningún bot.")
                            .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                    }

                    ForEach(providers.usernames, id: \.self) { name in
                        providerRow(name)
                    }

                    Text("Añadir proveedor")
                        .font(.inter(20, .bold)).tracking(-0.5).foregroundStyle(.white)
                        .padding(.top, 14)

                    HStack(spacing: 12) {
                        FieldBox {
                            TextField("", text: $field,
                                      prompt: Text("Usuario del bot (ej. musicbot)").foregroundColor(Palette.secondaryText))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.done)
                                .onSubmit(addProvider)
                        }
                        Button(action: addProvider) {
                            Image(systemName: "plus")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 58, height: 58)
                                .background(Palette.field, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Text("Antes de usar un bot nuevo, ábrelo una vez en Telegram y pulsa Start si hace falta.")
                        .font(.inter(14)).foregroundStyle(Palette.secondaryText)

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
    }

    private func providerRow(_ name: String) -> some View {
        let isActive = name == active
        return HStack(spacing: 16) {
            Button { telegram.setBot(name) } label: {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().fill(isActive ? Color.white : Palette.chip)
                        Image(systemName: isActive ? "checkmark" : "cloud")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(isActive ? Color.black : Color.white)
                    }
                    .frame(width: 62, height: 62)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("@" + name)
                            .font(.inter(20, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text(isActive ? "Activo" : "Toca para usar")
                            .font(.inter(15, .medium))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                providers.remove(name)
                if isActive { telegram.setBot(providers.usernames.first ?? "") }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 18))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .background(isActive ? Color.white.opacity(0.12) : Palette.field,
                    in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func addProvider() {
        if let name = providers.add(field) {
            telegram.setBot(name)
            field = ""
        }
    }
}
