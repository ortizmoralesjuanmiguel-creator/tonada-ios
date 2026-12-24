import SwiftUI
import UniformTypeIdentifiers
import AVKit
import MediaPlayer

// MARK: - Estructura principal

enum AppTab: Hashable {
    case home, search, library, settings
}

struct MainTabs: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var lyrics: LyricsStore
    @EnvironmentObject var library: LibraryStore
    @State private var tab: AppTab = .home
    @State private var showNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            ZStack {
                HomeView(goTo: { tab = $0 }).tabLayer(tab == .home)
                BotTab().tabLayer(tab == .search)
                LibraryView().tabLayer(tab == .library)
                ProfileView(active: tab == .settings).tabLayer(tab == .settings)
            }

            VStack(spacing: 0) {
                SelectionBar()
                if player.current != nil {
                    MiniPlayer(onTap: { showNowPlaying = true })
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                TabPill(selection: $tab)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .ignoresSafeArea(.keyboard)
        }
        .animation(.easeInOut(duration: 0.22), value: player.current?.id)
        // La letra se carga en cuanto empieza la canción (y la siguiente se deja lista).
        .task(id: player.current?.id) {
            if let t = player.current { await lyrics.load(for: t) }
            if let n = player.nextTrack { await lyrics.prefetch(n) }
        }
        .alert("No se pudo reproducir", isPresented: Binding(
            get: { player.failedTrack != nil },
            set: { if !$0 { player.clearFailure() } }
        )) {
            Button("Eliminar canción", role: .destructive) {
                if let t = player.failedTrack {
                    player.stopIfPlaying(t)
                    library.remove(t)
                }
                player.clearFailure()
            }
            Button("OK", role: .cancel) { player.clearFailure() }
        } message: {
            Text("«\(player.failedTrack?.title ?? "")» está dañada o tiene un formato que el iPhone no puede reproducir. Puedes eliminarla y volver a descargarla.")
        }
        .onChange(of: library.tracks.count) { _ in
            Task { await library.fillAlbums() }
        }
        .fullScreenCover(isPresented: $showNowPlaying) {
            NowPlayingView()
        }
    }
}

extension View {
    func tabLayer(_ visible: Bool) -> some View {
        self.opacity(visible ? 1 : 0).allowsHitTesting(visible)
    }
}

struct BottomSpacer: View {
    @EnvironmentObject var player: PlayerService
    var body: some View {
        Color.clear.frame(height: player.current == nil ? 100 : 180)
    }
}

struct TabPill: View {
    @Binding var selection: AppTab

