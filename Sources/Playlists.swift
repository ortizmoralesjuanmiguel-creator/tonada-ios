import SwiftUI
import MediaPlayer
import AVFoundation
import UIKit

// MARK: - Modelo

struct PendingSong: Codable, Hashable {
    var title: String
    var artist: String
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var trackIDs: [UUID]
    var pending: [PendingSong]
}

@MainActor
final class PlaylistStore: ObservableObject {
    @Published private(set) var playlists: [Playlist] = []

    private let file = Storage.docs.appendingPathComponent("playlists.json")

    init() {
        if let data = try? Data(contentsOf: file),
           let list = try? JSONDecoder().decode([Playlist].self, from: data) {
            playlists = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(playlists) {
            try? data.write(to: file, options: .atomic)
        }
    }

    func add(_ playlist: Playlist) {
        playlists.insert(playlist, at: 0)
        save()
    }

    func remove(_ playlist: Playlist) {
        playlists.removeAll { $0.id == playlist.id }
        save()
    }

    /// Crea una playlist vacía (o con las canciones dadas).
    @discardableResult
    func create(name: String, trackIDs: [UUID] = []) -> Playlist {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let pl = Playlist(name: clean.isEmpty ? "Nueva playlist" : clean, trackIDs: trackIDs, pending: [])
        playlists.insert(pl, at: 0)
        save()
        return pl
    }

    func rename(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = clean
        save()
    }

    func addTracks(_ ids: [UUID], to id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        for t in ids where !playlists[i].trackIDs.contains(t) { playlists[i].trackIDs.append(t) }
        save()
    }

    /// Fija el orden de las canciones de una playlist.
    func setOrder(_ ids: [UUID], for id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs = ids
        save()
    }

    func removeTrack(_ trackID: UUID, from id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].trackIDs.removeAll { $0 == trackID }
        save()
    }

    /// Une las playlists de una copia de seguridad (sin repetir las que ya existen).
    func restore(_ list: [Playlist]) {
        for p in list where !playlists.contains(where: { $0.id == p.id }) { playlists.append(p) }
        save()
    }

    func tracks(in playlist: Playlist, library: LibraryStore) -> [Track] {
        playlist.trackIDs.compactMap { id in library.tracks.first { $0.id == id } }
    }
}

// MARK: - Importador de Apple Music

struct ApplePlaylistInfo: Identifiable {
    let id: UInt64
    let name: String
    let count: Int
    let playlist: MPMediaPlaylist
}

@MainActor
final class AppleMusicImporter: ObservableObject {
    enum Phase { case idle, denied, ready, importing }

    @Published var phase: Phase = .idle
    @Published var items: [ApplePlaylistInfo] = []
    @Published var progress: Double = 0
    @Published var currentName = ""
    @Published var summary: String?

