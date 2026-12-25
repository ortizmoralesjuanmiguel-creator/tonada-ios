import SwiftUI
import MediaPlayer
import AVFoundation

/// Copia una canción de Apple Music (descargada y sin protección) a un archivo propio.
/// Primero intenta copiar sin recodificar (muy rápido) y, si no se puede, recodifica.
func exportAppleAsset(_ source: URL, to dest: URL) async -> Bool {
    let asset = AVURLAsset(url: source)
    for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
        try? FileManager.default.removeItem(at: dest)
        session.outputURL = dest
        session.outputFileType = .m4a
        await session.export()
        if session.status == .completed { return true }
    }
    try? FileManager.default.removeItem(at: dest)
    return false
}

struct AppleSong: Identifiable {
    let id: UInt64
    let item: MPMediaItem
    let title: String
    let artist: String
    let album: String
    let year: Int?
    let duration: Double
    let local: Bool

    var key: String { title.lowercased() + "|" + artist.lowercased() }
}

@MainActor
final class AppleSongsModel: ObservableObject {
    enum Phase { case loading, denied, ready, importing }

    @Published var phase: Phase = .loading
    @Published var songs: [AppleSong] = []
    @Published var have: Set<String> = []
    @Published var selected: Set<UInt64> = []
    @Published var done = 0
    @Published var total = 0
    @Published var summary: String?
    private var cancelled = false

    func start(library: LibraryStore) async {
        let status = await withCheckedContinuation { (c: CheckedContinuation<MPMediaLibraryAuthorizationStatus, Never>) in
            MPMediaLibrary.requestAuthorization { c.resume(returning: $0) }
        }
        guard status == .authorized else { phase = .denied; return }
        let items = MPMediaQuery.songs().items ?? []
        let list: [AppleSong] = await Task.detached(priority: .userInitiated) {
            items.map { it in
                AppleSong(
                    id: it.persistentID, item: it,
                    title: it.title ?? "Sin título", artist: it.artist ?? "",
                    album: it.albumTitle ?? "",
                    year: it.releaseDate.map { Calendar.current.component(.year, from: $0) },
                    duration: it.playbackDuration,
                    local: it.assetURL != nil && !it.hasProtectedAsset)
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }.value
        songs = list
        refreshHave(library)
        phase = .ready
    }

    func refreshHave(_ library: LibraryStore) {
        have = Set(library.tracks.map { $0.title.lowercased() + "|" + $0.artist.lowercased() })
    }

    func canPick(_ s: AppleSong) -> Bool { s.local && !have.contains(s.key) }

    func toggle(_ s: AppleSong) {
        guard canPick(s) else { return }
        if selected.contains(s.id) { selected.remove(s.id) } else { selected.insert(s.id) }
    }

    func cancel() { cancelled = true }

    func run(library: LibraryStore) async {
        let todo = songs.filter { selected.contains($0.id) && canPick($0) }
        guard !todo.isEmpty else { return }
        phase = .importing
        done = 0
        total = todo.count
        summary = nil
        cancelled = false

        // Los nombres de archivo se reservan antes para que dos canciones iguales no choquen.
        var reserved = Set<String>()
        var jobs: [(AppleSong, String, URL)] = []
        for s in todo {
            let base = s.artist.isEmpty ? s.title : "\(s.artist) - \(s.title)"
            var r = library.freshMusicFile(base: base, ext: "m4a")
            var n = 2
            while reserved.contains(r.name) {
                r = library.freshMusicFile(base: "\(base) \(n)", ext: "m4a")
                n += 1
            }
            reserved.insert(r.name)
            jobs.append((s, r.name, r.url))
        }

        var batch: [LibraryStore.NewTrack] = []
        var failed = 0
        var next = 0
        var inFlight = 0

        await withTaskGroup(of: LibraryStore.NewTrack?.self) { group in
            while true {
                while inFlight < 4, next < jobs.count, !cancelled {
                    let (song, name, url) = jobs[next]
                    next += 1
                    inFlight += 1
                    let item = song.item
                    let source = item.assetURL
                    let title = song.title, artist = song.artist, album = song.album
                    let year = song.year, duration = song.duration
                    group.addTask {
                        guard let source, await exportAppleAsset(source, to: url) else { return nil }
                        let cover = item.artwork?
                            .image(at: CGSize(width: 800, height: 800))?
                            .jpegData(compressionQuality: 0.9)
                        return LibraryStore.NewTrack(
                            fileName: name, title: title, artist: artist,
                            album: album.isEmpty ? nil : album, year: year,
                            duration: duration, cover: cover)
                    }
                }
                guard inFlight > 0, let result = await group.next() else { break }
                inFlight -= 1
                done += 1
                if let t = result {
                    batch.append(t)
                    if batch.count >= 8 {
                        library.registerBatch(batch)
                        batch = []
                    }
                } else {
                    failed += 1
                }
            }
        }
        if !batch.isEmpty { library.registerBatch(batch) }

        let ok = done - failed
        summary = "Se añadieron \(ok) canciones."
            + (failed > 0 ? " \(failed) no se pudieron copiar." : "")
        selected = []
        refreshHave(library)
        phase = .ready
    }
}

struct AppleSongsSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = AppleSongsModel()
    @State private var query = ""