    private let items: [(AppTab, String, String)] = [
        (.home, "house", "house.fill"),
        (.search, "magnifyingglass", "magnifyingglass"),
        (.library, "music.note.list", "music.note.list"),
        (.settings, "person.crop.circle", "person.crop.circle.fill")
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                Button { selection = item.0 } label: {
                    Image(systemName: selection == item.0 ? item.2 : item.1)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(selection == item.0 ? Color.white : Color.white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                        .frame(height: 56)
                        .background(
                            selection == item.0 ? Color.white.opacity(0.13) : Color.clear,
                            in: Capsule()
                        )
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(6)
        .background(Palette.bar, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
    }
}

// MARK: - Importar música del iPhone

struct ImportButton: View {
    @EnvironmentObject var library: LibraryStore
    var compact = false
    @State private var show = false
    @State private var showChoice = false
    @State private var showApple = false
    @State private var showTelegram = false
    @State private var message: String?

    var body: some View {
        Button { showChoice = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "square.and.arrow.down")
                if !compact { Text("Importar") }
            }
            .font(.inter(18, .semibold))
            .tracking(-0.4)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 14 : 20)
            .frame(height: 52)
            .background(Palette.field, in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .confirmationDialog("Importar música", isPresented: $showChoice) {
            Button("Desde Archivos") { show = true }
            Button("Desde Apple Music") { showApple = true }
            Button("Desde Telegram") { showTelegram = true }
            Button("Cancelar", role: .cancel) {}
        }
        .sheet(isPresented: $showApple) { AppleSongsSheet() }
        .sheet(isPresented: $showTelegram) { TelegramSongsSheet() }
        .fileImporter(isPresented: $show, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    let n = await library.importLocal(urls)
                    message = n == 0
                        ? "No se añadió ninguna canción. Puede que ya estuvieran en tu biblioteca."
                        : (n == 1 ? "Se añadió 1 canción." : "Se añadieron \(n) canciones.")
                }
            case .failure(let error):
                message = error.localizedDescription
            }
        }
        .alert("Importar música", isPresented: Binding(
            get: { message != nil },
            set: { if !$0 { message = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }
}

// MARK: - Inicio

struct HomeView: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let goTo: (AppTab) -> Void

    @EnvironmentObject var stats: ListenStats
    @AppStorage("homeSort") private var sortRaw = HomeSort.recent.rawValue
    @State private var query = ""

    private var q: String { query.trimmingCharacters(in: .whitespaces).lowercased() }

    private var sort: HomeSort { HomeSort(rawValue: sortRaw) ?? .recent }

    private func sorted(_ list: [Track]) -> [Track] {
        switch sort {
        case .recent:
            return list.sorted { $0.addedAt > $1.addedAt }
        case .title:
            return list.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .artist:
            return list.sorted {
                if $0.artist.isEmpty != $1.artist.isEmpty { return !$0.artist.isEmpty }
                let c = $0.artist.localizedCaseInsensitiveCompare($1.artist)
                if c != .orderedSame { return c == .orderedAscending }
                return $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        case .duration:
            return list.sorted { $0.duration > $1.duration }
        case .mostPlayed:
            return list.sorted {
                let a = stats.seconds(for: $0.id), b = stats.seconds(for: $1.id)
                if a != b { return a > b }
                return $0.addedAt > $1.addedAt
            }
        }
    }

    /// Orden alfabético (por título o por artista): se agrupa por letra.
    private var grouped: Bool { sort == .title || sort == .artist }

    private func letter(for t: Track) -> String {
        let raw = sort == .artist ? t.artist : t.title
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .uppercased()
        guard let c = s.first, c.isLetter else { return "#" }
        return String(c)
    }

    private var sections: [(letter: String, tracks: [Track])] {
        guard grouped else { return [] }
        var dict: [String: [Track]] = [:]
        for t in shown { dict[letter(for: t), default: []].append(t) }
        let keys = dict.keys.sorted { a, b in
            if a == "#" { return false }
            if b == "#" { return true }
            return a < b
        }
        return keys.map { ($0, dict[$0] ?? []) }
    }

    private var shown: [Track] {
        guard !q.isEmpty else { return sorted(library.tracks) }
        return sorted(library.tracks.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
                || ($0.album ?? "").lowercased().contains(q)
        })
    }

    var body: some View {
        ScrollViewReader { proxy in
        ZStack {
            Backdrop(glow: true)
            ScrollView {
                // Solo la lista de canciones es "perezosa". Dos pilas perezosas una dentro de otra
                // hacían que la barra de desplazamiento diera saltos.
                VStack(alignment: .leading, spacing: 30) {
                    HStack {
                        Image(systemName: "music.note")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(themes.theme.iconColor)
                        ScreenTitle(text: "Inicio")
                        Spacer()
                        ImportButton()
                    }
                    .padding(.top, 14)

                    if library.tracks.isEmpty {
                        EmptyHomeCard(goTo: goTo)
                    } else {
                        FieldBox {
                            HStack(spacing: 10) {
                                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                                TextField("", text: $query,
                                          prompt: Text("Buscar en tu música").foregroundColor(Palette.secondaryText))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .submitLabel(.search)
                                if !query.isEmpty {
                                    Button { query = "" } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                    .buttonStyle(PressScaleStyle())
                                }
                            }
                        }

                        LazyVStack(alignment: .leading, spacing: 0) {
                            Button { goTo(.library) } label: {
                                HStack {
                                    SectionTitle(text: "Tus canciones")
                                    Spacer()
                                    Text("\(shown.count)")
                                        .font(.inter(17, .semibold))
                                        .foregroundStyle(Palette.secondaryText)
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                            .padding(.bottom, 18)

                            Button {
                                guard let first = library.tracks.randomElement() else { return }
                                Haptics.tap(.medium)
                                if !player.shuffle { player.setShuffle(true) }
                                player.play(first, in: library.tracks)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "shuffle")
                                    Text("Aleatorio").font(.inter(16, .bold))
                                }
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity).frame(height: 46)
                                .background(themes.theme.bright, in: Capsule())
                            }
                            .buttonStyle(PressScaleStyle())
                            .padding(.bottom, 18)

                            Menu {
                                Picker("Ordenar por", selection: $sortRaw) {
                                    ForEach(HomeSort.allCases) { option in
                                        Label(option.title, systemImage: option.icon).tag(option.rawValue)
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "arrow.up.arrow.down")
                                    Text(sort.title).lineLimit(1)
                                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                                }
                                .font(.inter(15, .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 40)
                                .background(Palette.field, in: Capsule())
                            }
                            .padding(.bottom, 14)

                            if shown.isEmpty {
                                Text("No hay resultados.")
                                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            }
                            if grouped {
                                ForEach(sections, id: \.letter) { sec in
                                    Text(sec.letter)
                                        .font(.inter(22, .bold))
                                        .foregroundStyle(.white)
                                        .padding(.top, 18).padding(.bottom, 6)
                                        .id("sec-\(sec.letter)")
                                    ForEach(sec.tracks) { t in
                                        TrackRow(track: t, list: shown, compact: true)
                                    }
                                }
                            } else {
                                ForEach(shown) { t in
                                    TrackRow(track: t, list: shown, compact: true)
                                }
                            }
                        }
                    }

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            // Con las letras a la derecha no hace falta la barra; en los otros órdenes sí se ve.
            .scrollIndicators(grouped ? .hidden : .visible)

            if grouped && !sections.isEmpty {
                IndexBar(letters: sections.map { $0.letter }, color: themes.theme.bright) { l in
                    proxy.scrollTo("sec-\(l)", anchor: .top)
                }
            }
        }
        }
    }
}

/// Barra con las letras a la derecha: toca o arrastra para saltar a esa letra.
struct IndexBar: View {
    let letters: [String]
    let color: Color
    let onSelect: (String) -> Void
    @State private var last = ""

    private let step: CGFloat = 16

    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 0) {
                ForEach(letters, id: \.self) { l in
                    Text(l)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(color)
                        .frame(width: 16, height: step)
                }
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { v in
                        let i = min(max(Int((v.location.y - 4) / step), 0), letters.count - 1)
                        let l = letters[i]
                        if l != last {
                            last = l
                            Haptics.tap(.light)
                            onSelect(l)
                        }
                    }
                    .onEnded { _ in last = "" }
            )
            .padding(.trailing, 2)
        }
    }
}

struct EmptyHomeCard: View {
    @EnvironmentObject var themes: ThemeStore
    let goTo: (AppTab) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tu biblioteca está vacía")
                .font(.inter(24, .bold)).tracking(-0.7).foregroundStyle(.white)
            Text("Busca una canción con tu bot de Telegram para descargarla, o importa música que ya tengas en tu iPhone.")
                .font(.inter(17, .regular)).foregroundStyle(Palette.secondaryText)
                .lineSpacing(4)
            HStack(spacing: 12) {
                Button { goTo(.search) } label: {
                    Text("Buscar música")
                        .font(.inter(17, .bold)).tracking(-0.3)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 52)
                        .background(themes.theme.bright, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                ImportButton()
            }
            .padding(.top, 4)
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }
}

// MARK: - Fila de canción

struct TrackRow: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var selection: SelectionModel
    let track: Track
    let list: [Track]
    /// Estilo tipo Apple Music: portada pequeña, letra más fina y línea entre canciones.
    var compact = false
    @State private var showEdit = false
    @State private var showAddPlaylist = false
    @State private var dragX: CGFloat = 0
    @State private var crossed = false
    @State private var swiping = false
    @State private var longFired = false

    /// Cuánto hay que deslizar (ya con la zona muerta) para que se active.
    private let armAt: CGFloat = 64

    /// Deslizar a la derecha = favorita; a la izquierda = añadir al final de la cola.
    var body: some View {
        ZStack {
            HStack {
                Image(systemName: track.isFavorite ? "star.slash.fill" : "star.fill")
                    .opacity(dragX > 20 ? 1 : 0)
                Spacer()
                Image(systemName: "text.append")
                    .opacity(dragX < -20 ? 1 : 0)
            }
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(themes.starColor)
            .scaleEffect(crossed ? 1.25 : 0.9)
            .opacity(crossed ? 1 : 0.55)
            .animation(.easeOut(duration: 0.12), value: crossed)
            .padding(.horizontal, 10)

            rowContent
                .offset(x: dragX)
                .simultaneousGesture(
                    DragGesture(minimumDistance: 16)
                        .onChanged { v in
                            guard !selection.active else { return }
                            let w = v.translation.width
                            guard abs(w) > abs(v.translation.height) * 1.5 else { return }
                            swiping = true
                            // Zona muerta de 28 pt: un deslizamiento corto no mueve nada.
                            let moved = max(0, abs(w) - 28) * 0.8
                            dragX = (w >= 0 ? 1 : -1) * min(moved, 100)
                            let past = abs(dragX) >= armAt
                            if past != crossed {
                                crossed = past
                                Haptics.tap(past ? .medium : .light)
                            }
                        }
                        .onEnded { _ in
                            // Solo cuenta si lo sueltas pasado el punto; si lo devuelves hacia el centro, no pasa nada.
                            if dragX >= armAt {
                                library.toggleFavorite(track)
                            } else if dragX <= -armAt {
                                player.addToQueue(track)
                            }
                            crossed = false
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { dragX = 0 }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { swiping = false }
                        }
                )
        }
        .overlay(alignment: .bottom) {
            if compact {
                Rectangle()
                    .fill(Color.white.opacity(0.22))
                    .frame(height: 0.5)
                    .padding(.leading, 60)
            }
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        let isCurrent = player.current?.id == track.id

        HStack(spacing: 8) {
            Button {
                // Si acabas de deslizar la fila o de mantenerla pulsada, soltar el dedo no debe hacer nada más.
                guard !swiping, !longFired else { return }
                if selection.active {
                    Haptics.tap(.light)
                    selection.toggle(track.id)
                } else {
                    player.play(track, in: list)
                }
            } label: {
                HStack(spacing: compact ? 14 : 16) {
                    ArtworkView(track: track, size: compact ? 46 : 64, radius: compact ? 7 : 14)
                    VStack(alignment: .leading, spacing: compact ? 1 : 6) {
                        Text(track.title)
                            .font(compact ? .inter(17, .regular) : .inter(19, .semibold)).tracking(compact ? -0.3 : -0.5)
                            .foregroundStyle(isCurrent ? themes.theme.bright : Color.white)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if track.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(themes.starColor)
                            }
                            Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                                .font(compact ? .inter(14, .regular) : .inter(16, .medium)).tracking(-0.3)
                                .foregroundStyle(Palette.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())

            if selection.active {
                Image(systemName: selection.ids.contains(track.id) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(selection.ids.contains(track.id) ? themes.theme.bright : Palette.secondaryText)
                    .frame(width: 32, height: compact ? 36 : 44)
            } else {
            Menu {
                Button { player.play(track, in: list) } label: {
                    Label("Reproducir", systemImage: "play.fill")
                }
                Button { library.toggleFavorite(track) } label: {
                    Label(track.isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                          systemImage: track.isFavorite ? "star.slash" : "star")
                }
                Button { player.playNext(track) } label: {
                    Label("Reproducir a continuación", systemImage: "text.insert")
                }
                Button { player.addToQueue(track) } label: {
                    Label("Añadir al final de la cola", systemImage: "text.append")
                }
                Button { showAddPlaylist = true } label: {
                    Label("Añadir a playlist", systemImage: "text.badge.plus")
                }
                Button { showEdit = true } label: {
                    Label("Editar información", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    player.stopIfPlaying(track)
                    library.remove(track)
                } label: {
                    Label("Eliminar de la biblioteca", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(Palette.secondaryText)
                    .frame(width: 32, height: compact ? 36 : 44)
            }
            }
        }
        .frame(height: compact ? 54 : nil)   // altura fija: la barra de desplazamiento calcula bien el largo
        .background(selection.active && selection.ids.contains(track.id) ? Color.white.opacity(0.10) : Color.clear)
        // Mantener pulsada la fila empieza la selección. Se hace con un reconocedor de UIKit que no
        // estorba al scroll (el gesto de SwiftUI bloqueaba el desplazamiento al tocar una canción).
        .background(RowLongPress(onBegan: {
            longFired = true
            if selection.active {
                selection.toggle(track.id)
            } else {
                Haptics.tap(.medium)
                selection.start(track.id)
            }
        }, onFinished: {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { longFired = false }
        }))
        .sheet(isPresented: $showEdit) { EditTrackSheet(track: track) }
        .background(Color.clear.sheet(isPresented: $showAddPlaylist) {
            AddToPlaylistSheet(trackIDs: [track.id])
        })
    }
}

// MARK: - Pulsación larga que no bloquea el scroll

struct RowLongPress: UIViewRepresentable {
    var onBegan: () -> Void
    var onFinished: () -> Void

    func makeUIView(context: Context) -> Anchor {
        let v = Anchor()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.coordinator = context.coordinator
        context.coordinator.onBegan = onBegan
        context.coordinator.onFinished = onFinished
        return v
    }

    func updateUIView(_ uiView: Anchor, context: Context) {
        context.coordinator.onBegan = onBegan
        context.coordinator.onFinished = onFinished
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    static func dismantleUIView(_ uiView: Anchor, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Anchor: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { coordinator?.attach(to: self) } else { coordinator?.detach() }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBegan: () -> Void = {}
        var onFinished: () -> Void = {}
        private weak var anchor: UIView?
        private var recognizer: UILongPressGestureRecognizer?

        func attach(to view: UIView) {
            detach()
            var p: UIView? = view.superview
            while let s = p, !(s is UIScrollView) { p = s.superview }
            guard let scroll = p else { return }
            let r = UILongPressGestureRecognizer(target: self, action: #selector(handle(_:)))
            r.minimumPressDuration = 0.45
            r.allowableMovement = 10
            r.cancelsTouchesInView = false
            r.delegate = self
            scroll.addGestureRecognizer(r)
            anchor = view
            recognizer = r
        }

        func detach() {
            if let r = recognizer { r.view?.removeGestureRecognizer(r) }
            recognizer = nil
        }

        @objc func handle(_ r: UILongPressGestureRecognizer) {
            switch r.state {
            case .began:
                guard let a = anchor else { return }
                let pt = r.location(in: a)
                // Fuera del botón de los 3 puntos (a la derecha) y dentro de esta fila.
                guard a.bounds.contains(pt), pt.x < a.bounds.width - 52 else { return }
                onBegan()
            case .ended, .cancelled:
                onFinished()
            default:
                break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - Biblioteca

enum LibraryDest: Hashable {
    case songs, favorites, artists, imported, recent, albums
    case album(String)
    case artist(String)
    case playlists
    case playlist(UUID)
}

enum LibraryFilter: Hashable {
    case all, favorites, imported, downloaded
}

struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var playlists: PlaylistStore
    @State private var query = ""
    @State private var filter: LibraryFilter = .all

    private func tracks(for dest: LibraryDest) -> [Track] {
        switch dest {
        case .songs, .recent: return library.tracks
        case .favorites: return library.tracks.filter { $0.isFavorite }
        case .imported: return library.tracks.filter { $0.isImported }
        case .artists, .playlists, .playlist, .albums, .album: return library.tracks
        case .artist(let name):
            return library.tracks.filter { artistName($0) == name || $0.artistParts.contains(name) }
        }
    }

    private func artistName(_ t: Track) -> String {
        t.artist.isEmpty ? "Artista desconocido" : t.artist
    }

    private var artistCount: Int { Set(library.tracks.map(artistName)).count }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != .all
    }

    private var results: [Track] {
        var list = library.tracks
        switch filter {
        case .all: break
        case .favorites: list = list.filter { $0.isFavorite }
        case .imported: list = list.filter { $0.isImported }
        case .downloaded: list = list.filter { !$0.isImported }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        HStack {
                            ScreenTitle(text: "Biblioteca")
                            Spacer()
                            ImportButton(compact: true)
                        }
                        .padding(.top, 14)

                        FieldBox {
                            HStack {
                                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                                TextField("", text: $query,
                                          prompt: Text("Buscar en tu biblioteca").foregroundColor(Palette.secondaryText))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }

                        ChipBar(items: [(LibraryFilter.all, "Todo"),
                                        (LibraryFilter.favorites, "Favoritas"),
                                        (LibraryFilter.imported, "Importadas"),
                                        (LibraryFilter.downloaded, "Del bot")],
                                selection: $filter)

                        if library.tracks.isEmpty {
                            Text("Aún no hay canciones. Descárgalas con tu bot en la pestaña Buscar o impórtalas desde tu iPhone.")
                                .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                                .lineSpacing(4)
                                .padding(.top, 8)
                        } else if searching {
                            if results.isEmpty {
                                Text("No hay resultados.")
                                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            }
                            ForEach(results) { t in
                                TrackRow(track: t, list: results, compact: true)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                                NavigationLink(value: LibraryDest.songs) {
                                    StatCard(title: "Recién añadidas", count: library.tracks.count,
                                             art: library.tracks.first)
                                }
                                NavigationLink(value: LibraryDest.favorites) {
                                    StatCard(title: "Favoritas", count: tracks(for: .favorites).count,
                                             art: tracks(for: .favorites).first)
                                }
                                NavigationLink(value: LibraryDest.artists) {
                                    StatCard(title: "Artistas", count: artistCount, art: nil)
                                }
                                NavigationLink(value: LibraryDest.albums) {
                                    StatCard(title: "Álbumes", count: library.albums.count,
                                             art: library.albums.first?.tracks.first)
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                            NavigationLink(value: LibraryDest.playlists) {
                                StatCard(title: "Playlists", count: playlists.playlists.count,
                                         art: nil, wide: true)
                            }
                            .buttonStyle(PressScaleStyle())
                        }

                        BottomSpacer()
                    }
                    .padding(.horizontal, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryDest.self) { dest in
                switch dest {
                case .artists:
                    ArtistsView(names: Array(Set(library.tracks.map(artistName))).sorted())
                case .artist(let name):
                    TrackListScreen(title: name, tracks: tracks(for: dest))
                case .songs:
                    TrackListScreen(title: "Recién añadidas", tracks: tracks(for: dest))
                case .favorites:
                    TrackListScreen(title: "Favoritas", tracks: tracks(for: dest))
                case .imported:
                    TrackListScreen(title: "Importadas", tracks: tracks(for: dest))
                case .recent:
                    TrackListScreen(title: "Añadidas recientemente", tracks: tracks(for: dest))
                case .albums:
                    AlbumsScreen()
                case .album(let key):
                    AlbumDetailScreen(key: key)
                case .playlists:
                    PlaylistsScreen()
                case .playlist(let id):
                    PlaylistDetailScreen(id: id)
                }
            }
        }
    }
}

struct StatCard: View {
    let title: String
    let count: Int
    let art: Track?
    var wide = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let art {
                ArtworkView(track: art, size: 84, radius: 18)
                    .rotationEffect(.degrees(-8))
                    .offset(x: 22, y: 20)
                    .opacity(0.9)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.inter(19, .bold)).tracking(-0.5)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.inter(52, .bold)).tracking(-2)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: wide ? 150 : 130)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct TrackListScreen: View {
    @EnvironmentObject var library: LibraryStore
    let title: String
    let tracks: [Track]
    @State private var query = ""

    /// Se vuelve a leer de la biblioteca para reflejar favoritos y borrados.
    private var live: [Track] {
        let ids = Set(tracks.map { $0.id })
        return library.tracks.filter { ids.contains($0.id) }
    }

    private var shown: [Track] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return live }
        return live.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    FieldBox {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                            TextField("", text: $query,
                                      prompt: Text("Buscar en \(title.lowercased())").foregroundColor(Palette.secondaryText))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }

                    if live.isEmpty {
                        Text("No hay canciones aquí todavía.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    } else if shown.isEmpty {
                        Text("No hay resultados.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    }
                    ForEach(shown) { t in
                        TrackRow(track: t, list: shown, compact: true)
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct ArtistsView: View {
    let names: [String]

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(names, id: \.self) { name in
                        NavigationLink(value: LibraryDest.artist(name)) {
                            HStack {
                                Text(name)
                                    .font(.inter(19, .semibold)).tracking(-0.4)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(Palette.secondaryText)
                            }
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .navigationTitle("Artistas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Mini reproductor

struct MiniPlayer: View {
    @EnvironmentObject var player: PlayerService
    let onTap: () -> Void

    var body: some View {
        if let track = player.current {
            HStack(spacing: 14) {
                HStack(spacing: 14) {
                    ArtworkView(track: track, size: 46, radius: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.inter(18, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                            .font(.inter(15, .medium)).tracking(-0.3)
                            .foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                Button { Haptics.tap(); player.toggle() } label: {
                    PlayPauseIcon(isPlaying: player.isPlaying, size: 30)
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(PressScaleStyle())
                SkipButton(forward: true, size: 30, action: { player.next() })
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.bar, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
    }
}

// MARK: - Reproductor completo

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(frame: .zero)
        v.tintColor = UIColor.white.withAlphaComponent(0.6)
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Barra fina (progreso y volumen), como la de Apple Music

struct ThinBar: View {
    let value: Double                    // 0...1
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void
    var onDragging: ((Bool) -> Void)? = nil
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let h: CGFloat = dragging ? 14 : 6
            let w = max(g.size.width, 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(dragging ? 0.30 : 0.22))
                Rectangle().fill(Color.white.opacity(dragging ? 1 : 0.7))
                    .frame(width: w * CGFloat(min(max(value, 0), 1)))
            }
            .frame(height: h)
            .clipShape(Capsule())
            // Al tocarla la barra crece un poco a lo ancho y de alto, como en Apple Music.
            .scaleEffect(x: dragging ? 1.025 : 1, y: 1, anchor: .center)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging {
                            dragging = true
                            onDragging?(true)
                        }
                        onChange(Double(min(max(v.location.x / w, 0), 1)))
                    }
                    .onEnded { v in
                        dragging = false
                        onDragging?(false)
                        onEnd(Double(min(max(v.location.x / w, 0), 1)))
                    }
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: dragging)
        }
        .frame(height: 30)
    }
}

/// Controla el volumen del sistema con nuestra propia barra.
final class VolumeController: ObservableObject {
    @Published var value: Double
    private let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var observation: NSKeyValueObservation?
    private var dragging = false

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        value = Double(session.outputVolume)
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            DispatchQueue.main.async {
                guard let self, !self.dragging, let v = change.newValue else { return }
                self.value = Double(v)
            }
        }
    }

    var hostView: MPVolumeView { view }

    func set(_ v: Double, final: Bool) {
        dragging = !final
        value = v
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
            slider.value = Float(v)
        }
    }
}

struct HiddenVolumeHost: UIViewRepresentable {
    let controller: VolumeController
    func makeUIView(context: Context) -> MPVolumeView {
        let v = controller.hostView
        v.alpha = 0.011
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var lyrics: LyricsStore
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing = false
    @State private var barActive = false
    @State private var scrubValue: Double = 0
    @State private var tint: Color = Palette.glow
    @State private var mode: PlayerMode = .artwork
    @State private var dragY: CGFloat = 0
    @State private var showShare = false
    @State private var showEQ = false
    @State private var showLyricSearch = false
    @State private var showCoverSearch = false
    @State private var showAddPlaylist = false
    @State private var showLyricsFull = false
    @State private var showEdit = false
    @StateObject private var volume = VolumeController()

    private let muted = Color.white.opacity(0.6)

    var body: some View {
        GeometryReader { geo in
            if let track = player.current {
                content(track: track, size: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        // El fondo va como "background" para que no altere el diseño de la pantalla.
        .background {
            ZStack {
                Color.black
                LinearGradient(
                    stops: [
                        .init(color: tint, location: 0),
                        .init(color: tint.opacity(0.7), location: 0.4),
                        .init(color: tint.opacity(0.25), location: 0.7),
                        .init(color: Color.black, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: tint)
        }
        .overlay(HiddenVolumeHost(controller: volume).frame(width: 1, height: 1).allowsHitTesting(false),
                 alignment: .topLeading)
        .onAppear { player.fineTime = true }
        .onDisappear { player.fineTime = false }
        .task(id: player.current?.id) { await updateTint() }
        .onReceive(NotificationCenter.default.publisher(for: .coverUpdated)) { _ in
            Task { await updateTint() }
        }
        .gesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    // Con letra o cola abiertas, solo se arrastra desde la parte de arriba.
                    guard mode == .artwork || value.startLocation.y < 180 else { return }
                    if value.translation.height > 0 { dragY = value.translation.height }
                }
                .onEnded { value in
                    guard dragY > 0 else { return }
                    if dragY > 130 || value.predictedEndTranslation.height > 450 {
                        dismiss()
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                    }
                }
        )
        .offset(y: dragY)
        .sheet(isPresented: $showShare) {
            if let t = player.current { ShareLyricsSheet(track: t) }
        }
        .sheet(isPresented: $showEdit) {
            if let t = player.current { EditTrackSheet(track: t) }
        }
        .sheet(isPresented: $showEQ) { EqualizerView() }
        .sheet(isPresented: $showAddPlaylist) {
            if let t = player.current { AddToPlaylistSheet(trackIDs: [t.id]) }
        }
        .sheet(isPresented: $showLyricSearch) {
            if let t = player.current { LyricsSearchSheet(track: t) }
        }
        .sheet(isPresented: $showCoverSearch) {
            if let t = player.current { CoverSearchSheet(track: t) }
        }
        .fullScreenCover(isPresented: $showLyricsFull) { LyricsFullScreen() }
    }

    /// Color de fondo tomado de la carátula.
    private func updateTint() async {
        guard let t = player.current else { return }
        if let img = await ArtworkCache.shared.image(for: t, size: 60), let c = img.coverTint() {
            if player.current?.id == t.id { tint = Color(c) }
        } else if player.current?.id == t.id {
            tint = fallbackTint(for: t)
        }
    }

    private func titleBlock(_ track: Track, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title)
                .font(.inter(big ? 24 : 19, .semibold)).tracking(-0.5)
                .foregroundStyle(.white).lineLimit(1)
            Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                .font(.inter(big ? 24 : 16, .regular)).tracking(-0.5)
                .foregroundStyle(muted).lineLimit(1)
        }
    }

    private func favoriteAndMenu(_ track: Track, isFavorite: Bool) -> some View {
        HStack(spacing: 22) {
            StarButton(isFavorite: isFavorite) {
                Haptics.tap()
                library.toggleFavorite(track)
            }
            TrackMenu(player: player,
                      sleepOn: player.sleepEnd != nil || player.sleepAtTrackEnd,
                      showShare: $showShare, showEdit: $showEdit,
                      showAddPlaylist: $showAddPlaylist, showEQ: $showEQ,
                      showLyricSearch: $showLyricSearch, showCoverSearch: $showCoverSearch)
                .equatable()
        }
    }

    private func artistName(_ t: Track) -> String {
        t.artist.isEmpty ? "Artista desconocido" : t.artist
    }

    private var artistCount: Int { Set(library.tracks.map(artistName)).count }

    private var searching: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || filter != .all
    }

    private var results: [Track] {
        var list = library.tracks
        switch filter {
        case .all: break
        case .favorites: list = list.filter { $0.isFavorite }
        case .imported: list = list.filter { $0.isImported }
        case .downloaded: list = list.filter { !$0.isImported }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        HStack {
                            ScreenTitle(text: "Biblioteca")
                            Spacer()
                            ImportButton(compact: true)
                        }
                        .padding(.top, 14)

                        FieldBox {
                            HStack {
                                Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                                TextField("", text: $query,
                                          prompt: Text("Buscar en tu biblioteca").foregroundColor(Palette.secondaryText))
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                            }
                        }

                        ChipBar(items: [(LibraryFilter.all, "Todo"),
                                        (LibraryFilter.favorites, "Favoritas"),
                                        (LibraryFilter.imported, "Importadas"),
                                        (LibraryFilter.downloaded, "Del bot")],
                                selection: $filter)

                        if library.tracks.isEmpty {
                            Text("Aún no hay canciones. Descárgalas con tu bot en la pestaña Buscar o impórtalas desde tu iPhone.")
                                .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                                .lineSpacing(4)
                                .padding(.top, 8)
                        } else if searching {
                            if results.isEmpty {
                                Text("No hay resultados.")
                                    .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            }
                            ForEach(results) { t in
                                TrackRow(track: t, list: results, compact: true)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                                NavigationLink(value: LibraryDest.songs) {
                                    StatCard(title: "Recién añadidas", count: library.tracks.count,
                                             art: library.tracks.first)
                                }
                                NavigationLink(value: LibraryDest.favorites) {
                                    StatCard(title: "Favoritas", count: tracks(for: .favorites).count,
                                             art: tracks(for: .favorites).first)
                                }
                                NavigationLink(value: LibraryDest.artists) {
                                    StatCard(title: "Artistas", count: artistCount, art: nil)
                                }
                                NavigationLink(value: LibraryDest.albums) {
                                    StatCard(title: "Álbumes", count: library.albums.count,
                                             art: library.albums.first?.tracks.first)
                                }
                            }
                            .buttonStyle(PressScaleStyle())
                            NavigationLink(value: LibraryDest.playlists) {
                                StatCard(title: "Playlists", count: playlists.playlists.count,
                                         art: nil, wide: true)
                            }
                            .buttonStyle(PressScaleStyle())
                        }

                        BottomSpacer()
                    }
                    .padding(.horizontal, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryDest.self) { dest in
                switch dest {
                case .artists:
                    ArtistsView(names: Array(Set(library.tracks.map(artistName))).sorted())
                case .artist(let name):
                    TrackListScreen(title: name, tracks: tracks(for: dest))
                case .songs:
                    TrackListScreen(title: "Recién añadidas", tracks: tracks(for: dest))
                case .favorites:
                    TrackListScreen(title: "Favoritas", tracks: tracks(for: dest))
                case .imported:
                    TrackListScreen(title: "Importadas", tracks: tracks(for: dest))
                case .recent:
                    TrackListScreen(title: "Añadidas recientemente", tracks: tracks(for: dest))
                case .albums:
                    AlbumsScreen()
                case .album(let key):
                    AlbumDetailScreen(key: key)
                case .playlists:
                    PlaylistsScreen()
                case .playlist(let id):
                    PlaylistDetailScreen(id: id)
                }
            }
        }
    }
}

struct StatCard: View {
    let title: String
    let count: Int
    let art: Track?
    var wide = false

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let art {
                ArtworkView(track: art, size: 84, radius: 18)
                    .rotationEffect(.degrees(-8))
                    .offset(x: 22, y: 20)
                    .opacity(0.9)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.inter(19, .bold)).tracking(-0.5)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.inter(52, .bold)).tracking(-2)
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(height: wide ? 150 : 130)
        .background(Palette.card)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct TrackListScreen: View {
    @EnvironmentObject var library: LibraryStore
    let title: String
    let tracks: [Track]
    @State private var query = ""

    /// Se vuelve a leer de la biblioteca para reflejar favoritos y borrados.
    private var live: [Track] {
        let ids = Set(tracks.map { $0.id })
        return library.tracks.filter { ids.contains($0.id) }
    }

    private var shown: [Track] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return live }
        return live.filter { $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q) }
    }

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    FieldBox {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                            TextField("", text: $query,
                                      prompt: Text("Buscar en \(title.lowercased())").foregroundColor(Palette.secondaryText))
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.search)
                            if !query.isEmpty {
                                Button { query = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }

                    if live.isEmpty {
                        Text("No hay canciones aquí todavía.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    } else if shown.isEmpty {
                        Text("No hay resultados.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    }
                    ForEach(shown) { t in
                        TrackRow(track: t, list: shown, compact: true)
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

struct ArtistsView: View {
    let names: [String]

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(names, id: \.self) { name in
                        NavigationLink(value: LibraryDest.artist(name)) {
                            HStack {
                                Text(name)
                                    .font(.inter(19, .semibold)).tracking(-0.4)
                                    .foregroundStyle(.white)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(Palette.secondaryText)
                            }
                            .padding(.vertical, 14)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .navigationTitle("Artistas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
    }
}

// MARK: - Mini reproductor

struct MiniPlayer: View {
    @EnvironmentObject var player: PlayerService
    let onTap: () -> Void

    var body: some View {
        if let track = player.current {
            HStack(spacing: 14) {
                HStack(spacing: 14) {
                    ArtworkView(track: track, size: 46, radius: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.inter(18, .semibold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                            .font(.inter(15, .medium)).tracking(-0.3)
                            .foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }

                Button { Haptics.tap(); player.toggle() } label: {
                    PlayPauseIcon(isPlaying: player.isPlaying, size: 30)
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(PressScaleStyle())
                SkipButton(forward: true, size: 30, action: { player.next() })
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.bar, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .stroke(Color.white.opacity(0.06), lineWidth: 1))
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
        }
    }
}

// MARK: - Reproductor completo

struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.tintColor = .white
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct RoutePickerButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(frame: .zero)
        v.tintColor = UIColor.white.withAlphaComponent(0.6)
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

// MARK: - Barra fina (progreso y volumen), como la de Apple Music

struct ThinBar: View {
    let value: Double                    // 0...1
    var onChange: (Double) -> Void
    var onEnd: (Double) -> Void
    var onDragging: ((Bool) -> Void)? = nil
    @State private var dragging = false

    var body: some View {
        GeometryReader { g in
            let h: CGFloat = dragging ? 14 : 6
            let w = max(g.size.width, 1)
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(dragging ? 0.30 : 0.22))
                Rectangle().fill(Color.white.opacity(dragging ? 1 : 0.7))
                    .frame(width: w * CGFloat(min(max(value, 0), 1)))
            }
            .frame(height: h)
            .clipShape(Capsule())
            // Al tocarla la barra crece un poco a lo ancho y de alto, como en Apple Music.
            .scaleEffect(x: dragging ? 1.025 : 1, y: 1, anchor: .center)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !dragging {
                            dragging = true
                            onDragging?(true)
                        }
                        onChange(Double(min(max(v.location.x / w, 0), 1)))
                    }
                    .onEnded { v in
                        dragging = false
                        onDragging?(false)
                        onEnd(Double(min(max(v.location.x / w, 0), 1)))
                    }
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: dragging)
        }
        .frame(height: 30)
    }
}

/// Controla el volumen del sistema con nuestra propia barra.
final class VolumeController: ObservableObject {
    @Published var value: Double
    private let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var observation: NSKeyValueObservation?
    private var dragging = false

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        value = Double(session.outputVolume)
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            DispatchQueue.main.async {
                guard let self, !self.dragging, let v = change.newValue else { return }
                self.value = Double(v)
            }
        }
    }

    var hostView: MPVolumeView { view }

    func set(_ v: Double, final: Bool) {
        dragging = !final
        value = v
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
            slider.value = Float(v)
        }
    }
}

struct HiddenVolumeHost: UIViewRepresentable {
    let controller: VolumeController
    func makeUIView(context: Context) -> MPVolumeView {
        let v = controller.hostView
        v.alpha = 0.011
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var lyrics: LyricsStore
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing = false
    @State private var barActive = false
    @State private var scrubValue: Double = 0
    @State private var tint: Color = Palette.glow
    @State private var mode: PlayerMode = .artwork
    @State private var dragY: CGFloat = 0
    @State private var showShare = false
    @State private var showEQ = false
    @State private var showLyricSearch = false
    @State private var showCoverSearch = false
    @State private var showAddPlaylist = false
    @State private var showLyricsFull = false
    @State private var showEdit = false
    @StateObject private var volume = VolumeController()

    private let muted = Color.white.opacity(0.6)

    var body: some View {
        GeometryReader { geo in
            if let track = player.current {
                content(track: track, size: geo.size)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        // El fondo va como "background" para que no altere el diseño de la pantalla.
        .background {
            ZStack {
                Color.black
                LinearGradient(
                    stops: [
                        .init(color: tint, location: 0),
                        .init(color: tint.opacity(0.7), location: 0.4),
                        .init(color: tint.opacity(0.25), location: 0.7),
                        .init(color: Color.black, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: tint)
        }
        .overlay(HiddenVolumeHost(controller: volume).frame(width: 1, height: 1).allowsHitTesting(false),
                 alignment: .topLeading)
        .onAppear { player.fineTime = true }
        .onDisappear { player.fineTime = false }
        .task(id: player.current?.id) { await updateTint() }
        .onReceive(NotificationCenter.default.publisher(for: .coverUpdated)) { _ in
            Task { await updateTint() }
        }
        .gesture(
            DragGesture(minimumDistance: 14)
                .onChanged { value in
                    // Con letra o cola abiertas, solo se arrastra desde la parte de arriba.
                    guard mode == .artwork || value.startLocation.y < 180 else { return }
                    if value.translation.height > 0 { dragY = value.translation.height }
                }
                .onEnded { value in
                    guard dragY > 0 else { return }
                    if dragY > 130 || value.predictedEndTranslation.height > 450 {
                        dismiss()
                    } else {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { dragY = 0 }
                    }
                }
        )
        .offset(y: dragY)
        .sheet(isPresented: $showShare) {
            if let t = player.current { ShareLyricsSheet(track: t) }
        }
        .sheet(isPresented: $showEdit) {
            if let t = player.current { EditTrackSheet(track: t) }
        }
        .sheet(isPresented: $showEQ) { EqualizerView() }
        .sheet(isPresented: $showAddPlaylist) {
            if let t = player.current { AddToPlaylistSheet(trackIDs: [t.id]) }
        }
        .sheet(isPresented: $showLyricSearch) {
            if let t = player.current { LyricsSearchSheet(track: t) }
        }
        .sheet(isPresented: $showCoverSearch) {
            if let t = player.current { CoverSearchSheet(track: t) }
        }
        .fullScreenCover(isPresented: $showLyricsFull) { LyricsFullScreen() }
    }

    /// Color de fondo tomado de la carátula.
    private func updateTint() async {
        guard let t = player.current else { return }
        if let img = await ArtworkCache.shared.image(for: t, size: 60), let c = img.coverTint() {
            if player.current?.id == t.id { tint = Color(c) }
        } else if player.current?.id == t.id {
            tint = fallbackTint(for: t)
        }
    }

    private func titleBlock(_ track: Track, big: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title)
                .font(.inter(big ? 24 : 19, .semibold)).tracking(-0.5)
                .foregroundStyle(.white).lineLimit(1)
            Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                .font(.inter(big ? 24 : 16, .regular)).tracking(-0.5)
                .foregroundStyle(muted).lineLimit(1)
        }
    }

    private func favoriteAndMenu(_ track: Track, isFavorite: Bool) -> some View {
        HStack(spacing: 22) {
            StarButton(isFavorite: isFavorite) {
                Haptics.tap()
                library.toggleFavorite(track)
            }
            Menu {
                Button(isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                       systemImage: isFavorite ? "star.slash" : "star") {
                    library.toggleFavorite(track)
                }
                Button(mode == .lyrics ? "Ocultar letra" : "Ver letra", systemImage: "quote.bubble") {
                    withAnimation(.easeInOut(duration: 0.3)) { mode = mode == .lyrics ? .artwork : .lyrics }
                }
                Button(mode == .queue ? "Ocultar cola" : "Ver cola", systemImage: "list.bullet") {
                    withAnimation(.easeInOut(duration: 0.3)) { mode = mode == .queue ? .artwork : .queue }
                }
                Button("Compartir", systemImage: "square.and.arrow.up") { showShare = true }
                Button("Editar información", systemImage: "pencil") { showEdit = true }
                Button("Añadir a playlist", systemImage: "text.badge.plus") { showAddPlaylist = true }
                Menu {
                    ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                        Button("\(m) minutos") { player.setSleep(minutes: m) }
                    }
                    Button("Al terminar la canción") { player.sleepAfterTrack() }
                    if player.sleepEnd != nil || player.sleepAtTrackEnd {
                        Button("Desactivar", role: .destructive) { player.cancelSleep() }
                    }
                } label: {
                    Label("Temporizador", systemImage: "moon.zzz")
                }
                Button("Ecualizador", systemImage: "slider.vertical.3") { showEQ = true }
                Menu {
                    Button("Buscar letra", systemImage: "text.quote") { showLyricSearch = true }
                    Button("Buscar carátula", systemImage: "photo") { showCoverSearch = true }
                } label: {
                    Label("Buscar", systemImage: "magnifyingglass")
                }
                Button("Cerrar", systemImage: "chevron.down") { dismiss() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
            }
        }
    }

    private func content(track: Track, size: CGSize) -> some View {
        let side = max(120, min(size.width - 46, size.height * 0.46))
        let isFavorite = library.tracks.first { $0.id == track.id }?.isFavorite ?? false
        let shown = scrubbing ? scrubValue : player.currentTime
        let total = max(player.duration, 1)

        return VStack(spacing: 0) {
            Capsule().fill(Color.white.opacity(0.35)).frame(width: 40, height: 5)
                .padding(.top, 10)

            if mode == .queue {
                HStack(spacing: 14) {
                    ArtworkView(track: track, size: 70, radius: 12)
                    titleBlock(track, big: false)
                    Spacer(minLength: 0)
                    favoriteAndMenu(track, isFavorite: isFavorite)
                }
                .padding(.horizontal, 23)
                .padding(.top, 18)

                QueueChips()
                    .padding(.horizontal, 23)
                    .padding(.top, 16)

                HStack {
                    Text("Seguir reproduciendo")
                        .font(.inter(24, .bold)).tracking(-0.6)
                        .foregroundStyle(.white)
                    Spacer()
                    SaveQueueButton()
                }
                .padding(.horizontal, 23)
                .padding(.top, 20)

                QueueList()
                    .frame(maxHeight: .infinity)
            } else if mode == .lyrics {
                HStack(spacing: 14) {
                    ArtworkView(track: track, size: 56, radius: 8)
                        .onTapGesture {
                            withAnimation(.easeInOut(duration: 0.3)) { mode = .artwork }
                        }
                    titleBlock(track, big: false)
                    Spacer(minLength: 0)
                    favoriteAndMenu(track, isFavorite: isFavorite)
                }
                .padding(.horizontal, 23)
                .padding(.top, 18)

                LyricsToolbar(onSearch: { showLyricSearch = true }, onFull: { showLyricsFull = true })
                    .padding(.horizontal, 23)
                    .padding(.top, 10)

                LyricsPanel(lyrics: lyrics)
                    .padding(.horizontal, 23)
                    .frame(maxHeight: .infinity)
            } else {
                Spacer(minLength: 12)

                ArtworkView(track: track, size: side, radius: 10)
                    .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
                    .scaleEffect(player.isPlaying ? 1 : 0.84)
                    .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
                    .onTapGesture {
                        withAnimation(.easeInOut(duration: 0.3)) { mode = .lyrics }
                    }

                Spacer(minLength: 22)

                HStack(alignment: .center, spacing: 12) {
                    titleBlock(track, big: true)
                    Spacer(minLength: 0)
                    favoriteAndMenu(track, isFavorite: isFavorite)
                }
                .padding(.horizontal, 23)

                Spacer(minLength: 18)
            }

            VStack(spacing: 2) {
                ThinBar(
                    value: shown / total,
                    onChange: { f in
                        if !scrubbing { scrubValue = player.currentTime }
                        scrubbing = true
                        scrubValue = f * total
                    },
                    onEnd: { f in
                        scrubValue = f * total
                        player.seek(to: scrubValue)
                        // Dejamos un instante para que el reproductor llegue a la nueva posición.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { scrubbing = false }
                    },
                    onDragging: { on in
                        withAnimation(.easeOut(duration: 0.2)) { barActive = on }
                    }
                )
                HStack {
                    Text(formatTime(shown))
                    Spacer()
                    Text("−" + formatTime(max(0, total - shown)))
                }
                .font(.inter(14, barActive ? .bold : .medium))
                .foregroundStyle(barActive ? Color.white : muted)
                .scaleEffect(barActive ? 1.06 : 1, anchor: .center)
            }
            .padding(.horizontal, 23)

            Spacer(minLength: 14)

            HStack(spacing: 0) {
                SkipButton(forward: false, size: 42, action: { player.previous() })
                    .frame(maxWidth: .infinity)
                Button { Haptics.tap(); player.toggle() } label: {
                    PlayPauseIcon(isPlaying: player.isPlaying, size: 78)
                }
                .buttonStyle(PressScaleStyle())
                .frame(maxWidth: .infinity)
                SkipButton(forward: true, size: 42, action: { player.next() })
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 23)

            Spacer(minLength: 14)

            HStack(spacing: 14) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 14)).foregroundStyle(muted)
                ThinBar(
                    value: volume.value,
                    onChange: { volume.set($0, final: false) },
                    onEnd: { volume.set($0, final: true) }
                )
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 14)).foregroundStyle(muted)
            }
            .padding(.horizontal, 23)

            Spacer(minLength: 12)

            HStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.3)) { mode = mode == .lyrics ? .artwork : .lyrics }
                } label: {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(mode == .lyrics ? Color.white : muted)
                        .frame(width: 54, height: 54)
                        .background(mode == .lyrics ? Color.white.opacity(0.28) : Color.clear, in: Circle())
                }
                .buttonStyle(PressScaleStyle())
                .frame(maxWidth: .infinity)

                RoutePickerButton().frame(width: 34, height: 34)
                    .frame(maxWidth: .infinity)

                Button {
                    withAnimation(.easeInOut(duration: 0.3)) { mode = mode == .queue ? .artwork : .queue }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(mode == .queue ? Color.white : muted)
                        .frame(width: 54, height: 54)
                        .background(mode == .queue ? Color.white.opacity(0.28) : Color.clear, in: Circle())
                }
                .buttonStyle(PressScaleStyle())
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 23)
            .padding(.bottom, 14)
        }
    }
}

struct LyricsPanel: View {
    @AppStorage("lyricsSize") private var size = 32.0
    @EnvironmentObject var player: PlayerService
    @ObservedObject var lyrics: LyricsStore

    private var currentIndex: Int? {
        lyrics.lines.lastIndex(where: { $0.time <= player.currentTime + 0.25 })
    }

    var body: some View {
        ZStack {
            if lyrics.loading {
                ProgressView().tint(.white)
            } else if !lyrics.lines.isEmpty {
                synced
            } else if let plain = lyrics.plain {
                ScrollView(showsIndicators: false) {
                    Text(plain)
                        .font(.inter(size * 0.8, .bold)).tracking(-0.7)
                        .foregroundStyle(Color.white.opacity(0.92))
                        .lineSpacing(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 24)
                }
            } else {
                Text("No encontré la letra de esta canción.")
                    .font(.inter(18, .medium))
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mask(
            LinearGradient(
                stops: [.init(color: .clear, location: 0),
                        .init(color: .black, location: 0.10),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
    }

    private var synced: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    ForEach(lyrics.lines) { line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.inter(size, .bold)).tracking(-1)
                            .foregroundStyle(line.id == currentIndex ? Color.white : Color.white.opacity(0.33))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                            .onTapGesture { player.seek(to: line.time) }
                    }
                }
                .padding(.top, 60)
                .padding(.bottom, 220)
            }
            .onChange(of: currentIndex) { index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.4)) {
                    proxy.scrollTo(index, anchor: UnitPoint(x: 0.5, y: 0.3))
                }
            }
        }
    }
}

enum PlayerMode {
    case artwork, lyrics, queue
}

/// Icono de mezcla entre canciones (dos curvas que se cruzan).
struct CrossfadeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.15))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.85),
                   control1: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.15),
                   control2: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.85))
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.85))
        p.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.15),
                   control1: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.85),
                   control2: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.15))
        return p
    }
}

