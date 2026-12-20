import SwiftUI

// MARK: - Pestañas principales

struct MainTabs: View {
    @EnvironmentObject var player: PlayerService
    @State private var showNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView {
                LibraryView()
                    .tabItem { Label("Biblioteca", systemImage: "music.note.list") }
                BotTab()
                    .tabItem { Label("Descargar", systemImage: "arrow.down.circle") }
                SettingsView()
                    .tabItem { Label("Ajustes", systemImage: "gearshape") }
            }

            if player.current != nil {
                MiniPlayer(onTap: { showNowPlaying = true })
                    .padding(.horizontal, 8)
                    .padding(.bottom, 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: player.current?.id)
        .sheet(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
    }
}

// MARK: - Biblioteca

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @State private var query = ""

    private var filtered: [Track] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return library.tracks }
        return library.tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.tracks.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note")
                            .font(.system(size: 48))
                            .foregroundStyle(accent)
                        Text("Tu biblioteca está vacía")
                            .font(.headline)
                        Text("Ve a la pestaña Descargar, pídele una canción a tu bot y guárdala aquí.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 32)
                    }
                } else {
                    List {
                        ForEach(filtered) { track in
                            Button {
                                player.play(track, in: filtered)
                            } label: {
                                TrackRow(track: track, isCurrent: player.current?.id == track.id)
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            for i in offsets {
                                let t = filtered[i]
                                player.stopIfPlaying(t)
                                library.remove(t)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .searchable(text: $query, prompt: "Buscar en tu biblioteca")
                    .safeAreaInset(edge: .bottom) {
                        Color.clear.frame(height: player.current == nil ? 0 : 64)
                    }
                }
            }
            .navigationTitle("Biblioteca")
        }
    }
}

struct TrackRow: View {
    let track: Track
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: 12) {
            ArtworkPlaceholder(size: 46, seed: track.title)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title)
                    .font(.body)
                    .foregroundStyle(isCurrent ? accent : .primary)
                    .lineLimit(1)
                Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "waveform").foregroundStyle(accent)
            } else if track.duration > 0 {
                Text(formatTime(track.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

struct ArtworkPlaceholder: View {
    let size: CGFloat
    let seed: String

    var body: some View {
        let hue = Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360.0
        RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
            .fill(LinearGradient(
                colors: [Color(hue: hue, saturation: 0.55, brightness: 0.85),
                         Color(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.55)],
                startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(Image(systemName: "music.note")
                .font(.system(size: size * 0.4))
                .foregroundStyle(.white.opacity(0.85)))
    }
}

// MARK: - Mini reproductor

struct MiniPlayer: View {
    @EnvironmentObject var player: PlayerService
    let onTap: () -> Void

    var body: some View {
        if let track = player.current {
            HStack(spacing: 12) {
                ArtworkPlaceholder(size: 40, seed: track.title)
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.title3)
                        .frame(width: 36, height: 36)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
    }
}

// MARK: - Reproductor completo

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerService
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        VStack(spacing: 24) {
            Capsule().fill(.secondary.opacity(0.4)).frame(width: 40, height: 5).padding(.top, 8)
            Spacer()

            if let track = player.current {
                ArtworkPlaceholder(size: 280, seed: track.title)
                    .shadow(radius: 20, y: 10)

                VStack(spacing: 4) {
                    Text(track.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                        .font(.body).foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { scrubbing ? scrubValue : player.currentTime },
                            set: { scrubValue = $0 }
                        ),
                        in: 0...max(player.duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                scrubbing = true
                            } else {
                                player.seek(to: scrubValue)
                                scrubbing = false
                            }
                        }
                    )
                    HStack {
                        Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                        Spacer()
                        Text(formatTime(player.duration))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)

                HStack(spacing: 40) {
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill").font(.title)
                    }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 68))
                    }
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.title)
                    }
                }
                .foregroundStyle(.primary)
            }

            Spacer()
        }
        .presentationDragIndicator(.hidden)
    }
}

// MARK: - Ajustes

struct SettingsView: View {
    @EnvironmentObject var telegram: TelegramService
    @State private var botField = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("@usuario_del_bot", text: $botField)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Conectar bot") {
                        telegram.setBot(botField)
                    }
                    .disabled(botField.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Bot de Telegram")
                } footer: {
                    Text("Escribe el usuario del bot con el que quieres buscar música. Antes de usarlo, ábrelo una vez en Telegram y pulsa Start si hace falta.")
                }

                Section("Cuenta") {
                    switch telegram.auth {
                    case .ready:
                        Label("Sesión iniciada", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Button("Cerrar sesión", role: .destructive) { telegram.logOut() }
                    default:
                        Label("Sin sesión", systemImage: "person.crop.circle.badge.xmark")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Text("Tus canciones se guardan en la carpeta de la app y puedes verlas desde la app Archivos, dentro de \"En mi iPhone\" > Tonada > Music.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ajustes")
            .onAppear { botField = telegram.botUsername }
        }
    }
}

// MARK: - Utilidad

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let s = Int(seconds.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
}
