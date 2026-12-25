import SwiftUI

/// Una canción encontrada en tus chats de Telegram.
struct TgSong: Identifiable, Equatable {
    let audio: BotAudio
    var id: String { audio.key }
}

@MainActor
final class TelegramSongsModel: ObservableObject {
    enum Phase { case loading, ready, importing, failed }

    @Published var phase: Phase = .loading
    @Published var songs: [TgSong] = []
    @Published var selected: Set<String> = []
    @Published var done = 0
    @Published var total = 0
    @Published var summary: String?
    private var cancelled = false

    /// Busca todos los audios de todos tus chats (primero los de música y luego los enviados como archivo).
    func load(telegram: TelegramService) async {
        phase = .loading
        var seen = Set<String>()
        var list: [TgSong] = []
        var failedFirst = false
        for documents in [false, true] {
            var offset = ""
            var pages = 0
            while pages < 60 {
                guard let page = await telegram.audioPage(documents: documents, offset: offset) else {
                    if list.isEmpty && !documents { failedFirst = true }
                    break
                }
                for a in page.audios where seen.insert(a.key).inserted {
                    list.append(TgSong(audio: a))
                }
                songs = list
                pages += 1
                offset = page.next
                if offset.isEmpty { break }
            }
            if failedFirst { break }
        }
        if failedFirst && list.isEmpty {
            phase = .failed
            return
        }
        songs = list.sorted { $0.audio.title.localizedCaseInsensitiveCompare($1.audio.title) == .orderedAscending }
        phase = .ready
    }

    func have(_ s: TgSong, library: LibraryStore) -> Bool {
        library.track(forKey: s.audio.key) != nil
    }

    func toggle(_ s: TgSong, library: LibraryStore) {
        guard !have(s, library: library) else { return }
        if selected.contains(s.id) { selected.remove(s.id) } else { selected.insert(s.id) }
    }

    func cancel() { cancelled = true }

    func run(telegram: TelegramService, library: LibraryStore) async {
        let todo = songs.filter { selected.contains($0.id) && !have($0, library: library) }
        guard !todo.isEmpty else { return }
        phase = .importing
        done = 0
        total = todo.count
        summary = nil
        cancelled = false
        var failed = 0
        for s in todo {
            if cancelled { break }
            do {
                let url = try await telegram.download(s.audio)
                let track = try library.importFile(at: url, audio: s.audio)
                telegram.discardCache(s.audio)
                if let cover = await telegram.downloadCover(s.audio) {
                    ArtworkCache.shared.saveCover(from: cover, for: track)
                }
            } catch {
                failed += 1
            }
            done += 1
        }
        let ok = done - failed
        summary = (ok == 1 ? "Se añadió 1 canción." : "Se añadieron \(ok) canciones.")
            + (failed > 0 ? " \(failed) no se pudieron descargar." : "")
        selected = []
        phase = .ready
    }
}

struct TelegramSongsSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var telegram: TelegramService
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = TelegramSongsModel()
    @State private var query = ""

    private var shown: [TgSong] {
        let q = query.trimmingCharacters(in: .whitespaces).folded
        guard !q.isEmpty else { return model.songs }
        return model.songs.filter {
            $0.audio.title.folded.contains(q) || $0.audio.artist.folded.contains(q)
                || $0.audio.fileName.folded.contains(q)
        }
    }

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Telegram")
                        .font(.inter(30, .bold)).tracking(-1)
                        .foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                if telegram.auth != .ready {
                    Text("Primero inicia sesión con Telegram en la pestaña Buscar. Después podrás traer aquí las canciones que tengas en tus chats, canales y mensajes guardados.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                        .lineSpacing(4)
                    Spacer()
                } else {
                    content
                }
            }
            .padding(.horizontal, 24)
        }
        .task {
            if telegram.auth == .ready { await model.load(telegram: telegram) }
        }
        .interactiveDismissDisabled(model.phase == .importing)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .loading:
            VStack(spacing: 12) {
                ProgressView().tint(.white)
                Text(model.songs.isEmpty ? "Buscando canciones en tus chats…"
                                         : "Buscando… \(model.songs.count) canciones")
                    .font(.inter(16, .medium)).foregroundStyle(Palette.secondaryText)
            }
            .frame(maxWidth: .infinity).padding(.top, 40)
            Spacer()
        case .failed:
            Text("No pude leer tus chats de Telegram. Revisa tu conexión e inténtalo otra vez.")
                .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                .lineSpacing(4)
            Spacer()
        case .importing:
            Spacer()
            VStack(spacing: 14) {
                Text("Descargando \(min(model.done + 1, model.total)) de \(model.total)…")
                    .font(.inter(18, .semibold)).foregroundStyle(.white)
                ProgressView(value: Double(model.done), total: Double(max(model.total, 1)))
                    .tint(themes.theme.bright)
                Text("Puedes seguir usando la app, pero no la cierres.")
                    .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                Button("Cancelar") { model.cancel() }
                    .font(.inter(16, .semibold)).foregroundStyle(Palette.secondaryText)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity)
            Spacer()
        case .ready:
            list
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = model.summary {
                Text(s).font(.inter(16, .semibold)).foregroundStyle(themes.theme.accent)
            }
            FieldBox {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                    TextField("", text: $query,
                              prompt: Text("Buscar en tus canciones de Telegram").foregroundColor(Palette.secondaryText))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            HStack {
                Button {
                    let all = Set(shown.filter { !model.have($0, library: library) }.map { $0.id })
                    if all.isSubset(of: model.selected) {
                        model.selected.subtract(all)
                    } else {
                        model.selected.formUnion(all)
                    }
                } label: {
                    Text("Seleccionar todo")
                        .font(.inter(16, .semibold)).foregroundStyle(themes.theme.accent)
                }
                .buttonStyle(PressScaleStyle())
                Spacer()
                Text("\(model.songs.count) canciones")
                    .font(.inter(14, .medium)).foregroundStyle(Palette.secondaryText)
            }
            if model.songs.isEmpty {
                Text("No encontré canciones en tus chats de Telegram.")
                    .font(.inter(17)).foregroundStyle(.white)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { song in row(song) }
                }
            }
            .scrollDismissesKeyboard(.interactively)

            Button {
                Task { await model.run(telegram: telegram, library: library) }
            } label: {
                Text(model.selected.isEmpty ? "Elige canciones"
                     : "Añadir \(model.selected.count) canciones")
                    .font(.inter(18, .bold))
                    .foregroundStyle(model.selected.isEmpty ? Palette.secondaryText : Color.black)
                    .frame(maxWidth: .infinity).frame(height: 56)
                    .background(model.selected.isEmpty ? AnyShapeStyle(Palette.field) : themes.theme.accent, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(model.selected.isEmpty)
            .padding(.bottom, 8)
        }
    }

    private func row(_ song: TgSong) -> some View {
        let picked = model.selected.contains(song.id)
        let have = model.have(song, library: library)
        return Button { model.toggle(song, library: library) } label: {
            HStack(spacing: 14) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(picked ? themes.theme.accent : AnyShapeStyle(Color.white.opacity(0.35)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.audio.title)
                        .font(.inter(17, .semibold)).tracking(-0.3)
                        .foregroundStyle(.white).lineLimit(1)
                    Text(song.audio.artist.isEmpty ? "Artista desconocido" : song.audio.artist)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 8)
                if have {
                    Text("Ya está").font(.inter(13, .semibold)).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(.vertical, 10)
            .opacity(have ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