/// Los cuatro botones de arriba de la cola: aleatorio, repetir, infinito y mezcla.
struct QueueChips: View {
    @EnvironmentObject var player: PlayerService

    private func chip<Icon: View>(on: Bool, action: @escaping () -> Void,
                                  @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            icon()
                .foregroundStyle(on ? Color.black.opacity(0.72) : Color.white.opacity(0.55))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(on ? Color.white.opacity(0.82) : Color.white.opacity(0.16), in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .animation(.easeInOut(duration: 0.2), value: on)
    }

    var body: some View {
        HStack(spacing: 12) {
            chip(on: player.shuffle) {
                player.setShuffle(!player.shuffle)
            } icon: {
                Image(systemName: "shuffle").font(.system(size: 22, weight: .semibold))
            }
            chip(on: player.repeatMode != .off) {
                player.cycleRepeat()
            } icon: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.system(size: 22, weight: .semibold))
            }
            chip(on: player.autoplay) {
                player.autoplay.toggle()
            } icon: {
                Image(systemName: "infinity").font(.system(size: 22, weight: .semibold))
            }
            chip(on: player.crossfade) {
                player.crossfade.toggle()
            } icon: {
                CrossfadeShape()
                    .stroke(style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .frame(width: 26, height: 22)
            }
        }
    }
}