    func start() async {
        let status = await withCheckedContinuation { (c: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
            MPMediaLibrary.requestAuthorization { c.resume(returning: $0) }
        }
        guard status == .authorized else { phase = .denied; return }
        let collections = MPMediaQuery.playlists().collections ?? []
        items = collections.compactMap { col in
            guard let pl = col as? MPMediaPlaylist else { return nil }
            let name = pl.name ?? "Playlist"
            return ApplePlaylistInfo(id: pl.persistentID, name: name, count: pl.items.count, playlist: pl)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        phase = .ready
    }

    func run(_ info: ApplePlaylistInfo, library: LibraryStore, store: PlaylistStore) async {
        phase = .importing
        progress = 0
        summary = nil
        currentName = info.name

        let songs = info.playlist.items
        var ids: [UUID] = []
        var pending: [PendingSong] = []
        var copied = 0

        for (i, item) in songs.enumerated() {
            progress = Double(i) / Double(max(songs.count, 1))
            let title = item.title ?? "Sin título"
            let artist = item.artist ?? ""
            let duration = item.playbackDuration

            if let found = library.existing(title: title, artist: artist, duration: duration) {
                ids.append(found.id)
                continue
            }

            if let source = item.assetURL, !item.hasProtectedAsset {
                let target = library.freshMusicFile(
                    base: artist.isEmpty ? title : "\(artist) - \(title)", ext: "m4a")
                if await export(source, to: target.url) {
                    let cover = item.artwork?
                        .image(at: CGSize(width: 600, height: 600))?
                        .jpegData(compressionQuality: 0.9)
                    let track = library.register(fileName: target.name, title: title,
                                                 artist: artist, duration: duration, cover: cover,
                                                 album: item.albumTitle,
                                                 year: item.releaseDate.map { Calendar.current.component(.year, from: $0) })
                    ids.append(track.id)
                    copied += 1
                    continue
                }
                try? FileManager.default.removeItem(at: target.url)
            }
            pending.append(PendingSong(title: title, artist: artist))
        }

        store.add(Playlist(name: info.name, trackIDs: ids, pending: pending))
        progress = 1
        summary = "«\(info.name)»: \(ids.count) canciones en tu biblioteca"
            + (pending.isEmpty ? "." : " y \(pending.count) que no se pudieron copiar.")
        phase = .ready
    }

    private func export(_ source: URL, to dest: URL) async -> Bool {
        await exportAppleAsset(source, to: dest)
    }
}

// MARK: - Pantallas

struct PlaylistsScreen: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: PlaylistStore
    @EnvironmentObject var library: LibraryStore
    @State private var showImport = false
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button { newName = ""; showNew = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus.circle.fill")
                            Text("Nueva playlist")
                                .font(.inter(17, .bold)).tracking(-0.3)
                            Spacer()
                        }
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18).frame(height: 54)
                        .background(themes.theme.accent, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle())

                    Button { showImport = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.and.arrow.down")
                            Text("Importar desde Apple Music")
                                .font(.inter(17, .bold)).tracking(-0.3)
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18).frame(height: 54)
                        .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressScaleStyle())

                    if store.playlists.isEmpty {
                        Text("Todavía no tienes playlists. Crea una con el botón de arriba o impórtalas desde Apple Music.")
                            .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                            .padding(.top, 6)
                    }

                    ForEach(store.playlists) { pl in
                        NavigationLink(value: LibraryDest.playlist(pl.id)) {
                            HStack(spacing: 14) {
                                PlaylistCover(tracks: store.tracks(in: pl, library: library), size: 58, playlistID: pl.id)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pl.name)
                                        .font(.inter(19, .semibold)).tracking(-0.5)
                                        .foregroundStyle(.white).lineLimit(1)
                                    Text("\(store.tracks(in: pl, library: library).count) canciones"
                                         + (pl.pending.isEmpty ? "" : " · \(pl.pending.count) pendientes"))
                                        .font(.inter(15, .medium))
                                        .foregroundStyle(Palette.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(Palette.secondaryText)
                            }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    BottomSpacer()
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
            }
        }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showImport) {
            AppleMusicImportSheet()
        }
        .alert("Nueva playlist", isPresented: $showNew) {
            TextField("Nombre", text: $newName)
            Button("Crear") { store.create(name: newName) }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Ponle un nombre. Después podrás añadirle canciones.")
        }
    }
}

