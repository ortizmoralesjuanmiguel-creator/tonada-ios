import SwiftUI
import UIKit

// MARK: - Modos de búsqueda (los botones del bot)

enum SearchMode: String, CaseIterable, Identifiable {
    case music = "Música"
    case artist = "Artista"
    case album = "Álbum"
    case playlist = "Playlist"
    case global = "Todo"

    var id: String { rawValue }

    /// Reconoce qué tipo de búsqueda es un botón del bot por su texto.
    static func from(buttonText: String) -> SearchMode? {
        let s = buttonText.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if s.contains("artista") { return .artist }
        if s.contains("album") { return .album }
        if s.contains("playlist") { return .playlist }
        if s.contains("musica") { return .music }
        if s.contains("global") { return .global }
        return nil
    }
}

@MainActor
final class SearchModel: ObservableObject {
    @Published var modes: [SearchMode: String] = [:]
    @Published var selected: SearchMode = .music
    @Published var currentQuery: String?
    @Published var pages: [String: TelegramService.InlinePage] = [:]
    @Published var loading = false
    @Published var searching = false
    @Published var failed = false
    @Published var showThread = false
    @Published var busy: Set<String> = []
    @Published var saved: Set<String> = []
    @Published var scrollTick = 0
    @Published var history: [String] = UserDefaults.standard.stringArray(forKey: "searchHistory") ?? []

    func remember(_ text: String) {
        var list = history.filter { $0.folded != text.folded }
        list.insert(text, at: 0)
        history = Array(list.prefix(25))
        UserDefaults.standard.set(history, forKey: "searchHistory")
    }

    func forget(_ text: String) {
        history.removeAll { $0 == text }
        UserDefaults.standard.set(history, forKey: "searchHistory")
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: "searchHistory")
    }

    /// Vuelve a la pantalla inicial (con el historial).
    func clearResults() {
        currentQuery = nil
        pages = [:]
        modes = [:]
        failed = false
        showThread = false
    }

    // MARK: Búsqueda

    func submit(_ raw: String, telegram: TelegramService) async {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if !text.hasPrefix("/") { remember(text) }
        searching = true
        showThread = false
        failed = false
        pages = [:]
        modes = [:]
        currentQuery = nil
        defer { searching = false }

        if text.hasPrefix("/") {
            telegram.send(text)
            failed = true
            scrollTick += 1
            return
        }

        let found = await telegram.startSearch(text)
        var map: [SearchMode: String] = [:]
        for f in found {
            if let m = SearchMode.from(buttonText: f.title), map[m] == nil { map[m] = f.query }
        }
        guard !map.isEmpty else {
            failed = true
            scrollTick += 1
            return
        }
        modes = map
        if map[selected] == nil, let first = SearchMode.allCases.first(where: { map[$0] != nil }) {
            selected = first
        }
        await show(selected, telegram: telegram)
    }

    func choose(_ mode: SearchMode, telegram: TelegramService) async {
        selected = mode
        showThread = false
        await show(mode, telegram: telegram)
    }

    private func show(_ mode: SearchMode, telegram: TelegramService) async {
        guard let q = modes[mode] else { return }
        currentQuery = q
        if pages[q] == nil { await load(q, offset: "", telegram: telegram) }
        scrollTick += 1
    }

    /// Para botones del bot que lanzan una búsqueda en línea (por ejemplo, tras elegir un artista).
    func runInline(_ query: String, telegram: TelegramService) async {
        showThread = false
        currentQuery = query
        if pages[query] == nil { await load(query, offset: "", telegram: telegram) }
        scrollTick += 1
    }

    private func load(_ query: String, offset: String, telegram: TelegramService) async {
        loading = true
        defer { loading = false }
        guard let page = await telegram.inlineResults(query: query, offset: offset) else { return }
        if offset.isEmpty {
            // Sin resultados repetidos: dos filas con el mismo identificador dejaban la lista en blanco.
            var seen = Set<String>()
            var clean = page
            clean.items = page.items.filter { seen.insert($0.id).inserted }
            pages[query] = clean
        } else if var current = pages[query] {
            let known = Set(current.items.map { $0.id })
            current.items += page.items.filter { !known.contains($0.id) }
            current.nextOffset = page.nextOffset
            pages[query] = current
        } else {
            pages[query] = page
        }
    }

    func loadMore(telegram: TelegramService) async {
        guard !loading, let q = currentQuery, let p = pages[q], !p.nextOffset.isEmpty else { return }
        await load(q, offset: p.nextOffset, telegram: telegram)
    }

    // MARK: Acciones sobre un resultado

    func isSaved(_ item: TelegramService.InlineItem, library: LibraryStore) -> Bool {
        guard item.isAudio else { return false }
        return saved.contains(item.id)
            || library.existing(title: item.title, artist: item.subtitle, duration: item.duration) != nil
    }

    /// Artistas, álbumes y playlists: se envían al bot y su respuesta se muestra aquí.
    func open(_ item: TelegramService.InlineItem, telegram: TelegramService) async {
        guard !busy.contains(item.id) else { return }
        busy.insert(item.id)
        defer { busy.remove(item.id) }
        _ = await telegram.sendInline(item)
        showThread = true
        scrollTick += 1
    }

    func save(_ item: TelegramService.InlineItem, play: Bool,
              telegram: TelegramService, library: LibraryStore, player: PlayerService) async {
        guard !busy.contains(item.id) else { return }

        if let existing = library.existing(title: item.title, artist: item.subtitle, duration: item.duration) {
            saved.insert(item.id)
            if play { player.play(existing, in: library.tracks) }
            return
        }

        busy.insert(item.id)
        defer { busy.remove(item.id) }

        guard let message = await telegram.sendInline(item), let audio = message.audio else {
            telegram.errorText = "No pude descargar esa canción. Inténtalo de nuevo."
            return
        }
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
            saved.insert(item.id)
            if play { player.play(track, in: library.tracks) }
        } catch {
            telegram.errorText = TelegramService.describe(error)
        }
    }
}

