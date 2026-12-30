import SwiftUI
import UIKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Modo ahorro de batería

enum LowPower {
    /// Con el ahorro activo no hay animaciones, ni crossfade, ni búsquedas de portadas o álbumes en internet,
    /// ni análisis de volumen.
    /// Activo si lo enciendes tú, o si el iPhone está en modo de ahorro de energía (y lo dejas en automático).
    static var isOn: Bool {
        let d = UserDefaults.standard
        if d.bool(forKey: "lowPower") { return true }
        let auto = d.object(forKey: "autoLowPower") as? Bool ?? true
        return auto && ProcessInfo.processInfo.isLowPowerModeEnabled
    }
}

// MARK: - Vibración

enum Haptics {
    static var isOn: Bool = UserDefaults.standard.object(forKey: "hapticsOn") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "hapticsOn") }
    }

    @MainActor
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isOn else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}

// MARK: - Volumen parejo entre canciones

enum Loudness {
    static var isOn: Bool = UserDefaults.standard.object(forKey: "normalizeVolume") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "normalizeVolume") }
    }
    private static let key = "loudnessGains"

    /// Ganancia a aplicar a una canción para que suene a un volumen parecido al de las demás.
    static func gain(for url: URL) async -> Double {
        if LowPower.isOn { return 1 }
        let name = url.lastPathComponent
        let cache = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        if let g = cache[name] { return g }
        let g = await Task.detached(priority: .utility) { measure(url) }.value
        var fresh = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        fresh[name] = g
        UserDefaults.standard.set(fresh, forKey: key)
        return g
    }

    /// Mide unos 20 segundos del medio de la canción (nivel medio y pico).
    private static func measure(_ url: URL) -> Double {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first,
              let reader = try? AVAssetReader(asset: asset) else { return 1 }
        let total = asset.duration.seconds
        if total.isFinite, total > 25 {
            let start = max(0, total / 2 - 10)
            reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                           duration: CMTime(seconds: 20, preferredTimescale: 600))
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(out) else { return 1 }
        reader.add(out)
        guard reader.startReading() else { return 1 }

        var sum = 0.0
        var count = 0.0
        var peak = 0.0
        while let buffer = out.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length > 1 else { continue }
            var data = Data(count: length)
            let ok = data.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress else { return false }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length,
                                                  destination: base) == kCMBlockBufferNoErr
            }
            guard ok else { continue }
            data.withUnsafeBytes { raw in
                let samples = raw.bindMemory(to: Int16.self)
                for s in samples {
                    let v = Double(s) / 32768
                    sum += v * v
                    if abs(v) > peak { peak = abs(v) }
                }
                count += Double(samples.count)
            }
        }
        guard count > 2000 else { return 1 }
        let rms = (sum / count).squareRoot()
        guard rms > 0.002 else { return 1 }
        var gain = 0.16 / rms
        if peak > 0.01, peak * gain > 0.97 { gain = 0.97 / peak }
        return min(2.0, max(0.4, gain))
    }
}

// MARK: - Copia de seguridad

struct LibraryBackup: Codable {
    var version = 1
    var tracks: [Track]
    var playlists: [Playlist]
}

// MARK: - Opciones de Ajustes: batería, volumen y vibración

struct OptionsCard: View {
    @EnvironmentObject var themes: ThemeStore
    @AppStorage("lowPower") private var lowPower = false
    @AppStorage("autoLowPower") private var autoLowPower = true
    @State private var normalize = Loudness.isOn
    @State private var haptics = Haptics.isOn

    var body: some View {
        SettingsCard {
                Toggle(isOn: $lowPower) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Modo ahorro de batería")
                            .font(.inter(18, .semibold)).foregroundStyle(.white)
                        Text("Quita las animaciones y las búsquedas en internet de portadas y álbumes, y no usa crossfade. La música suena igual.")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    }
                }
                .toggleStyle(JSwitchStyle())
                .padding(.bottom, 10)