struct PlaylistDetailScreen: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: PlaylistStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let id: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var editing = false

    private var playlist: Playlist? { store.playlists.first { $0.id == id } }
    @State private var showCoverEditor = false

    private func editableCover(_ list: [Track]) -> some View {
        PlaylistCover(tracks: list, size: 150, radius: 22, playlistID: id)
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "pencil")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.black.opacity(0.6), in: Circle())
                    .padding(8)
            }
            .onTapGesture { showCoverEditor = true }
            .frame(maxWidth: .infinity)
            .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
            .padding(.top, 4)
            .sheet(isPresented: $showCoverEditor) { PlaylistCoverEditor(id: id) }
    }

    var body: some View {
        ZStack {
            Backdrop()
            if let pl = playlist {
                let list = store.tracks(in: pl, library: library)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if list.isEmpty {
                            editableCover(list)
                        }
                        if !list.isEmpty {
                            editableCover(list)

                            HStack(spacing: 10) {
                                Button {
                                    if let first = list.first { player.play(first, in: list) }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "play.fill")
                                        Text("Reproducir").font(.inter(17, .bold))
                                    }
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(themes.theme.accent, in: Capsule())
                                }
                                .buttonStyle(PressScaleStyle())

                                Button {
                                    guard let first = list.randomElement() else { return }
                                    if !player.shuffle { player.setShuffle(true) }
                                    player.play(first, in: list)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "shuffle")
                                        Text("Aleatorio").font(.inter(17, .bold))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(Palette.card, in: Capsule())
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }

                        Button { showAdd = true } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "plus")
                                Text("Añadir canciones").font(.inter(17, .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .background(Palette.card, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())

                        if list.isEmpty && pl.pending.isEmpty {
                            Text("Esta playlist está vacía. Toca «Añadir canciones» para elegir de tu biblioteca.")
                                .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                        }

                        if editing {
                            // Modo de reordenar: arrastra las líneas de la derecha o quita con el círculo rojo.
                            List {
                                ForEach(list) { t in
                                    HStack(spacing: 12) {
                                        ArtworkView(track: t, size: 46, radius: 6)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(t.title)
                                                .font(.inter(16, .regular)).tracking(-0.3)
                                                .foregroundStyle(.white).lineLimit(1)
                                            Text(t.artist.isEmpty ? "Artista desconocido" : t.artist)
                                                .font(.inter(13, .regular))
                                                .foregroundStyle(Color.white.opacity(0.6)).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                                }
                                .onMove { source, destination in
                                    var ids = list.map { $0.id }
                                    ids.move(fromOffsets: source, toOffset: destination)
                                    store.setOrder(ids, for: pl.id)
                                }
                                .onDelete { offsets in
                                    for i in offsets { store.removeTrack(list[i].id, from: pl.id) }
                                }
                            }
                            .listStyle(.plain)
                            .scrollContentBackground(.hidden)
                            .environment(\.editMode, .constant(.active))
                            .scrollDisabled(true)
                            .frame(height: CGFloat(list.count) * 54 + 12)
                        } else {
                            ForEach(list) { t in
                                TrackRow(track: t, list: list, compact: true)
                            }
                        }

                        if !pl.pending.isEmpty {
                            SectionTitle(text: "No copiadas")
                                .padding(.top, 10)
                            Text("Estas canciones están en la nube o protegidas por Apple Music y no se pueden copiar. Toca una para copiar su nombre y pégalo en Buscar para bajarla con tu bot.")
                                .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                                .lineSpacing(3)
                            ForEach(pl.pending, id: \.self) { song in
                                Button {
                                    UIPasteboard.general.string = song.artist.isEmpty
                                        ? song.title : "\(song.artist) \(song.title)"
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(song.title)
                                                .font(.inter(17, .semibold))
                                                .foregroundStyle(.white).lineLimit(1)
                                            Text(song.artist.isEmpty ? "Artista desconocido" : song.artist)
                                                .font(.inter(14, .medium))
                                                .foregroundStyle(Palette.secondaryText).lineLimit(1)
                                        }
                                        Spacer()
                                        Image(systemName: "doc.on.doc")
                                            .foregroundStyle(Palette.secondaryText)
                                    }
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }

                        Button(role: .destructive) {
                            store.remove(pl)
                            dismiss()
                        } label: {
                            Text("Eliminar playlist")
                                .font(.inter(16, .semibold))
                                .foregroundStyle(.red)
                                .frame(maxWidth: .infinity).frame(height: 48)
                        }
                        .padding(.top, 10)

                        BottomSpacer()
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                }
            }
        }
        .navigationTitle(playlist?.name ?? "Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { showAdd = true } label: {
                        Label("Añadir canciones", systemImage: "plus")
                    }
                    Button {
                        renameText = playlist?.name ?? ""
                        showRename = true
                    } label: {
                        Label("Cambiar nombre", systemImage: "pencil")
                    }
                    Button { withAnimation { editing.toggle() } } label: {
                        Label(editing ? "Terminar" : "Reordenar o quitar", systemImage: "arrow.up.arrow.down")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showAdd) { PlaylistTracksSheet(playlistID: id) }
        .alert("Cambiar nombre", isPresented: $showRename) {
            TextField("Nombre", text: $renameText)
            Button("Guardar") { store.rename(id, to: renameText) }
            Button("Cancelar", role: .cancel) {}
        }
    }
}