// MARK: - Pantalla de búsqueda

struct SearchView: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var model: SearchModel
    @EnvironmentObject var providers: ProviderStore
    @State private var query = ""

    private var hasBot: Bool {
        !ProviderStore.clean(telegram.botUsername).isEmpty
    }

    /// Respuesta del bot desde tu última búsqueda.
    private var thread: [BotMessage] {
        guard let i = telegram.messages.lastIndex(where: { $0.isOutgoing }) else { return [] }
        return telegram.messages[i...].filter { !$0.isNoise }
    }

    private var availableModes: [(SearchMode, String)] {
        SearchMode.allCases.filter { model.modes[$0] != nil }.map { ($0, $0.rawValue) }
    }

    var body: some View {
        if providers.youtubeOn {
            YouTubeSearchView()
        } else if telegram.activeIsChannel {
            ChannelView()
        } else {
            searchBody
        }
    }

    private var searchBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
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
                                Button {
                                    query = ""
                                    model.clearResults()
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 20))
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .buttonStyle(PressScaleStyle())
                                Button(action: sendQuery) {
                                    Image(systemName: "arrow.up.circle.fill")
                                        .font(.system(size: 30))
                                        .foregroundStyle(themes.theme.accent)
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }

                    NavigationLink {
                        ProvidersView()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "cloud")
                            Text(hasBot ? providers.label(ProviderStore.clean(telegram.botUsername)) : "Elegir proveedor")
                                .lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                        }
                        .font(.inter(16, .semibold)).tracking(-0.3)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(height: 46)
                        .background(Palette.field, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())

                    if !availableModes.isEmpty {
                        ChipBar(
                            items: availableModes,
                            selection: Binding(
                                get: { model.selected },
                                set: { mode in Task { await model.choose(mode, telegram: telegram) } }
                            )
                        )
                    }

                    Color.clear.frame(height: 1).id("results")

                    if showHistory { historySection }

                    results

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.scrollTick) { _ in
                hideKeyboard()
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo("results", anchor: .top)
                }
            }
        }
    }

    private var showHistory: Bool {
        hasBot && !model.history.isEmpty && !model.searching && !model.loading
            && model.currentQuery == nil && !model.showThread && !model.failed
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Búsquedas recientes")
                    .font(.inter(22, .bold)).tracking(-0.6).foregroundStyle(.white)
                Spacer()
                Button { model.clearHistory() } label: {
                    Text("Borrar").font(.inter(15, .semibold)).foregroundStyle(themes.theme.accent)
                }
                .buttonStyle(PressScaleStyle())
            }
            .padding(.bottom, 6)
            ForEach(model.history, id: \.self) { item in
                HStack(spacing: 12) {
                    Button {
                        query = item
                        sendQuery()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 17))
                                .foregroundStyle(Palette.secondaryText)
                            Text(item)
                                .font(.inter(18, .medium)).tracking(-0.3)
                                .foregroundStyle(.white).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    Button { model.forget(item) } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.secondaryText)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(PressScaleStyle())
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        if !hasBot {
            HintCard(
                title: "Elige un proveedor",
                text: "Añade el usuario del bot de Telegram con el que quieres buscar música. Antes, ábrelo una vez en Telegram y pulsa Start si hace falta."
            )
        } else if model.searching {
            HStack(spacing: 12) {
                ProgressView().tint(.white)
                Text("Buscando…").font(.inter(17, .medium)).foregroundStyle(Palette.secondaryText)
            }
            .padding(.top, 20)
        } else if model.showThread || model.failed {
            if model.showThread, model.currentQuery != nil {
                Button { model.showThread = false } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                        Text("Volver a los resultados")
                    }
                    .font(.inter(16, .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16).frame(height: 42)
                    .background(Palette.chip, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
            }
            if thread.isEmpty {
                if model.showThread {
                    HStack(spacing: 12) {
                        ProgressView().tint(.white)
                        Text("Esperando al bot…").font(.inter(17, .medium)).foregroundStyle(Palette.secondaryText)
                    }
                    .padding(.top, 8)
                } else {
                    HintCard(title: "Sin respuesta",
                             text: "El bot no respondió. Prueba otra vez o revisa que lo hayas iniciado en Telegram.")
                }
            } else {
                ForEach(thread) { msg in
                    MessageCard(message: msg)
                }
            }
        } else if let q = model.currentQuery, let page = model.pages[q] {
            if page.items.isEmpty {
                Text("No encontré resultados.")
                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
            }
            ForEach(Array(page.items.enumerated()), id: \.element.id) { index, item in
                InlineRow(item: item)
                    .onAppear {
                        // Se piden más resultados un poco antes del final, para no llegar al fondo y quedarse esperando.
                        if index >= page.items.count - 4 {
                            Task { await model.loadMore(telegram: telegram) }
                        }
                    }
            }
            if model.loading {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
        } else if model.loading {
            ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, 20)
        } else {
            HintCard(
                title: "Encuentra tu música",
                text: "Escribe el nombre de una canción o artista y elige arriba si buscas música, artistas, álbumes o playlists."
            )
        }
    }

    private func sendQuery() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        hideKeyboard()
        Task { await model.submit(q, telegram: telegram) }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }
}