/// "Seguir reproduciendo": lista de lo que viene, con asas para reordenar.
struct QueueList: View {
    @EnvironmentObject var player: PlayerService

    var body: some View {
        List {
            ForEach(Array(player.upNext.enumerated()), id: \.offset) { offset, t in
                Button { player.jumpToUpNext(offset) } label: {
                    HStack(spacing: 12) {
                        ArtworkView(track: t, size: 46, radius: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title)
                                .font(.inter(16, .regular)).tracking(-0.3)
                                .foregroundStyle(.white).lineLimit(1)
                            Text(t.artist.isEmpty ? "Artista desconocido" : t.artist)
                                .font(.inter(13, .regular)).tracking(-0.2)
                                .foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 3, leading: 23, bottom: 3, trailing: 12))
            }
            .onMove { source, destination in
                player.moveUpNext(from: source, to: destination)
            }
            .onDelete { offsets in
                player.removeUpNext(at: offsets)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.9),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top, endPoint: .bottom
            )
        )
    }
}

// MARK: - Ajustes

struct SettingsView: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var providers: ProviderStore
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var eq: EQStore
    @State private var showEQ = false
    @State private var showTools = false
    var embedded = false

    private func starPreview(_ style: StarStyle) -> Color {
        switch style {
        case .theme: return themes.theme.bright
        case .white: return .white
        case .gold: return Color(red: 1.0, green: 0.80, blue: 0.20)
        }
    }

    var body: some View {
        if embedded {
            content
                .navigationTitle("Ajustes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
        } else {
            NavigationStack { content.toolbar(.hidden, for: .navigationBar) }
        }
    }

    private var content: some View {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !embedded { ScreenTitle(text: "Ajustes").padding(.top, 14) }

                        SettingsCard {
                            NavigationLink {
                                ProvidersView()
                            } label: {
                                SettingsRow(icon: "paperplane.fill", title: "Proveedores de música",
                                            subtitle: telegram.botUsername.isEmpty
                                                ? "Ningún bot configurado"
                                                : providers.label(ProviderStore.clean(telegram.botUsername)),
                                            chevron: true)
                            }
                            .buttonStyle(PressScaleStyle())
                        }

                        SettingsCard {
                            Button { showEQ = true } label: {
                                SettingsRow(icon: "slider.vertical.3", title: "Ecualizador",
                                            subtitle: eq.enabled ? eq.presetName : "Apagado",
                                            chevron: true)
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        .sheet(isPresented: $showEQ) { EqualizerView() }

                        SettingsCard {
                            Text("Tema")
                                .font(.inter(20, .bold)).tracking(-0.5)
                                .foregroundStyle(.white)
                            Text("Elige el color de fondo de la aplicación.")
                                .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                                .padding(.bottom, 10)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7),
                                      spacing: 12) {
                                ForEach(AppTheme.allCases) { option in
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.3)) { themes.theme = option }
                                    } label: {
                                        Circle()
                                            .fill(option == .oled
                                                  ? AnyShapeStyle(Color.black)
                                                  : AnyShapeStyle(LinearGradient(colors: [option.color, .black],
                                                                                 startPoint: .top, endPoint: .bottom)))
                                            .frame(width: 36, height: 36)
                                            .overlay(
                                                Circle().stroke(Color.white,
                                                                lineWidth: themes.theme == option ? 2.5 : 0)
                                                    .padding(-3)
                                            )
                                            .overlay(
                                                Circle().stroke(Color.white.opacity(0.25), lineWidth: 1)
                                            )
                                    }
                                    .buttonStyle(PressScaleStyle())
                                }
                            }
                            Text(themes.theme.name)
                                .font(.inter(15, .semibold))
                                .foregroundStyle(Palette.secondaryText)
                                .padding(.top, 6)

                            Text("Estrellas de favoritas")
                                .font(.inter(18, .bold)).tracking(-0.4)
                                .foregroundStyle(.white)
                                .padding(.top, 16)
                            Text("Elige de qué color se ven en tus listas.")
                                .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                            HStack(spacing: 10) {
                                ForEach(StarStyle.allCases) { style in
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) { themes.starStyle = style }
                                    } label: {
                                        VStack(spacing: 6) {
                                            Image(systemName: "star.fill")
                                                .font(.system(size: 22))
                                                .foregroundStyle(starPreview(style))
                                            Text(style.title)
                                                .font(.inter(13, .semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1).minimumScaleFactor(0.8)
                                        }
                                        .frame(maxWidth: .infinity).frame(height: 66)
                                        .background(Color.white.opacity(0.08),
                                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .stroke(Color.white, lineWidth: themes.starStyle == style ? 2.5 : 0)
                                        )
                                    }
                                    .buttonStyle(PressScaleStyle())
                                }
                            }
                            .padding(.top, 4)
                        }

                        SettingsCard {
                            switch telegram.auth {
                            case .ready:
                                SettingsRow(icon: "checkmark.circle.fill", title: "Sesión de Telegram iniciada",
                                            subtitle: "Puedes buscar y descargar con tu bot")
                                Button { telegram.logOut() } label: {
                                    Text("Cerrar sesión")
                                        .font(.inter(17, .semibold))
                                        .foregroundStyle(Color.red)
                                        .padding(.top, 6)
                                }
                            default:
                                SettingsRow(icon: "person.crop.circle.badge.xmark", title: "Sin sesión de Telegram",
                                            subtitle: "Inicia sesión desde la pestaña Buscar")
                            }
                        }

                        SettingsCard {
                            Button { showTools = true } label: {
                                SettingsRow(icon: "wrench.and.screwdriver.fill", title: "Herramientas",
                                            subtitle: "Duplicadas, portadas que faltan y copia de seguridad",
                                            chevron: true)
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                        .sheet(isPresented: $showTools) { ToolsSheet() }

                        OptionsCard()

                        SettingsCard {
                            SettingsRow(icon: "folder.fill", title: "Tu música",
                                        subtitle: "\(library.tracks.count) canciones. Están en Archivos › En mi iPhone › JYVEN › Music.")
                            ImportButton()
                                .padding(.top, 8)
                        }

                        SettingsCard {
                            SettingsRow(icon: "person.fill", title: "Desarrollado por",
                                        subtitle: "Juan Miguel Ortiz Morales")
                            SettingsRow(icon: "phone.fill", title: "Número de contacto",
                                        subtitle: "55624207")
                            SettingsRow(icon: "info.circle.fill", title: "Versión",
                                        subtitle: "JYVEN 1.1.3")
                        }

                        BottomSpacer()
                    }
                    .padding(.horizontal, 24)
                }
            }
    }
}

struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}

struct SettingsRow: View {
    @EnvironmentObject var themes: ThemeStore
    let icon: String
    let title: String
    let subtitle: String
    var chevron = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(themes.theme.cardIconColor)
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.08), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.inter(18, .semibold)).tracking(-0.4)
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.inter(15, .regular))
                    .foregroundStyle(Palette.secondaryText)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            if chevron {
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText)
            }
        }
    }
}

// MARK: - Cola: guardar como playlist

struct SaveQueueButton: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var playlists: PlaylistStore
    @State private var asking = false
    @State private var name = ""

    var body: some View {
        Button {
            name = "Mi cola"
            asking = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "text.badge.plus")
                Text("Guardar")
            }
            .font(.inter(15, .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 38)
            .background(Color.white.opacity(0.16), in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .alert("Guardar cola como playlist", isPresented: $asking) {
            TextField("Nombre", text: $name)
            Button("Guardar") {
                let clean = name.trimmingCharacters(in: .whitespaces)
                let ids = ([player.current].compactMap { $0 } + player.upNext).map { $0.id }
                playlists.add(Playlist(name: clean.isEmpty ? "Mi cola" : clean, trackIDs: ids, pending: []))
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se guardará la canción actual y las que siguen.")
        }
    }
}

// MARK: - Letra: herramientas, pantalla completa y búsqueda manual

struct LyricsToolbar: View {
    @AppStorage("lyricsSize") private var size = 32.0
    let onSearch: () -> Void
    let onFull: () -> Void

    private func pill(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold))
            Text(text).font(.inter(14, .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).frame(height: 38)
        .background(Color.white.opacity(0.16), in: Capsule())
    }

    var body: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Tamaño del texto", selection: $size) {
                    Text("Pequeño").tag(24.0)
                    Text("Mediano").tag(32.0)
                    Text("Grande").tag(40.0)
                    Text("Enorme").tag(48.0)
                }
            } label: {
                pill("textformat.size", "Tamaño")
            }
            Button(action: onSearch) { pill("magnifyingglass", "Buscar") }
                .buttonStyle(PressScaleStyle())
            Button(action: onFull) { pill("arrow.up.left.and.arrow.down.right", "Completa") }
                .buttonStyle(PressScaleStyle())
            Spacer(minLength: 0)
        }
    }
}

