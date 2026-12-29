import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Estado compartido de una descarga (se lee desde otros hilos)

/// Lo que ya hay descargado de un archivo de Telegram. TDLib lo va escribiendo de principio a fin.
final class StreamState: @unchecked Sendable {
    private let lock = NSLock()
    private var path = ""
    private var prefix = 0
    private var total = 0
    private var finalPath: String?

    init(total: Int) { self.total = total }

    func update(path: String, prefix: Int, total: Int) {
        lock.lock(); defer { lock.unlock() }
        self.path = path
        self.prefix = prefix
        if total > 0 { self.total = total }
    }

    func finish(finalPath: String) {
        lock.lock(); defer { lock.unlock() }
        self.finalPath = finalPath
        if total == 0 { total = prefix }
    }

    func snapshot() -> (path: String, prefix: Int, total: Int, finalPath: String?) {
        lock.lock(); defer { lock.unlock() }
        return (path, prefix, total, finalPath)
    }
}

// MARK: - Lector para reproducir lo que ya se descargó

/// Le da a AVPlayer los bytes que ya están descargados; si pide más de la cuenta, espera a que lleguen.
final class StreamLoader: NSObject, AVAssetResourceLoaderDelegate {
    let queue = DispatchQueue(label: "jyven.stream")
    private let state: StreamState
    private let contentType: String
    private var pending: [AVAssetResourceLoadingRequest] = []
    private var pumping = false

    init(state: StreamState, ext: String) {
        self.state = state
        self.contentType = StreamLoader.type(for: ext)
        super.init()
    }

    private static func type(for ext: String) -> String {
        switch ext.lowercased() {
        case "m4a", "mp4", "aac": return "com.apple.m4a-audio"
        case "flac": return "org.xiph.flac"
        case "wav", "wave": return "com.microsoft.waveform-audio"
        case "mp3", "": return "public.mp3"
        default: return UTType(filenameExtension: ext)?.identifier ?? "public.mp3"
        }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        pending.append(loadingRequest)
        process()
        startPump()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        pending.removeAll { $0 === loadingRequest }
    }

    private func startPump() {
        guard !pumping, !pending.isEmpty else { return }
        pumping = true
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.pump() }
    }

    private func pump() {
        pumping = false
        process()
        startPump()
    }

    private func process() {
        let snap = state.snapshot()
        let total = snap.total
        let available = snap.finalPath != nil ? total : snap.prefix
        let path = snap.finalPath ?? snap.path
        guard total > 0 else { return }

        var finished: [AVAssetResourceLoadingRequest] = []
        for req in pending {
            if let info = req.contentInformationRequest {
                info.contentType = contentType
                info.contentLength = Int64(total)
                info.isByteRangeAccessSupported = true
            }
            guard let dr = req.dataRequest else {
                req.finishLoading()
                finished.append(req)
                continue
            }
            var offset = Int(dr.currentOffset)
            let end = dr.requestsAllDataToEndOfResource ? total : min(total, Int(dr.requestedOffset) + dr.requestedLength)
            let limit = min(end, available)
            if offset < limit, !path.isEmpty, let handle = FileHandle(forReadingAtPath: path) {
                try? handle.seek(toOffset: UInt64(offset))
                if let data = try? handle.read(upToCount: min(limit - offset, 512 * 1024)), !data.isEmpty {
                    dr.respond(with: data)
                    offset += data.count
                }
                try? handle.close()
            }
            if offset >= end {
                req.finishLoading()
                finished.append(req)
            }
        }
        if !finished.isEmpty { pending.removeAll { r in finished.contains { $0 === r } } }
    }
}

// MARK: - Centro de descargas

/// Canciones que se están descargando: aparecen ya en la biblioteca y se pueden escuchar a medias.
@MainActor
final class DownloadCenter: ObservableObject {
    static let shared = DownloadCenter()

    /// Progreso (0 a 1) de cada canción que se está descargando.
    @Published private(set) var progress: [UUID: Double] = [:]
    private var states: [UUID: StreamState] = [:]
    private var loaders: [UUID: StreamLoader] = [:]
    private var exts: [UUID: String] = [:]
    private var fileIds: [UUID: Int] = [:]
    private(set) var boosted: Set<UUID> = []
    /// Lo pone TelegramService: sube la prioridad de descarga de un archivo.
    var boost: ((Int) -> Void)?

    func isDownloading(_ id: UUID) -> Bool { progress[id] != nil }

    func begin(_ id: UUID, total: Int, ext: String, fileId: Int) -> StreamState {
        let state = StreamState(total: total)
        states[id] = state
        fileIds[id] = fileId
        exts[id] = ext
        progress[id] = 0
        return state
    }

    func setProgress(_ id: UUID, _ value: Double) {
        guard progress[id] != nil else { return }
        progress[id] = min(1, max(0, value))
    }

    func end(_ id: UUID) {
        progress[id] = nil
        // El lector sigue vivo mientras el reproductor lo use; aquí solo se suelta la referencia.
        states[id] = nil
        exts[id] = nil
        fileIds[id] = nil
        boosted.remove(id)
        loaders[id] = nil
    }

    /// La canción que suena pasa por delante de las demás descargas.
    func prioritize(_ id: UUID) {
        guard let fileId = fileIds[id] else { return }
        boosted.insert(id)
        boost?(fileId)
    }

    /// Material para reproducir una canción que aún se está descargando.
    func asset(for track: Track) -> AVURLAsset? {
        guard let state = states[track.id] else { return nil }
        let loader = loaders[track.id] ?? StreamLoader(state: state, ext: exts[track.id] ?? "mp3")
        loaders[track.id] = loader
        guard let url = URL(string: "jyven-stream://\(track.id.uuidString)") else { return nil }
        let asset = AVURLAsset(url: url)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        // El reproductor se queda con el lector hasta que cambie de canción.
        objc_setAssociatedObject(asset, &streamLoaderKey, loader, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return asset
    }
}

private var streamLoaderKey: UInt8 = 0

// MARK: - Indicador sobre la carátula

/// Círculo de progreso que se ve encima de la carátula mientras la canción se descarga.
struct DownloadRing: View {
    let trackID: UUID?
    let size: CGFloat
    @ObservedObject private var center = DownloadCenter.shared

    var body: some View {
        if let id = trackID, let p = center.progress[id] {
            ZStack {
                Color.black.opacity(0.5)
                Circle()
                    .stroke(Color.white.opacity(0.25), lineWidth: max(2, size * 0.05))
                    .padding(size * 0.22)
                Circle()
                    .trim(from: 0, to: max(0.02, p))
                    .stroke(Color.white, style: StrokeStyle(lineWidth: max(2, size * 0.05), lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(size * 0.22)
                if size >= 56 {
                    Text("\(Int(p * 100))")
                        .font(.system(size: size * 0.2, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .allowsHitTesting(false)
        }
    }
}