// MARK: - Fila de resultado

struct InlineThumb: View {
    @EnvironmentObject var telegram: TelegramService
    let fileId: Int?
    let size: CGFloat
    let seed: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ArtworkPlaceholder(size: size, seed: seed)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task(id: fileId) {
            guard let fileId else { return }
            if let img = await telegram.thumbnail(fileId: fileId) { image = img }
        }
    }
}

struct InlineRow: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var model: SearchModel
    let item: TelegramService.InlineItem

    var body: some View {
        let busy = model.busy.contains(item.id)
        let saved = model.isSaved(item, library: library)

        HStack(spacing: 8) {
            Button {
                Task {
                    if item.isAudio {
                        await model.save(item, play: true, telegram: telegram, library: library, player: player)
                    } else {
                        await model.open(item, telegram: telegram)
                    }
                }
            } label: {
                HStack(spacing: 16) {
                    InlineThumb(fileId: item.thumbFileId, size: 64, seed: item.title)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title)
                            .font(.inter(19, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        if !item.subtitle.isEmpty {
                            Text(item.subtitle)
                                .font(.inter(16, .medium)).tracking(-0.3)
                                .foregroundStyle(Palette.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            if item.isAudio {
                Button {
                    Task {
                        await model.save(item, play: false, telegram: telegram, library: library, player: player)
                    }
                } label: {
                    Group {
                        if busy {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: saved ? "checkmark" : "arrow.down.to.line")
                                .font(.system(size: 18, weight: .semibold))
                        }
                    }
                    .foregroundStyle(saved ? themes.theme.accent : AnyShapeStyle(Color.white))
                    .frame(width: 52, height: 52)
                    .background(Palette.chip, in: Circle())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(busy || saved)
            } else if busy {
                ProgressView().tint(.white).frame(width: 52, height: 52)
            } else {
                Image(systemName: "chevron.right")
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 40, height: 52)
            }
        }
    }
}