/// Letra a pantalla completa con controles mínimos.
struct LyricsFullScreen: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var lyrics: LyricsStore
    @Environment(\.dismiss) private var dismiss
    @State private var tint: Color = Palette.glow

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            LinearGradient(
                stops: [.init(color: tint, location: 0),
                        .init(color: tint.opacity(0.6), location: 0.5),
                        .init(color: Color.black, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    if let t = player.current {
                        ArtworkView(track: t, size: 52, radius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.title).font(.inter(18, .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(t.artist.isEmpty ? "Artista desconocido" : t.artist)
                                .font(.inter(15)).foregroundStyle(Color.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.18), in: Circle())
                    }
                    .buttonStyle(PressScaleStyle())
                }
                .padding(.horizontal, 22)
                .padding(.top, 16)

                LyricsPanel(lyrics: lyrics)
                    .padding(.horizontal, 26)
                    .frame(maxHeight: .infinity)

                HStack(spacing: 46) {
                    SkipButton(forward: false, size: 30, action: { player.previous() })
                    Button { Haptics.tap(); player.toggle() } label: {
                        PlayPauseIcon(isPlaying: player.isPlaying, size: 40)
                    }
                    SkipButton(forward: true, size: 30, action: { player.next() })
                }
                .foregroundStyle(.white)
                .buttonStyle(PressScaleStyle())
                .padding(.bottom, 34)
            }
        }
        .preferredColorScheme(.dark)
        .task(id: player.current?.id) {
            guard let t = player.current else { return }
            if let img = await ArtworkCache.shared.image(for: t, size: 60), let c = img.coverTint() {
                tint = Color(c)
            } else {
                tint = fallbackTint(for: t)
            }
        }
    }
}

