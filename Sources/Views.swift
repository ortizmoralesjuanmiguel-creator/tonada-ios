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
    @State private var tab: AppTab = .home
    @State private var showNowPlaying = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.background.ignoresSafeArea()

            ZStack {
                HomeView(goTo: { tab = $0 }).tabLayer(tab == .home)
                BotTab().tabLayer(tab == .search)
                LibraryView().tabLayer(tab == .library)
                SettingsView().tabLayer(tab == .settings)
            }

            VStack(spacing: 10) {
                if player.current != nil {
                    MiniPlayer(onTap: { showNowPlaying = true })
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                TabPill(selection: $tab)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            .ignoresSafeArea(.keyboard)
        }
        .animation(.easeInOut(duration: 0.22), value: player.current?.id)
        .sheet(isPresented: $showNowPlaying) {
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
        (.settings, "gearshape", "gearshape.fill")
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
                .buttonStyle(.plain)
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
    @State private var message: String?

    var body: some View {
        Button { show = true } label: {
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
        .buttonStyle(.plain)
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
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let goTo: (AppTab) -> Void

    private var recent: [Track] { Array(library.tracks.prefix(12)) }
    private var favorites: [Track] { library.tracks.filter { $0.isFavorite } }

    var body: some View {
        ZStack {
            Backdrop(glow: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    HStack {
                        Image(systemName: "music.note")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(accent)
                        ScreenTitle(text: "Inicio")
                        Spacer()
                        ImportButton()
                    }
                    .padding(.top, 14)

                    if library.tracks.isEmpty {
                        EmptyHomeCard(goTo: goTo)
                    } else {
                        if !favorites.isEmpty {
                            VStack(alignment: .leading, spacing: 16) {
                                SectionTitle(text: "Tus favoritas")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 16) {
                                        ForEach(favorites) { t in
                                            Button { player.play(t, in: favorites) } label: {
                                                VStack(alignment: .leading, spacing: 8) {
                                                    ArtworkView(track: t, size: 150, radius: 22)
                                                    Text(t.title)
                                                        .font(.inter(16, .semibold))
                                                        .foregroundStyle(.white)
                                                        .lineLimit(1)
                                                        .frame(width: 150, alignment: .leading)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 18) {
                            Button { goTo(.library) } label: {
                                HStack {
                                    SectionTitle(text: "Añadidas recientemente")
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(.white.opacity(0.8))
                                }
                            }
                            .buttonStyle(.plain)

                            ForEach(recent) { t in
                                TrackRow(track: t, list: library.tracks)
                            }
                        }
                    }

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
    }
}

struct EmptyHomeCard: View {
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
                        .background(accent, in: Capsule())
                }
                .buttonStyle(.plain)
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
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let track: Track
    let list: [Track]

    var body: some View {
        let isCurrent = player.current?.id == track.id

        HStack(spacing: 8) {
            Button { player.play(track, in: list) } label: {
                HStack(spacing: 16) {
                    ArtworkView(track: track, size: 64, radius: 14)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(track.title)
                            .font(.inter(19, .semibold)).tracking(-0.5)
                            .foregroundStyle(isCurrent ? accent : Color.white)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            if track.isFavorite {
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(accent)
                            }
                            Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                                .font(.inter(16, .medium)).tracking(-0.3)
                                .foregroundStyle(Palette.secondaryText)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button { player.play(track, in: list) } label: {
                    Label("Reproducir", systemImage: "play.fill")
                }
                Button { library.toggleFavorite(track) } label: {
                    Label(track.isFavorite ? "Quitar de favoritas" : "Añadir a favoritas",
                          systemImage: track.isFavorite ? "heart.slash" : "heart")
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
                    .frame(width: 32, height: 44)
            }
        }
    }
}

// MARK: - Biblioteca

enum LibraryDest: Hashable {
    case songs, favorites, artists, imported, recent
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
        case .artists, .playlists, .playlist: return library.tracks
        case .artist(let name): return library.tracks.filter { artistName($0) == name }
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
                    VStack(alignment: .leading, spacing: 20) {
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
                                TrackRow(track: t, list: results)
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 14) {
                                NavigationLink(value: LibraryDest.songs) {
                                    StatCard(title: "Canciones", count: library.tracks.count,
                                             art: library.tracks.first)
                                }
                                NavigationLink(value: LibraryDest.favorites) {
                                    StatCard(title: "Favoritas", count: tracks(for: .favorites).count,
                                             art: tracks(for: .favorites).first)
                                }
                                NavigationLink(value: LibraryDest.artists) {
                                    StatCard(title: "Artistas", count: artistCount, art: nil)
                                }
                                NavigationLink(value: LibraryDest.imported) {
                                    StatCard(title: "Importadas", count: tracks(for: .imported).count,
                                             art: tracks(for: .imported).first)
                                }
                            }
                            .buttonStyle(.plain)
                            NavigationLink(value: LibraryDest.playlists) {
                                StatCard(title: "Playlists", count: playlists.playlists.count,
                                         art: nil, wide: true)
                            }
                            .buttonStyle(.plain)
                            NavigationLink(value: LibraryDest.recent) {
                                StatCard(title: "Añadidas recientemente", count: library.tracks.count,
                                         art: library.tracks.first, wide: true)
                            }
                            .buttonStyle(.plain)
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
                    TrackListScreen(title: "Canciones", tracks: tracks(for: dest))
                case .favorites:
                    TrackListScreen(title: "Favoritas", tracks: tracks(for: dest))
                case .imported:
                    TrackListScreen(title: "Importadas", tracks: tracks(for: dest))
                case .recent:
                    TrackListScreen(title: "Añadidas recientemente", tracks: tracks(for: dest))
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

    /// Se vuelve a leer de la biblioteca para reflejar favoritos y borrados.
    private var live: [Track] {
        let ids = Set(tracks.map { $0.id })
        return library.tracks.filter { ids.contains($0.id) }
    }

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if live.isEmpty {
                        Text("No hay canciones aquí todavía.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    }
                    ForEach(live) { t in
                        TrackRow(track: t, list: live)
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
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
                        .buttonStyle(.plain)
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .navigationTitle("Artistas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
    }
}

// MARK: - Mini reproductor

struct MiniPlayer: View {
    @EnvironmentObject var player: PlayerService
    let onTap: () -> Void

    var body: some View {
        if let track = player.current {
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
                Button { player.toggle() } label: {
                    PlayPauseIcon(isPlaying: player.isPlaying, size: 30)
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(PressScaleStyle())
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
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
        v.tintColor = .white
        v.activeTintColor = .white
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

struct NowPlayingView: View {
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var tint: Color = Palette.glow
    @State private var showQueue = false
    @State private var showLyrics = false
    @StateObject private var lyrics = LyricsStore()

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
                        .init(color: tint.opacity(0.55), location: 0.45),
                        .init(color: Color.black, location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: tint)
        }
        .task(id: player.current?.id) { await updateTint() }
        .onReceive(NotificationCenter.default.publisher(for: .coverUpdated)) { _ in
            Task { await updateTint() }
        }
        .task(id: "\(showLyrics)-\(player.current?.id.uuidString ?? "")") {
            if showLyrics, let t = player.current {
                await lyrics.load(for: t)
            }
        }
        .sheet(isPresented: $showQueue) {
            QueueSheet()
        }
        .presentationDragIndicator(.hidden)
    }

    /// Color de fondo tomado de la carátula, como en la app original.
    private func updateTint() async {
        guard let t = player.current else { return }
        guard let img = await ArtworkCache.shared.image(for: t),
              let avg = img.averageColor() else {
            if player.current?.id == t.id { tint = Palette.glow }
            return
        }
        var h: CGFloat = 0, sat: CGFloat = 0, br: CGFloat = 0, al: CGFloat = 0
        avg.getHue(&h, saturation: &sat, brightness: &br, alpha: &al)
        let adjusted = UIColor(hue: h, saturation: min(1, max(sat, 0.25) * 1.15),
                               brightness: min(0.72, max(0.42, br)), alpha: 1)
        if player.current?.id == t.id { tint = Color(adjusted) }
    }

    private func content(track: Track, size: CGSize) -> some View {
        let side = max(120, min(size.width - 48, size.height * 0.40))
        let isFavorite = library.tracks.first { $0.id == track.id }?.isFavorite ?? false

        return VStack(spacing: 0) {
            Capsule().fill(Color.white.opacity(0.35)).frame(width: 44, height: 5)
                .padding(.top, 10)

            if showLyrics {
                // Modo letra: cabecera pequeña y la letra ocupando toda la pantalla.
                HStack(spacing: 14) {
                    ArtworkView(track: track, size: 56, radius: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.inter(19, .bold)).tracking(-0.5)
                            .foregroundStyle(.white).lineLimit(1)
                        Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                            .font(.inter(15, .medium))
                            .foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)

                LyricsPanel(lyrics: lyrics)
                    .padding(.horizontal, 24)
                    .frame(maxHeight: .infinity)

                VStack(spacing: 10) {
                    RoundIconButton(systemName: "chevron.up", size: 38) { showLyrics = false }
                    RoundIconButton(systemName: isFavorite ? "heart.fill" : "heart", size: 38) {
                        library.toggleFavorite(track)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 24)
                .padding(.bottom, 6)
            } else {
                Spacer(minLength: 12)

                ArtworkView(track: track, size: side, radius: 32)
                    .shadow(color: .black.opacity(0.45), radius: 24, y: 12)

                Spacer(minLength: 20)

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(track.title)
                                .font(.inter(30, .bold)).tracking(-1)
                                .foregroundStyle(.white)
                                .lineLimit(1).minimumScaleFactor(0.6)
                            Text(track.format)
                                .font(.inter(13, .semibold))
                                .foregroundStyle(Color.white.opacity(0.7))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Color.white.opacity(0.5), lineWidth: 1.5))
                                .fixedSize()
                        }
                        Text(track.artist.isEmpty ? "Artista desconocido" : track.artist)
                            .font(.inter(22, .semibold)).tracking(-0.6)
                            .foregroundStyle(Palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    RoundIconButton(systemName: isFavorite ? "heart.fill" : "heart", size: 52) {
                        library.toggleFavorite(track)
                    }
                    RoundIconButton(systemName: "chevron.down", size: 52) { dismiss() }
                }
                .padding(.horizontal, 24)

                Spacer(minLength: 16)
            }

            VStack(spacing: 6) {
                Slider(
                    value: Binding(
                        get: { scrubbing ? scrubValue : player.currentTime },
                        set: { scrubbing = true; scrubValue = $0 }
                    ),
                    in: 0...max(player.duration, 1),
                    onEditingChanged: { editing in
                        if editing {
                            scrubValue = player.currentTime
                            scrubbing = true
                        } else {
                            player.seek(to: scrubValue)
                            // Esperamos un instante para que el reproductor ya esté en la nueva posición.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                scrubbing = false
                            }
                        }
                    }
                )
                .tint(.white)
                HStack {
                    Text(formatTime(scrubbing ? scrubValue : player.currentTime))
                    Spacer()
                    Text(formatTime(player.duration))
                }
                .font(.inter(15, .medium))
                .foregroundStyle(Color.white.opacity(0.85))
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 12)

            HStack(spacing: 0) {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 44))
                }
                .frame(maxWidth: .infinity)
                Button { player.toggle() } label: {
                    PlayPauseIcon(isPlaying: player.isPlaying, size: 64)
                }
                .buttonStyle(PressScaleStyle())
                .frame(maxWidth: .infinity)
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 44))
                }
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(.white)
            .buttonStyle(.plain)
            .padding(.horizontal, 24)

            Spacer(minLength: 16)

            HStack(spacing: 10) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondaryText)
                SystemVolumeSlider().frame(maxWidth: .infinity).frame(height: 34)
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.secondaryText)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 10)

            HStack {
                HStack(spacing: 6) {
                    RoutePickerButton().frame(width: 28, height: 28)
                    Text("Salida de audio")
                        .font(.inter(15, .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16).frame(height: 44)
                .background(Palette.chip, in: Capsule())
                Spacer(minLength: 8)
                HStack(spacing: 0) {
                    if !showLyrics {
                        Button { showLyrics = true } label: {
                            Image(systemName: "quote.bubble")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 56, height: 44)
                        }
                        .buttonStyle(.plain)
                        Rectangle().fill(Color.white.opacity(0.25)).frame(width: 1, height: 22)
                    }
                    Button { showQueue = true } label: {
                        Image(systemName: "list.bullet")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 44)
                    }
                    .buttonStyle(.plain)
                }
                .background(Palette.chip, in: Capsule())
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
    }
}

struct LyricsPanel: View {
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
                        .font(.inter(26, .bold)).tracking(-0.7)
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
                            .font(.inter(32, .bold)).tracking(-1)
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

struct QueueSheet: View {
    @EnvironmentObject var player: PlayerService

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    SectionTitle(text: "Cola de reproducción")
                        .padding(.top, 24)
                    ForEach(player.queue) { t in
                        TrackRow(track: t, list: player.queue)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 30)
            }
        }
    }
}

// MARK: - Ajustes

struct SettingsView: View {
    @EnvironmentObject var telegram: TelegramService
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var providers: ProviderStore

    var body: some View {
        NavigationStack {
            ZStack {
                Backdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ScreenTitle(text: "Ajustes").padding(.top, 14)

                        SettingsCard {
                            NavigationLink {
                                ProvidersView()
                            } label: {
                                SettingsRow(icon: "paperplane.fill", title: "Proveedores de música",
                                            subtitle: telegram.botUsername.isEmpty
                                                ? "Ningún bot configurado"
                                                : "@" + ProviderStore.clean(telegram.botUsername),
                                            chevron: true)
                            }
                            .buttonStyle(.plain)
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
                            SettingsRow(icon: "folder.fill", title: "Tu música",
                                        subtitle: "\(library.tracks.count) canciones. Están en Archivos › En mi iPhone › SpotyFast › Music.")
                            ImportButton()
                                .padding(.top, 8)
                        }

                        SettingsCard {
                            SettingsRow(icon: "person.fill", title: "Desarrollado por",
                                        subtitle: "Juan Miguel Ortiz Morales")
                            SettingsRow(icon: "phone.fill", title: "Número de contacto",
                                        subtitle: "55 62 42 07")
                        }

                        BottomSpacer()
                    }
                    .padding(.horizontal, 24)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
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
    let icon: String
    let title: String
    let subtitle: String
    var chevron = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(accent)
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
