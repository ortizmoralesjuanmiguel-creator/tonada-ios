import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit

/// Se crea fuera del actor principal: iOS pide la imagen desde otro hilo.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    let square = squareFit(image)
    return MPMediaItemArtwork(boundsSize: square.size) { _ in square }
}

/// La pantalla de bloqueo muestra la carátula cuadrada. Si la imagen no lo es (por ejemplo una miniatura
/// ancha), se centra completa sobre un fondo oscuro para que no se recorte, como en Apple Music.
private func squareFit(_ image: UIImage) -> UIImage {
    let w = image.size.width, h = image.size.height
    guard w > 0, h > 0, abs(w - h) / max(w, h) > 0.02 else { return image }
    let side = max(w, h)
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
    return renderer.image { ctx in
        UIColor.black.setFill()
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        // Fondo: la misma imagen ampliada y oscurecida.
        let fillScale = side / min(w, h)
        let bw = w * fillScale, bh = h * fillScale
        image.draw(in: CGRect(x: (side - bw) / 2, y: (side - bh) / 2, width: bw, height: bh), blendMode: .normal, alpha: 0.35)
        image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
    }
}

enum RepeatMode: Int {
    case off, all, one
}

@MainActor
final class PlayerService: ObservableObject {
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int? {
        didSet {
            if let i = index, queue.indices.contains(i) {
                let id = queue[i].id
                if manualNext.remove(id) != nil { manualOrder.removeAll { $0.id == id } }
            }
        }
    }
    /// Canciones puestas a mano con "reproducir a continuación" que aún no han sonado.
    private var manualNext: Set<UUID> = []
    private var manualOrder: [Track] = []
    @Published private(set) var isPlaying = false
    /// El tiempo va en su propio objeto: así solo se redibuja la barra de progreso (y la letra),
    /// y no el resto de pantallas ni los menús, que parpadeaban con cada segundo.
    let clock = PlayerClock()
    private(set) var currentTime: Double {
        get { clock.currentTime }
        set { clock.currentTime = newValue }
    }
    @Published private(set) var duration: Double = 0