    private var shown: [AppleSong] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return model.songs }
        return model.songs.filter {
            $0.title.lowercased().contains(q) || $0.artist.lowercased().contains(q)
                || $0.album.lowercased().contains(q)
        }
    }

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

                switch model.phase {
                case .loading:
                    ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, 40)
                    Spacer()
                case .denied:
                    Text("No tengo permiso para leer tu música. Ve a Ajustes del iPhone → JYVEN Music y activa «Contenido multimedia y Apple Music».")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                        .lineSpacing(4)
                    Spacer()
                case .importing:
                    Spacer()
                    VStack(spacing: 14) {
                        Text("Copiando \(min(model.done + 1, model.total)) de \(model.total)…")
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
            .padding(.horizontal, 24)
        }
        .task { await model.start(library: library) }
        .interactiveDismissDisabled(model.phase == .importing)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = model.summary {
                Text(s).font(.inter(16, .semibold)).foregroundStyle(themes.theme.bright)
            }
            FieldBox {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.secondaryText)
                    TextField("", text: $query,
                              prompt: Text("Buscar en Apple Music").foregroundColor(Palette.secondaryText))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
            }
            HStack {
                Button {
                    let pickable = shown.filter { model.canPick($0) }
                    let all = Set(pickable.map { $0.id })
                    if all.isSubset(of: model.selected) {
                        model.selected.subtract(all)
                    } else {
                        model.selected.formUnion(all)
                    }
                } label: {
                    Text("Seleccionar todo")
                        .font(.inter(16, .semibold)).foregroundStyle(themes.theme.bright)
                }
                .buttonStyle(PressScaleStyle())
                Spacer()
                Text("\(model.songs.count) canciones")
                    .font(.inter(14, .medium)).foregroundStyle(Palette.secondaryText)
            }
            if model.songs.isEmpty {
                Text("No encontré canciones en tu iPhone.")
                    .font(.inter(17)).foregroundStyle(.white)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { song in row(song) }
                }
            }
            .scrollDismissesKeyboard(.interactively)

            Button {
                Task { await model.run(library: library) }
            } label: {
                Text(model.selected.isEmpty ? "Elige canciones"
                     : "Añadir \(model.selected.count) canciones")
                    .font(.inter(18, .bold))
                    .foregroundStyle(model.selected.isEmpty ? Palette.secondaryText : Color.black)
                    .frame(maxWidth: .infinity).frame(height: 56)
                    .background(model.selected.isEmpty ? Palette.field : themes.theme.bright, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(model.selected.isEmpty)
            .padding(.bottom, 8)
        }
    }

    private func row(_ song: AppleSong) -> some View {
        let picked = model.selected.contains(song.id)
        let have = model.have.contains(song.key)
        return Button { model.toggle(song) } label: {
            HStack(spacing: 14) {
                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(picked ? themes.theme.bright : Color.white.opacity(0.35))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.title)
                        .font(.inter(17, .semibold)).tracking(-0.3)
                        .foregroundStyle(.white).lineLimit(1)
                    Text(song.artist.isEmpty ? "Artista desconocido" : song.artist)
                        .font(.inter(14, .medium))
                        .foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 8)
                if have {
                    Text("Ya está").font(.inter(13, .semibold)).foregroundStyle(Palette.secondaryText)
                } else if !song.local {
                    Text("No disponible").font(.inter(13, .semibold)).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(.vertical, 10)
            .opacity(model.canPick(song) ? 1 : 0.45)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
