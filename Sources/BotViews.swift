import SwiftUI

// MARK: - Pestaña Descargar

struct BotTab: View {
    @EnvironmentObject var telegram: TelegramService

    var body: some View {
        NavigationStack {
            Group {
                switch telegram.auth {
                case .ready:
                    BotChatView()
                case .starting:
                    ProgressView("Conectando con Telegram…")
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
            .navigationTitle("Descargar")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct InfoMessage: View {
    let icon: String
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(accent)
            Text(text)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 32)
        }
    }
}

// MARK: - Inicio de sesión

struct LoginView: View {
    @EnvironmentObject var telegram: TelegramService
    @State private var phone = ""
    @State private var code = ""
    @State private var password = ""

    var body: some View {
        Form {
            switch telegram.auth {
            case .phone:
                Section {
                    TextField("+34 600 000 000", text: $phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                    Button("Enviar código") { telegram.submitPhone(phone) }
                        .disabled(phone.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Tu número de Telegram")
                } footer: {
                    Text("Incluye el prefijo del país. Telegram te enviará un código a tu app de Telegram.")
                }
            case .code:
                Section {
                    TextField("Código", text: $code)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button("Confirmar") { telegram.submitCode(code) }
                        .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Código de verificación")
                }
            case .password:
                Section {
                    SecureField("Contraseña", text: $password)
                    Button("Entrar") { telegram.submitPassword(password) }
                        .disabled(password.isEmpty)
                } header: {
                    Text("Verificación en dos pasos")
                }
            default:
                EmptyView()
            }
        }
    }
}

// MARK: - Chat con el bot

struct BotChatView: View {
    @EnvironmentObject var telegram: TelegramService
    @State private var input = ""
    @State private var botField = ""

    var body: some View {
        if telegram.botUsername.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(spacing: 16) {
                InfoMessage(icon: "paperplane",
                            text: "Escribe el usuario del bot de Telegram con el que quieres buscar música.")
                TextField("@usuario_del_bot", text: $botField)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 32)
                Button("Conectar bot") { telegram.setBot(botField) }
                    .buttonStyle(.borderedProminent)
                    .disabled(botField.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        } else {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(telegram.messages) { msg in
                                MessageBubble(message: msg)
                                    .id(msg.id)
                            }
                        }
                        .padding(12)
                        // Espacio para que el mini reproductor no tape el último mensaje.
                        .padding(.bottom, 8)
                    }
                    .onChange(of: telegram.messages.last?.id) { id in
                        guard let id else { return }
                        withAnimation { proxy.scrollTo(id, anchor: .bottom) }
                    }
                    .onChange(of: telegram.messages.count) { _ in
                        if let id = telegram.messages.last?.id {
                            proxy.scrollTo(id, anchor: .bottom)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Nombre de la canción o /start", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.send)
                        .onSubmit(sendInput)
                    Button(action: sendInput) {
                        Image(systemName: "arrow.up.circle.fill").font(.title)
                    }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.bar)
                // Deja libre la zona del mini reproductor.
                .padding(.bottom, 62)
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("@" + telegram.botUsername.replacingOccurrences(of: "@", with: ""))
                        .font(.headline)
                }
            }
        }
    }

    private func sendInput() {
        telegram.send(input)
        input = ""
    }
}

// MARK: - Burbuja de mensaje

struct MessageBubble: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let message: BotMessage

    var body: some View {
        HStack {
            if message.isOutgoing { Spacer(minLength: 48) }

            VStack(alignment: .leading, spacing: 8) {
                if !message.text.isEmpty {
                    Text(message.text)
                        .textSelection(.enabled)
                }

                if let audio = message.audio {
                    AudioCard(audio: audio)
                }

                ForEach(Array(message.buttons.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(row) { button in
                            Button {
                                telegram.press(button, in: message)
                            } label: {
                                Text(button.text)
                                    .font(.footnote)
                                    .lineLimit(2)
                                    .minimumScaleFactor(0.8)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(button.callbackData == nil)
                        }
                    }
                }
            }
            .padding(10)
            .background(
                message.isOutgoing ? accent.opacity(0.25) : Color(.secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )

            if !message.isOutgoing { Spacer(minLength: 24) }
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

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ArtworkPlaceholder(size: 44, seed: audio.title)
                VStack(alignment: .leading, spacing: 2) {
                    Text(audio.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if !audio.artist.isEmpty {
                        Text(audio.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }

            HStack(spacing: 8) {
                Button { fetch(play: true) } label: {
                    Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button { fetch(play: false) } label: {
                    if busy {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Label(saved ? "Guardada" : "Guardar",
                              systemImage: saved ? "checkmark" : "arrow.down.circle")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(busy || saved)
            }
            .font(.footnote)
            .disabled(busy)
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
                }
                if play { player.play(track, in: library.tracks) }
            } catch {
                telegram.errorText = TelegramService.describe(error)
            }
        }
    }
}