/// Búsqueda manual de la letra en LRCLIB.
struct LyricsSearchSheet: View {
    @EnvironmentObject var lyrics: LyricsStore
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.dismiss) private var dismiss
    let track: Track

    @State private var title = ""
    @State private var artist = ""
    @State private var results: [LyricCandidate] = []
    @State private var loading = false
    @State private var searched = false

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Buscar letra")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                field("Título", text: $title)
                field("Artista", text: $artist)

                Button { Task { await search() } } label: {
                    Text("Buscar")
                        .font(.inter(18, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(themes.theme.bright, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                if loading {
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, 10)
                } else if searched && results.isEmpty {
                    Text("No encontré letras con esos datos. Prueba con otro título o sin el artista.")
                        .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                }

                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(results) { r in
                            Button {
                                lyrics.saveCustom(r.synced ?? r.plain ?? "", for: track)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(r.title).font(.inter(17, .semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text(r.artist).font(.inter(14)).foregroundStyle(Palette.secondaryText).lineLimit(1)
                                    }
                                    Spacer(minLength: 8)
                                    VStack(alignment: .trailing, spacing: 3) {
                                        if r.synced != nil {
                                            Text("Sincronizada").font(.inter(12, .bold)).foregroundStyle(themes.theme.bright)
                                        }
                                        if r.duration > 0 {
                                            Text(String(format: "%d:%02d", Int(r.duration) / 60, Int(r.duration) % 60))
                                                .font(.inter(13)).foregroundStyle(Palette.secondaryText)
                                        }
                                    }
                                }
                                .padding(14)
                                .background(Color.white.opacity(0.07),
                                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .onAppear {
            if title.isEmpty && artist.isEmpty {
                title = track.title
                artist = track.primaryArtist == "Artista desconocido" ? "" : track.primaryArtist
                Task { await search() }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.inter(14, .semibold)).foregroundStyle(Palette.secondaryText)
            TextField("", text: text)
                .font(.inter(17)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 48)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func search() async {
        loading = true
        results = await lyrics.candidates(title: title, artist: artist)
        loading = false
        searched = true
    }
}


// MARK: - Botón de saltar canción (como Apple Music)

/// Al tocarlo aparece un círculo claro detrás del icono y el icono se encoge un poco.
struct SkipPressStyle: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.22))
                .frame(width: size * 1.7, height: size * 1.7)
                .scaleEffect(configuration.isPressed ? 1 : 0.55)
                .opacity(configuration.isPressed ? 1 : 0)
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.86 : 1)
        }
        .animation(.easeOut(duration: 0.2), value: configuration.isPressed)
    }
}