                Toggle(isOn: $autoLowPower) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Activar solo con el ahorro del iPhone")
                            .font(.inter(18, .semibold)).foregroundStyle(.white)
                        Text("Cuando el iPhone entra en modo de ahorro de energía (el icono amarillo de la batería), este modo se enciende solo, y se apaga cuando él sale.")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    }
                }
                .toggleStyle(JSwitchStyle())
                .padding(.bottom, 10)

                Toggle(isOn: $normalize) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Igualar volumen")
                            .font(.inter(18, .semibold)).foregroundStyle(.white)
                        Text("Las canciones muy fuertes o muy bajas suenan parecido. Se aplica a las canciones que empiecen desde ahora.")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    }
                }
                .toggleStyle(JSwitchStyle())
                .onChange(of: normalize) { Loudness.isOn = $0 }

                Toggle(isOn: $haptics) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Vibración suave")
                            .font(.inter(18, .semibold)).foregroundStyle(.white)
                        Text("Una pequeña vibración al tocar play, pausa, siguiente y anterior.")
                            .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    }
                }
                .toggleStyle(JSwitchStyle())
                .onChange(of: haptics) { Haptics.isOn = $0 }
                .padding(.top, 10)
            }
    }
}

// MARK: - Herramientas (hoja con todas)

struct ToolsSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var showDupes = false
    @State private var showCovers = false
    @State private var showBackup = false

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Herramientas")
                            .font(.inter(30, .bold)).tracking(-1).foregroundStyle(.white)
                        Spacer()
                        RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                    }
                    .padding(.top, 20)

                    SettingsCard {
                        toolRow("square.on.square", "Canciones duplicadas",
                                "Busca las repetidas y borra las que sobran.") { showDupes = true }
                        toolRow("photo.on.rectangle", "Buscar portadas que faltan",
                                "Las busca en internet para las canciones sin carátula.") { showCovers = true }
                        toolRow("externaldrive.fill", "Copia de seguridad",
                                "Guarda o recupera tus playlists, favoritas y datos de las canciones.") { showBackup = true }
                    }

                    BottomSpacer()
                }
                .padding(.horizontal, 24)
            }
        }
        .sheet(isPresented: $showDupes) { DuplicatesSheet() }
        .sheet(isPresented: $showCovers) { CoverFinderSheet() }
        .sheet(isPresented: $showBackup) { BackupSheet() }
    }

    private func toolRow(_ icon: String, _ title: String, _ subtitle: String,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SettingsRow(icon: icon, title: title, subtitle: subtitle, chevron: true)
        }
        .buttonStyle(PressScaleStyle())
    }
}

// MARK: - Selección de varias canciones (mantén pulsada una canción)

final class SelectionModel: ObservableObject {
    @Published var active = false
    @Published var ids = Set<UUID>()

    func start(_ id: UUID) { ids = [id]; active = true }

    func toggle(_ id: UUID) {
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        if ids.isEmpty { active = false }
    }

    func clear() { ids.removeAll(); active = false }
}