    @Published var repeatMode: RepeatMode {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "playerRepeat") }
    }
    @Published var autoplay: Bool {
        didSet { UserDefaults.standard.set(autoplay, forKey: "playerAutoplay") }
    }
    @Published var crossfade: Bool {
        didSet { UserDefaults.standard.set(crossfade, forKey: "playerCrossfade") }
    }
    @Published private(set) var shuffle = false

    /// La biblioteca completa: se usa para seguir con canciones cuando se acaba la cola.
    var libraryProvider: (() -> [Track])?

    private var player = AVPlayer()
    private var observedPlayer: AVPlayer?
    private var timeObserver: Any?
    private var originalQueue: [Track] = []
    private var crossfading = false
    private var fadeTimer: Timer?
    private var fadeOutgoing: AVPlayer?
    private let fadeSeconds = 6.0
    private var endObserver: NSObjectProtocol?
    private var seekToken = 0
    private var lastTick: Double?
    private var inBackground = false

    // Temporizador para dormir
    @Published private(set) var sleepEnd: Date?
    @Published private(set) var sleepAtTrackEnd = false
    private var sleepTask: Task<Void, Never>?

    func setSleep(minutes: Int) {
        cancelSleep()
        sleepEnd = Date().addingTimeInterval(Double(minutes) * 60)
        let nanos = UInt64(minutes) * 60 * 1_000_000_000
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled else { return }
            await self?.fadeOutAndPause()
        }
    }

    func sleepAfterTrack() {
        cancelSleep()
        sleepAtTrackEnd = true
    }

    func cancelSleep() {
        sleepTask?.cancel()
        sleepTask = nil
        sleepEnd = nil
        sleepAtTrackEnd = false
    }

    private func fadeOutAndPause() async {
        sleepEnd = nil
        sleepTask = nil
        let p = player
        for step in stride(from: 9, through: 0, by: -1) {
            p.volume = Float(step) / 10
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        pause()
        p.volume = 1
    }

    // Escuchadas recientemente
    @Published private(set) var recent: [UUID] =
        (UserDefaults.standard.stringArray(forKey: "recentIDs") ?? []).compactMap { UUID(uuidString: $0) }

    private func noteRecent(_ t: Track) {
        var list = recent.filter { $0 != t.id }
        list.insert(t.id, at: 0)
        recent = Array(list.prefix(30))
        UserDefaults.standard.set(recent.map { $0.uuidString }, forKey: "recentIDs")
    }
    /// La pantalla del reproductor lo activa: solo entonces se refresca el tiempo con precisión.
    var fineTime = false

    /// Se llama cuando la app pasa a segundo plano o vuelve.
    func setBackground(_ bg: Bool) {
        guard bg != inBackground else { return }
        inBackground = bg
        if bg { saveState() }
        if !bg, let t = lastTick { currentTime = t }
        attachObserver()
        updateNowPlaying()
    }

    private var liveTime: Double { inBackground ? (lastTick ?? currentTime) : currentTime }
    /// Se avisa con cada fragmento de tiempo realmente escuchado.
    var onListen: ((Track, Double) -> Void)?
    private var isSeeking = false
    private var artwork: MPMediaItemArtwork?
    private var artworkTrackID: UUID?
    private var animatedInfo: [String: Any] = [:]
    private var coverObserver: NSObjectProtocol?

    var current: Track? {
        guard let i = index, queue.indices.contains(i) else { return nil }
        return queue[i]
    }

    var nextTrack: Track? {
        guard let i = index, queue.count > 1 else { return nil }
        return queue[(i + 1) % queue.count]
    }

    var upNext: [Track] {
        guard let i = index, i + 1 < queue.count else { return [] }
        return Array(queue[(i + 1)...])
    }

    init() {
        let d = UserDefaults.standard
        repeatMode = RepeatMode(rawValue: d.integer(forKey: "playerRepeat")) ?? .off
        autoplay = d.bool(forKey: "playerAutoplay")
        crossfade = d.bool(forKey: "playerCrossfade")
        attachObserver()
        setupRemoteCommands()
        activateSession()
        observeInterruptions()
        coverObserver = NotificationCenter.default.addObserver(
            forName: .coverUpdated, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let t = self.current else { return }
                await self.loadArtwork(for: t)
            }
        }
    }

    /// Mueve el observador de tiempo al reproductor que está sonando.
    private func attachObserver() {
        if let token = timeObserver { observedPlayer?.removeTimeObserver(token) }
        observedPlayer = player
        // En segundo plano se mira el tiempo mucho menos a menudo para gastar menos batería.
        let interval: Double = inBackground ? (crossfade ? 1 : 5) : 0.5
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: interval, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in self?.tick(seconds) }
        }
    }

    // MARK: - Control

    func play(_ track: Track, in list: [Track]) {
        queue = list
        manualNext = []
        manualOrder = []
        index = list.firstIndex(of: track) ?? 0
        originalQueue = shuffle ? list : []
        if shuffle {
            // La canción elegida va primero y TODAS las demás se mezclan (antes las que estaban
            // por encima quedaban en orden y reaparecían al llegar al final de la cola).
            queue = [track] + list.filter { $0.id != track.id }.shuffled()
            index = 0
        }
        startCurrent()
    }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard let i = index, queue.indices.contains(i) else { return }
        if on {
            originalQueue = queue
            let cur = queue[i]
            queue = [cur] + queue.filter { $0.id != cur.id }.shuffled()
            index = 0
        } else {
            let cur = queue[i]
            if !originalQueue.isEmpty {
                queue = originalQueue
                index = queue.firstIndex(of: cur) ?? 0
            }
            originalQueue = []
        }
        keepManualNext()
    }

    /// Las canciones puestas a mano siguen sonando justo después de la actual, cambie el modo que cambie.
    private func keepManualNext() {
        guard !manualOrder.isEmpty, let i = index, queue.indices.contains(i) else { return }
        let head = Array(queue[...i])
        let rest = Array(queue[(i + 1)...]).filter { !manualNext.contains($0.id) }
        queue = head + manualOrder + rest
    }

    func cycleRepeat() {
        switch repeatMode {
        case .off: repeatMode = .all
        case .all: repeatMode = .one
        case .one: repeatMode = .off
        }
    }

    /// Reordena "Seguir reproduciendo".
    func moveUpNext(from source: IndexSet, to destination: Int) {
        guard let i = index else { return }
        var up = upNext
        up.move(fromOffsets: source, toOffset: destination)
        queue = Array(queue.prefix(i + 1)) + up
    }

    /// Pone la canción justo después de la que suena.
    func playNext(_ track: Track) {
        guard let i = index, current != nil else { play(track, in: [track]); return }
        // Las que ya pusiste antes van primero: cada nueva se queda detrás de ellas, una tras otra.
        var pos = i + 1
        while pos < queue.count && manualNext.contains(queue[pos].id) { pos += 1 }
        queue.insert(track, at: pos)
        manualNext.insert(track.id)
        manualOrder.append(track)
        if shuffle { originalQueue.append(track) }
    }

    /// Añade la canción al final de la cola.
    func addToQueue(_ track: Track) {
        guard current != nil else { play(track, in: [track]); return }
        queue.append(track)
        if shuffle { originalQueue.append(track) }
    }

    func removeUpNext(at offsets: IndexSet) {
        guard let i = index else { return }
        var up = upNext
        let removed = offsets.compactMap { up.indices.contains($0) ? up[$0].id : nil }
        up.remove(atOffsets: offsets)
        queue = Array(queue.prefix(i + 1)) + up
        if shuffle { originalQueue.removeAll { removed.contains($0.id) } }
    }

    func jumpToUpNext(_ offset: Int) {
        guard let i = index, i + 1 + offset < queue.count else { return }
        skipDirection = 1
        index = i + 1 + offset
        startCurrent()
    }

    func toggle() {
        guard current != nil else { return }
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        guard current != nil else { return }
        activateSession()
        player.play()
        if crossfading { fadeOutgoing?.play() }
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        fadeOutgoing?.pause()
        player.pause()
        isPlaying = false
        updateNowPlaying()
        saveState()
    }

    // MARK: - Seguir donde lo dejaste

    private var lastSave = Date.distantPast

    /// Guarda la canción, la cola y el segundo en que vas.
    func saveState() {
        lastSave = Date()
        guard let t = current else { return }
        let d = UserDefaults.standard
        d.set(queue.map { $0.id.uuidString }, forKey: "resumeQueue")
        d.set(t.id.uuidString, forKey: "resumeCurrent")
        d.set(liveTime, forKey: "resumeTime")
    }

    /// Al abrir la app, deja lista (en pausa) la última canción en el punto donde la dejaste.
    func restore(from library: [Track]) {
        guard current == nil else { return }
        let d = UserDefaults.standard
        guard let ids = d.stringArray(forKey: "resumeQueue"), !ids.isEmpty else { return }
        var map: [String: Track] = [:]
        for t in library { map[t.id.uuidString] = t }
        let tracks = ids.compactMap { map[$0] }
        guard !tracks.isEmpty else { return }
        let currentID = d.string(forKey: "resumeCurrent") ?? ""
        queue = tracks
        index = tracks.firstIndex { $0.id.uuidString == currentID } ?? 0
        let time = d.double(forKey: "resumeTime")
        startCurrent(play: false, startAt: time > 2 ? time : 0)
    }

    func next() {
        guard let i = index, !queue.isEmpty else { return }
        skipDirection = 1
        index = (i + 1) % queue.count
        startCurrent()
    }

    func previous() {
        guard let i = index, !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
        } else {
            skipDirection = -1
            index = (i - 1 + queue.count) % queue.count
            startCurrent()
        }
    }

    func seek(to seconds: Double) {
        seekToken += 1
        let token = seekToken
        isSeeking = true
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekToken == token else { return }
                self.isSeeking = false
                self.currentTime = seconds
                self.updateNowPlaying()
            }
        }
    }

    func stopIfPlaying(_ track: Track) {
        guard current?.id == track.id else { return }
        cancelFade()
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue.removeAll { $0.id == track.id }
        index = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Interno

    /// Avance automático al terminar una canción (o al empezar la mezcla).
    private func advanceAuto(crossfade: Bool) {
        guard let i = index, !queue.isEmpty else { return }
        if sleepAtTrackEnd {
            cancelSleep()
            pause()
            return
        }
        skipDirection = 1
        if repeatMode == .one {
            startCurrent()
            return
        }
        if i + 1 < queue.count {
            index = i + 1
            startCurrent(crossfade: crossfade)
            return
        }
        if autoplay, extendQueueFromLibrary() {
            index = i + 1
            startCurrent(crossfade: crossfade)
            return
        }
        if repeatMode == .all {
            index = 0
            startCurrent(crossfade: crossfade)
            return
        }
        // Se acabó la cola.
        pause()
        seek(to: 0)
    }

    private var canAutoAdvance: Bool {
        guard let i = index else { return false }
        if i + 1 < queue.count { return true }
        if repeatMode == .all { return true }
        if autoplay, let lib = libraryProvider?(), lib.count > 1 { return true }
        return false
    }

    /// Añade canciones al azar de la biblioteca cuando la cola se acaba (modo infinito).
    private func extendQueueFromLibrary() -> Bool {
        guard let lib = libraryProvider?(), lib.count > 1 else { return false }
        let inQueue = Set(queue.map { $0.id })
        var pool = lib.filter { !inQueue.contains($0.id) }
        if pool.isEmpty { pool = lib.filter { $0.id != current?.id } }
        let more = Array(pool.shuffled().prefix(20))
        guard !more.isEmpty else { return false }
        queue += more
        if shuffle { originalQueue += more }
        return true
    }

    private func cancelFade() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        if let out = fadeOutgoing {
            out.pause()
            out.replaceCurrentItem(with: nil)
        }
        fadeOutgoing = nil
        crossfading = false
        player.volume = 1
    }

    private func runFade(outgoing: AVPlayer, incoming: AVPlayer) {
        crossfading = true
        fadeOutgoing = outgoing
        let start = Date()
        let total = fadeSeconds
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            let progress = min(1, Date().timeIntervalSince(start) / total)
            outgoing.volume = Float(1 - progress)
            incoming.volume = Float(progress)
            if progress >= 1 {
                timer.invalidate()
                Task { @MainActor in
                    guard let self, self.fadeOutgoing === outgoing else { return }
                    outgoing.pause()
                    outgoing.replaceCurrentItem(with: nil)
                    self.fadeOutgoing = nil
                    self.fadeTimer = nil
                    self.crossfading = false
                    incoming.volume = 1
                }
            }
        }
    }

    private func startCurrent(crossfade: Bool = false, play: Bool = true, startAt: Double = 0) {
        guard let track = current else { return }
        activateSession()

        let item: AVPlayerItem
        if let stream = DownloadCenter.shared.asset(for: track) {
            DownloadCenter.shared.prioritize(track.id)
            // Todavía se está descargando: se reproduce lo que ya hay.
            item = AVPlayerItem(asset: stream)
        } else {
            item = AVPlayerItem(url: playableURL(for: track))
        }
        EQTap.attach(to: item)
        statusObserver = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.current?.id == track.id else { return }
                self.player.pause()
                self.isPlaying = false
                self.updateNowPlaying()
                self.failedTrack = track
            }
        }
        if crossfade && isPlaying && !crossfading {
            let outgoing = player
            let incoming = AVPlayer()
            incoming.volume = 0
            incoming.replaceCurrentItem(with: item)
            player = incoming
            attachObserver()
            runFade(outgoing: outgoing, incoming: incoming)
        } else {
            cancelFade()
            player.replaceCurrentItem(with: item)
            if startAt > 0 {
                player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }

        if let old = endObserver { NotificationCenter.default.removeObserver(old) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.advanceAuto(crossfade: false) }
        }

        isSeeking = false
        currentTime = startAt
        lastTick = nil
        duration = track.duration
        if play {
            player.play()
            isPlaying = true
            noteRecent(track)
        } else {
            isPlaying = false
        }
        updateNowPlaying()
        saveState()
        Task { await loadArtwork(for: track) }

        // Si la pista no traía duración, la leemos del archivo.
        Task {
            if let d = try? await item.asset.load(.duration), d.seconds.isFinite, d.seconds > 0 {
                self.duration = d.seconds
                self.updateNowPlaying()
            }
        }
    }

    /// Carga la carátula para el centro de control y la pantalla de bloqueo.
    private func loadArtwork(for track: Track) async {
        guard let img = await ArtworkCache.shared.image(for: track),
              current?.id == track.id else { return }
        artwork = makeArtwork(img)
        artworkTrackID = track.id
        animatedInfo = [:]
        // Pantalla de bloqueo a pantalla completa (iOS 26 o más nuevo), pero con la imagen quieta.
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !LowPower.isOn {
            animatedInfo = makeAnimatedInfo(for: track, cover: img)
        }
        #endif
        updateNowPlaying()
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, !isSeeking else { return }
        if isPlaying, let last = lastTick, let t = current {
            let d = seconds - last
            if d > 0 && d < 12 { onListen?(t, d) }
        }
        lastTick = seconds
        if Date().timeIntervalSince(lastSave) > 20 { saveState() }
        // Solo se avisa a la interfaz si el cambio se va a ver (evita redibujar todo cada medio segundo).
        if !inBackground, abs(seconds - currentTime) >= (fineTime ? 0.2 : 4) {
            currentTime = seconds
        }
        if crossfade, !LowPower.isOn, !sleepAtTrackEnd, !crossfading, isPlaying, repeatMode != .one,
           duration >= 15, duration - seconds <= fadeSeconds, seconds > 1, canAutoAdvance {
            advanceAuto(crossfade: true)
        }
    }

    private var wasPlayingBeforeInterruption = false
    /// 1 si se avanzó a la siguiente canción, -1 si se volvió a la anterior (para las animaciones).
    @Published private(set) var skipDirection = 1
    private var statusObserver: NSKeyValueObservation?
    @Published private(set) var failedTrack: Track?

    func clearFailure() { failedTrack = nil }

    /// Si el contenido del archivo no coincide con su extensión (por ejemplo un MP3 guardado como .m4a),
    /// iOS no lo reproduce. En ese caso se prepara una copia con la extensión correcta.
    private func playableURL(for track: Track) -> URL {
        let url = track.url
        guard let handle = try? FileHandle(forReadingFrom: url) else { return url }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count >= 8 else { return url }
        let b = [UInt8](head)
        var kind: String?
        if b[0] == 0x49, b[1] == 0x44, b[2] == 0x33 { kind = "mp3" }
        else if b[0] == 0xFF, (b[1] & 0xE0) == 0xE0 { kind = "mp3" }
        else if b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { kind = "m4a" }
        else if b[0] == 0x66, b[1] == 0x4C, b[2] == 0x61, b[3] == 0x43 { kind = "flac" }
        else if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46 { kind = "wav" }
        guard let kind else { return url }

        let current = url.pathExtension.lowercased()
        let same: [String: [String]] = ["mp3": ["mp3"], "m4a": ["m4a", "mp4", "m4b", "aac"],
                                        "flac": ["flac"], "wav": ["wav", "wave"]]
        if same[kind]?.contains(current) == true { return url }

        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Playable", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(track.id.uuidString).\(kind)")
        if !FileManager.default.fileExists(atPath: dest.path) {
            try? FileManager.default.copyItem(at: url, to: dest)
        }
        return FileManager.default.fileExists(atPath: dest.path) ? dest : url
    }

    /// Si llega una llamada o una alarma, la música se pausa y se reanuda sola al terminar.
    private func observeInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let optionRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                if type == .began {
                    self.wasPlayingBeforeInterruption = self.isPlaying
                } else if self.wasPlayingBeforeInterruption,
                          AVAudioSession.InterruptionOptions(rawValue: optionRaw).contains(.shouldResume) {
                    self.activateSession()
                    self.resume()
                }
            }
        }
    }

    /// Cambia los datos de una canción que ya está en la cola (por ejemplo, tras editarla).
    func refresh(_ track: Track) {
        for i in queue.indices where queue[i].id == track.id { queue[i] = track }
        for i in originalQueue.indices where originalQueue[i].id == track.id { originalQueue[i] = track }
        if current?.id == track.id {
            updateNowPlaying()
            Task { await loadArtwork(for: track) }
        }
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: liveTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if artworkTrackID == track.id, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        if artworkTrackID == track.id {
            for (key, value) in animatedInfo { info[key] = value }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()

        c.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        c.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        c.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = e.positionTime
            Task { @MainActor in self?.seek(to: position) }
            return .success
        }
    }
}


/// Posición de la canción. Se actualiza varias veces por segundo.
@MainActor
final class PlayerClock: ObservableObject {
    @Published var currentTime: Double = 0 {
        didSet { lastTick = Date() }
    }
    /// Momento de la última actualización: sirve para suavizar el karaoke entre un tic y otro.
    var lastTick = Date()
}