struct SkipButton: View {
    let forward: Bool
    let size: CGFloat
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: forward ? "forward.fill" : "backward.fill")
                .font(.system(size: size))
        }
        .buttonStyle(SkipPressStyle(size: size))
    }
}

// MARK: - Estrella de favorito con "pop" como en Apple Music

struct StarButton: View {
    let isFavorite: Bool
    let action: () -> Void
    @State private var pop = false

    var body: some View {
        Button {
            action()
            withAnimation(.spring(response: 0.18, dampingFraction: 0.5)) { pop = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { pop = false }
            }
        } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white)
                .scaleEffect(pop ? 1.45 : 1)
                .rotationEffect(.degrees(pop && !isFavorite ? -12 : (pop ? 12 : 0)))
        }
        .buttonStyle(PressScaleStyle())
    }
}


// MARK: - Orden de las canciones en Inicio

enum HomeSort: String, CaseIterable, Identifiable {
    case recent, title, artist, duration, mostPlayed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent: return "Recién añadidas"
        case .title: return "Alfabético"
        case .artist: return "Artista (A–Z)"
        case .duration: return "Duración"
        case .mostPlayed: return "Más escuchadas"
        }
    }

    var icon: String {
        switch self {
        case .recent: return "clock"
        case .title: return "textformat.abc"
        case .artist: return "music.mic"
        case .duration: return "timer"
        case .mostPlayed: return "flame"
        }
    }
}


// MARK: - Menú de los 3 puntos (no se redibuja con cada segundo de la canción)

/// El menú se separa en su propia vista y solo se vuelve a dibujar si cambia el temporizador.
/// Así no parpadean sus iconos mientras la canción avanza.
struct TrackMenu: View, Equatable {
    let player: PlayerService          // sin observar a propósito
    let sleepOn: Bool
    @Binding var showShare: Bool
    @Binding var showEdit: Bool
    @Binding var showAddPlaylist: Bool
    @Binding var showEQ: Bool
    @Binding var showLyricSearch: Bool
    @Binding var showCoverSearch: Bool

    static func == (a: TrackMenu, b: TrackMenu) -> Bool { a.sleepOn == b.sleepOn }

    var body: some View {
        Menu {
            Button("Compartir", systemImage: "square.and.arrow.up") { showShare = true }
            Button("Editar información", systemImage: "pencil") { showEdit = true }
            Button("Añadir a playlist", systemImage: "text.badge.plus") { showAddPlaylist = true }
            Menu {
                ForEach([15, 30, 45, 60, 90], id: \.self) { m in
                    Button("\(m) minutos") { player.setSleep(minutes: m) }
                }
                Button("Al terminar la canción") { player.sleepAfterTrack() }
                if sleepOn {
                    Button("Desactivar", role: .destructive) { player.cancelSleep() }
                }
            } label: {
                Label("Temporizador", systemImage: "moon.zzz")
            }
            Button("Ecualizador", systemImage: "slider.vertical.3") { showEQ = true }
            Menu {
                Button("Buscar letra", systemImage: "text.quote") { showLyricSearch = true }
                Button("Buscar carátula", systemImage: "photo") { showCoverSearch = true }
            } label: {
                Label("Buscar", systemImage: "magnifyingglass")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
        }
    }
}