struct AppleMusicImportSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: PlaylistStore
    @StateObject private var importer = AppleMusicImporter()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Apple Music")
                        .font(.inter(30, .bold)).tracking(-1)
                        .foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                switch importer.phase {
                case .idle:
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, 40)
                case .denied:
                    Text("No tengo permiso para leer tu música. Ve a Ajustes del iPhone → JYVEN Music y activa «Contenido multimedia y Apple Music».")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                        .lineSpacing(4)
                case .importing:
                    VStack(spacing: 14) {
                        Text("Importando «\(importer.currentName)»…")
                            .font(.inter(18, .semibold)).foregroundStyle(.white)
                        ProgressView(value: importer.progress).tint(themes.theme.bright)
                        Text("No cierres la app hasta que termine.")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 40)
                case .ready:
                    if let s = importer.summary {
                        Text(s)
                            .font(.inter(16, .semibold)).foregroundStyle(themes.theme.accent)
                    }
                    Text("Elige la playlist que quieres traer. Solo se pueden copiar las canciones que están descargadas en tu iPhone y sin protección.")
                        .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                        .lineSpacing(3)
                    if importer.items.isEmpty {
                        Text("No encontré playlists en tu iPhone.")
                            .font(.inter(17)).foregroundStyle(.white)
                    }
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(importer.items) { info in
                                Button {
                                    Task { await importer.run(info, library: library, store: store) }
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(info.name)
                                                .font(.inter(18, .semibold)).tracking(-0.4)
                                                .foregroundStyle(.white).lineLimit(1)
                                            Text("\(info.count) canciones")
                                                .font(.inter(14, .medium))
                                                .foregroundStyle(Palette.secondaryText)
                                        }
                                        Spacer()
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 26))
                                            .foregroundStyle(themes.theme.accent)
                                    }
                                    .padding(.horizontal, 16).frame(height: 66)
                                    .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
        .task { await importer.start() }
        .interactiveDismissDisabled(importer.phase == .importing)
    }
}


/// Portada de una playlist: un mosaico de 4 carátulas, o la de la primera canción.
struct PlaylistCover: View {
    let tracks: [Track]
    let size: CGFloat
    var radius: CGFloat = 14
    var playlistID: UUID? = nil
    @ObservedObject private var covers = PlaylistCovers.shared

    var body: some View {
        Group {
            if let pid = playlistID, covers.hasCustom(pid) {
                CustomPlaylistCover(id: pid, size: size, radius: radius)
            } else if tracks.count >= 4 {
                let h = size / 2
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        ArtworkView(track: tracks[0], size: h, radius: 0)
                        ArtworkView(track: tracks[1], size: h, radius: 0)
                    }
                    HStack(spacing: 0) {
                        ArtworkView(track: tracks[2], size: h, radius: 0)
                        ArtworkView(track: tracks[3], size: h, radius: 0)
                    }
                }
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            } else {
                ArtworkView(track: tracks.first, size: size, radius: radius)
            }
        }
    }
}
