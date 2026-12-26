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
    @EnvironmentObject var themes: ThemeStore
    let icon: String
    let text: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(themes.theme.cardIconAccent)
            Text(text)
                .font(.inter(17))
                .multilineTextAlignment(.center)
                .foregroundStyle(Palette.secondaryText)
                .padding(.horizontal, 32)
        }
    }
}

struct PrimaryButton: View {
    @EnvironmentObject var themes: ThemeStore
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
                .background(themes.theme.bright.opacity(enabled ? 1 : 0.4), in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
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
    @EnvironmentObject var model: SearchModel
    let message: BotMessage

    var body: some View {
        if message.isOutgoing && message.audio == nil {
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
                                if let q = button.inlineQuery {
                                    Task { await model.runInline(q, telegram: telegram) }
                                } else {
                                    telegram.press(button, in: message)
                                }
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
                            .buttonStyle(PressScaleStyle())
                            .disabled(button.callbackData == nil && button.inlineQuery == nil)
                            .opacity(button.callbackData == nil && button.inlineQuery == nil ? 0.45 : 1)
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
    @EnvironmentObject var themes: ThemeStore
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
                        .font(.inter(13, .semibold)).foregroundStyle(themes.theme.accent)
                } else if busy {
                    Text("Descargando…")
                        .font(.inter(13, .semibold)).foregroundStyle(themes.theme.accent)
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
            .buttonStyle(PressScaleStyle())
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
            .buttonStyle(PressScaleStyle())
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
                    ToastCenter.show("Se añadió «\(track.title)» a la biblioteca")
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
    @Environment(\.dismiss) private var dismiss
    @State private var field = ""
    @State private var renaming: String?
    @State private var renameText = ""
    @State private var showOrder = false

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
                    Text("Puedes añadir bots de música o canales de Telegram. Con un canal verás todas sus canciones sin buscar nada.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText).lineSpacing(3)

                    HStack {
                        Text("Proveedor activo")
                            .font(.inter(20, .bold)).tracking(-0.5).foregroundStyle(.white)
                        Spacer()
                        if providers.usernames.count > 1 {
                            Button { showOrder = true } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.up.arrow.down")
                                    Text("Ordenar")
                                }
                                .font(.inter(15, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(height: 38)
                                .background(Palette.chip, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(.top, 8)

                    ForEach(providers.usernames, id: \.self) { name in
                        providerRow(name)
                    }

                    Text("Añadir bot o canal")
                        .font(.inter(20, .bold)).tracking(-0.5).foregroundStyle(.white)
                        .padding(.top, 14)

                    HStack(spacing: 12) {
                        FieldBox {
                            TextField("", text: $field,
                                      prompt: Text("Usuario del bot o canal (ej. @musica)").foregroundColor(Palette.secondaryText))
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
                        .buttonStyle(PressScaleStyle())
                    }

                    Text("Para un bot: ábrelo una vez en Telegram y pulsa Start. Para un canal: escribe su @usuario o pega su enlace (t.me/…). Solo funcionan canales públicos.")
                        .font(.inter(14)).foregroundStyle(Palette.secondaryText)

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showOrder) { ProviderOrderSheet().environmentObject(providers) }
        .alert("Cambiar nombre", isPresented: Binding(get: { renaming != nil },
                                                      set: { if !$0 { renaming = nil } })) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") {
                if let n = renaming { providers.rename(n, to: renameText) }
                renaming = nil
            }
            Button("Quitar mi nombre") {
                if let n = renaming { providers.rename(n, to: "") }
                renaming = nil
            }
            Button("Cancelar", role: .cancel) { renaming = nil }
        } message: {
            Text("Solo cambia cómo se ve en la app. Déjalo vacío para volver al @usuario.")
        }
    }

    private func providerRow(_ name: String) -> some View {
        let isYT = providers.isYouTube(name)
        let isActive = isYT ? providers.youtubeOn : (!providers.youtubeOn && name == active)
        return HStack(spacing: 16) {
            Button {
                if isYT {
                    providers.useYouTube()
                } else {
                    providers.useTelegram()
                    telegram.setBot(name)
                }
                dismiss()   // al elegir un bot o canal, vuelve atrás solo
            } label: {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().fill(isActive ? Color.white : Palette.chip)
                        Image(systemName: isActive ? "checkmark" : (isYT ? "play.rectangle.fill" : (telegram.channelNames.contains(name) ? "megaphone.fill" : "cloud")))
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(isActive ? Color.black : Color.white)
                    }
                    .frame(width: 62, height: 62)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(providers.label(name))
                            .font(.inter(20, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text((providers.aliases[name] != nil && !isYT ? "@" + name + " · " : "")
                             + (isYT ? "Descargas de YouTube · " : (telegram.channelNames.contains(name) ? "Canal · " : ""))
                             + (isActive ? "Activo" : "Toca para usar"))
                            .font(.inter(15, .medium))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            Button {
                renameText = providers.aliases[name] ?? ""
                renaming = name
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 18))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 36, height: 40)
            }
            .buttonStyle(PressScaleStyle())

            if isYT {
                Color.clear.frame(width: 40, height: 40)
            } else {
                Button {
                    providers.remove(name)
                    if isActive {
                        let first = providers.usernames.first { !providers.isYouTube($0) } ?? ""
                        telegram.setBot(first)
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 18))
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .background(isActive ? Color.white.opacity(0.12) : Palette.field,
                    in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func addProvider() {
        if let name = providers.add(field) {
            providers.useTelegram()
            telegram.setBot(name)
            field = ""
        }
    }
}


// MARK: - Ordenar proveedores

struct ProviderOrderSheet: View {
    @EnvironmentObject var providers: ProviderStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(providers.usernames, id: \.self) { name in
                    HStack(spacing: 12) {
                        Image(systemName: providers.isYouTube(name) ? "play.rectangle.fill" : "cloud")
                            .foregroundStyle(.secondary)
                        Text(providers.label(name)).lineLimit(1)
                    }
                }
                .onMove { providers.move(from: $0, to: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Ordenar proveedores")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Listo") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