/// Barra de abajo que aparece al seleccionar canciones: editar, playlist o borrar.
struct SelectionBar: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @EnvironmentObject var selection: SelectionModel
    @State private var showFields = false
    @State private var showPlaylist = false
    @State private var confirmDelete = false

    var body: some View {
        VStack(spacing: 0) {
            if selection.active {
                VStack(spacing: 10) {
                    HStack {
                        Text(selection.ids.count == 1 ? "1 seleccionada" : "\(selection.ids.count) seleccionadas")
                            .font(.inter(16, .bold)).foregroundStyle(.white)
                        Spacer()
                        Button("Cancelar") { selection.clear() }
                            .font(.inter(15, .semibold))
                            .foregroundStyle(themes.theme.accent)
                    }
                    HStack(spacing: 10) {
                        actionButton("Editar", "pencil", themes.theme.bright, .black) { showFields = true }
                        actionButton("Playlist", "text.badge.plus", Palette.card, .white) { showPlaylist = true }
                        actionButton("Borrar", "trash", Color.red.opacity(0.85), .white) { confirmDelete = true }
                    }
                }
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1))
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: selection.active)
        .sheet(isPresented: $showFields) {
            BatchFieldsSheet(ids: Array(selection.ids)) { selection.clear() }
        }
        .sheet(isPresented: $showPlaylist, onDismiss: { selection.clear() }) {
            AddToPlaylistSheet(trackIDs: Array(selection.ids))
        }
        .confirmationDialog("¿Borrar \(selection.ids.count) canciones de tu biblioteca?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                for t in library.tracks where selection.ids.contains(t.id) {
                    player.stopIfPlaying(t)
                    library.remove(t)
                }
                selection.clear()
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borran también los archivos del iPhone. No se puede deshacer.")
        }
    }

    private func actionButton(_ title: String, _ icon: String, _ bg: Color, _ fg: Color,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title).font(.inter(16, .bold))
            }
            .foregroundStyle(fg)
            .frame(maxWidth: .infinity).frame(height: 48)
            .background(bg, in: Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct BatchFieldsSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    let ids: [UUID]
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var artist = ""
    @State private var album = ""
    @State private var year = ""

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(ids.count) canciones")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)
                Text("Lo que dejes vacío no se cambia.")
                    .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                field("Artista", text: $artist)
                field("Álbum", text: $album)
                field("Año", text: $year, numbers: true)
                Button {
                    apply()
                    dismiss()
                    onDone()
                } label: {
                    Text("Aplicar a todas")
                        .font(.inter(17, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(themes.theme.accent, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
    }

    private func field(_ title: String, text: Binding<String>, numbers: Bool = false) -> some View {
        FieldBox {
            TextField("", text: text, prompt: Text(title).foregroundColor(Palette.secondaryText))
                .keyboardType(numbers ? .numberPad : .default)
                .autocorrectionDisabled()
        }
    }

    private func apply() {
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = album.trimmingCharacters(in: .whitespacesAndNewlines)
        let y = Int(year.trimmingCharacters(in: .whitespaces))
        for id in ids {
            guard let t = library.tracks.first(where: { $0.id == id }) else { continue }
            if let updated = library.update(id, title: t.title,
                                            artist: a.isEmpty ? t.artist : a,
                                            album: b.isEmpty ? t.album : b,
                                            year: y ?? t.year,
                                            customCover: false) {
                player.refresh(updated)
            }
        }

        // Si les pusiste el mismo álbum a varias canciones, todas comparten la misma carátula.
        guard ids.count > 1, !b.isEmpty else { return }
        let tracks = ids.compactMap { id in library.tracks.first(where: { $0.id == id }) }
        Task { @MainActor in
            var data: Data?
            for t in tracks {
                if let img = await ArtworkCache.shared.image(for: t, size: 900),
                   let d = img.jpegData(compressionQuality: 0.92) { data = d; break }
            }
            guard let data else { return }
            for t in tracks {
                ArtworkCache.shared.setCustomCover(data, for: t)
                if let u = library.update(t.id, title: t.title, artist: t.artist, album: t.album,
                                          year: t.year, customCover: true) {
                    player.refresh(u)
                }
            }
        }
    }
}

// MARK: - Duplicadas

struct DuplicatesSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var removed = 0

    private static func norm(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private var groups: [[Track]] {
        var map: [String: [Track]] = [:]
        for t in library.tracks {
            let key = Self.norm(t.title) + "|" + Self.norm(t.primaryArtist)
            map[key, default: []].append(t)
        }
        return map.values.filter { $0.count > 1 }.sorted { $0[0].title < $1[0].title }
    }

    /// De cada grupo se queda la de mejor calidad (más kbps) y, si empatan, la más antigua.
    private func keeper(_ g: [Track]) -> Track {
        g.sorted {
            let a = $0.kbps ?? 0, b = $1.kbps ?? 0
            if a != b { return a > b }
            return $0.addedAt < $1.addedAt
        }[0]
    }

    var body: some View {
        let list = groups
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Duplicadas")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                if list.isEmpty {
                    Text(removed > 0 ? "Listo, borré \(removed) canciones repetidas." : "No encontré canciones repetidas.")
                        .font(.inter(17)).foregroundStyle(Palette.secondaryText)
                    Spacer()
                } else {
                    Text("\(list.count) canciones repetidas. Se queda la de mejor calidad de cada una.")
                        .font(.inter(15)).foregroundStyle(Palette.secondaryText)
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(Array(list.enumerated()), id: \.offset) { _, g in
                                let keep = keeper(g)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(keep.title)
                                        .font(.inter(17, .semibold)).foregroundStyle(.white).lineLimit(1)
                                    ForEach(g) { t in
                                        HStack {
                                            Image(systemName: t.id == keep.id ? "checkmark.circle.fill" : "xmark.circle")
                                                .foregroundStyle(t.id == keep.id ? themes.theme.accent : AnyShapeStyle(Color.red))
                                            Text("\(t.format)" + (t.kbps.map { " · \($0) kbps" } ?? ""))
                                                .font(.inter(14, .medium))
                                                .foregroundStyle(Palette.secondaryText)
                                            Spacer()
                                            Text(t.id == keep.id ? "Se queda" : "Se borra")
                                                .font(.inter(13, .semibold))
                                                .foregroundStyle(Palette.secondaryText)
                                        }
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            }
                        }
                    }
                    Button { confirm = true } label: {
                        Text("Borrar las que sobran")
                            .font(.inter(17, .bold)).foregroundStyle(.white)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.red.opacity(0.85), in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 24)
        }
        .confirmationDialog("¿Borrar las canciones repetidas?", isPresented: $confirm,
                            titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                for g in groups {
                    let keep = keeper(g)
                    for t in g where t.id != keep.id {
                        player.stopIfPlaying(t)
                        library.remove(t)
                        removed += 1
                    }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borran los archivos repetidos del iPhone. No se puede deshacer.")
        }
    }
}

// MARK: - Buscar portadas que faltan

struct CoverFinderSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var running = false
    @State private var done = 0
    @State private var found = 0
    @State private var missing = 0
    @State private var finished = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Portadas")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { job?.cancel(); dismiss() }
                }
                .padding(.top, 20)

                Text("Busca en internet la carátula de las canciones que no tienen. Las que ya tienen no se tocan.")
                    .font(.inter(16)).foregroundStyle(Palette.secondaryText).lineSpacing(3)

                if running || finished {
                    ProgressView(value: Double(done), total: Double(max(library.tracks.count, 1)))
                        .tint(themes.theme.bright)
                    Text("\(done) de \(library.tracks.count) revisadas · \(found) nuevas · \(missing) sin encontrar")
                        .font(.inter(15, .medium)).foregroundStyle(.white)
                }
                if finished {
                    Text("Listo.").font(.inter(17, .bold)).foregroundStyle(themes.theme.accent)
                }

                Button {
                    start()
                } label: {
                    Text(running ? "Buscando…" : (finished ? "Buscar otra vez" : "Empezar"))
                        .font(.inter(17, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(running ? AnyShapeStyle(Color.white.opacity(0.35)) : themes.theme.accent, in: Capsule())
                }
                .disabled(running)
                .buttonStyle(PressScaleStyle())
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
        .onDisappear { job?.cancel() }
    }

    private func start() {
        running = true; finished = false
        done = 0; found = 0; missing = 0
        let tracks = library.tracks
        job = Task {
            for t in tracks {
                if Task.isCancelled { break }
                let result = await ArtworkCache.shared.ensureCover(for: t)
                if result == 1 { found += 1 }
                if result == 2 { missing += 1 }
                done += 1
                // Se espera un poco tras cada búsqueda en internet para no saturar el servicio.
                if result != 0 { try? await Task.sleep(nanoseconds: 1_200_000_000) }
            }
            running = false
            finished = !Task.isCancelled
        }
    }
}

// MARK: - Copia de seguridad

struct BackupSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var store: PlaylistStore
    @Environment(\.dismiss) private var dismiss
    @State private var shareURL: URL?
    @State private var showImporter = false
    @State private var message = ""

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Copia de seguridad")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                Text("Guarda un archivo con tus playlists, favoritas y los datos de tus canciones (artista, álbum, año). Las canciones en sí ya están en Archivos › En mi iPhone › JYVEN Music, así que no van dentro de la copia.")
                    .font(.inter(16)).foregroundStyle(Palette.secondaryText).lineSpacing(3)

                Button { export() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                        Text("Guardar copia").font(.inter(17, .bold))
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(themes.theme.accent, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                Button { showImporter = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.down")
                        Text("Recuperar copia").font(.inter(17, .bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Palette.card, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                if !message.isEmpty {
                    Text(message)
                        .font(.inter(16, .semibold)).foregroundStyle(themes.theme.accent)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        }
        .sheet(isPresented: Binding(get: { shareURL != nil }, set: { if !$0 { shareURL = nil } })) {
            if let url = shareURL { ActivityView(url: url) }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let backup = try? JSONDecoder().decode(LibraryBackup.self, from: data) else {
                message = "Ese archivo no es una copia de JYVEN."
                return
            }
            let n = library.restore(backup.tracks)
            store.restore(backup.playlists)
            message = "Listo: recuperé \(n) canciones y \(backup.playlists.count) playlists."
        }
    }

    private func export() {
        let backup = LibraryBackup(tracks: library.tracks, playlists: store.playlists)
        guard let data = try? JSONEncoder().encode(backup) else { return }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("JYVEN copia \(f.string(from: Date())).json")
        do {
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            message = "No pude crear el archivo."
        }
    }
}


// MARK: - Buscar la carátula de una sola canción

struct CoverCandidate: Identifiable, Hashable {
    let id: String          // dirección de la imagen pequeña
    let title: String
    let artist: String
    var small: URL? { URL(string: id) }
    /// La misma imagen en tamaño grande.
    var large: URL? { URL(string: id.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")) }
}

struct CoverSearchSheet: View {
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: PlayerService
    @Environment(\.dismiss) private var dismiss
    let track: Track

    @State private var term = ""
    @State private var results: [CoverCandidate] = []
    @State private var loading = false
    @State private var searched = false
    @State private var saving = false
    @State private var showWeb = false

    var body: some View {
        ZStack {
            Color(white: 0.09).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Buscar carátula")
                        .font(.inter(28, .bold)).tracking(-1).foregroundStyle(.white)
                    Spacer()
                    RoundIconButton(systemName: "xmark", size: 44) { dismiss() }
                }
                .padding(.top, 20)

                FieldBox {
                    HStack(spacing: 10) {
                        TextField("", text: $term,
                                  prompt: Text("Artista y canción").foregroundColor(Palette.secondaryText))
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                    }
                }

                Button { Task { await search() } } label: {
                    Text("Buscar")
                        .font(.inter(18, .bold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(themes.theme.accent, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())

                if loading || saving {
                    HStack(spacing: 10) {
                        ProgressView().tint(.white)
                        Text(saving ? "Guardando…" : "Buscando…")
                            .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                    }
                } else if searched && results.isEmpty {
                    Text("No encontré carátulas. Prueba con otro texto, por ejemplo solo el nombre del artista.")
                        .font(.inter(16)).foregroundStyle(Palette.secondaryText)
                }

                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                        ForEach(results) { r in
                            Button { Task { await choose(r) } } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    AsyncImage(url: r.small) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        Color.white.opacity(0.08)
                                    }
                                    .frame(minWidth: 100, minHeight: 100)
                                    .aspectRatio(1, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    Text(r.title)
                                        .font(.inter(12, .semibold)).foregroundStyle(.white).lineLimit(1)
                                    Text(r.artist)
                                        .font(.inter(11)).foregroundStyle(Palette.secondaryText).lineLimit(1)
                                }
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.96))
                            .disabled(saving)
                        }
                    }
                }
                Button { showWeb = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "safari")
                        Text("Buscar desde el navegador")
                    }
                    .font(.inter(17, .bold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(Color.white.opacity(0.14), in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.bottom, 10)
            }
            .padding(.horizontal, 22)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .sheet(isPresented: $showWeb) {
            CoverWebSheet(track: track,
                          term: term.isEmpty ? track.title : term,
                          onDone: { dismiss() })
        }
        .onAppear {
            if term.isEmpty {
                term = [track.primaryArtist == "Artista desconocido" ? "" : track.primaryArtist, track.title]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                Task { await search() }
            }
        }
    }

    private func search() async {
        let text = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        loading = true
        defer { loading = false; searched = true }
        var comps = URLComponents(string: "https://itunes.apple.com/search")
        comps?.queryItems = [
            URLQueryItem(name: "term", value: text),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "30")
        ]
        guard let url = comps?.url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = json["results"] as? [[String: Any]] else {
            results = []
            return
        }
        var seen = Set<String>()
        var found: [CoverCandidate] = []
        for item in list {
            guard let art = item["artworkUrl100"] as? String, seen.insert(art).inserted else { continue }
            found.append(CoverCandidate(id: art,
                                        title: item["collectionName"] as? String ?? (item["trackName"] as? String ?? ""),
                                        artist: item["artistName"] as? String ?? ""))
        }
        results = found
    }

    private func choose(_ r: CoverCandidate) async {
        guard let url = r.large ?? r.small else { return }
        saving = true
        defer { saving = false }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              UIImage(data: data) != nil else { return }
        ArtworkCache.shared.setCustomCover(data, for: track)
        if let current = library.tracks.first(where: { $0.id == track.id }),
           let updated = library.update(current.id, title: current.title, artist: current.artist,
                                        album: current.album, year: current.year, customCover: true) {
            player.refresh(updated)
        }
        dismiss()
    }
}
