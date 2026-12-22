import Foundation
import SwiftUI
import AVFoundation
import MediaPlayer
import UIKit

/// Se crea fuera del actor principal: iOS pide la imagen desde otro hilo.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}

enum RepeatMode: Int {
    case off, all, one
}

@MainActor
final class PlayerService: ObservableObject {
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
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
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in self?.tick(seconds) }
        }
    }

    // MARK: - Control

    func play(_ track: Track, in list: [Track]) {
        queue = list
        index = list.firstIndex(of: track) ?? 0
        originalQueue = shuffle ? list : []
        if shuffle, let i = index {
            queue = Array(list[...i]) + Array(list[(i + 1)...]).shuffled()
        }
        startCurrent()
    }

    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard let i = index, queue.indices.contains(i) else { return }
        if on {
            originalQueue = queue
            queue = Array(queue[...i]) + Array(queue[(i + 1)...]).shuffled()
        } else {
            let cur = queue[i]
            if !originalQueue.isEmpty {
                queue = originalQueue
                index = queue.firstIndex(of: cur) ?? 0
            }
            originalQueue = []
        }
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

    func jumpToUpNext(_ offset: Int) {
        guard let i = index, i + 1 + offset < queue.count else { return }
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
    }

    func next() {
        guard let i = index, !queue.isEmpty else { return }
        index = (i + 1) % queue.count
        startCurrent()
    }

    func previous() {
        guard let i = index, !queue.isEmpty else { return }
        if currentTime > 3 {
            seek(to: 0)
        } else {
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

    private func startCurrent(crossfade: Bool = false) {
        guard let track = current else { return }
        activateSession()

        let item = AVPlayerItem(url: track.url)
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
        }

        if let old = endObserver { NotificationCenter.default.removeObserver(old) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.advanceAuto(crossfade: false) }
        }

        isSeeking = false
        currentTime = 0
        duration = track.duration
        player.play()
        isPlaying = true
        updateNowPlaying()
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
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            animatedInfo = makeAnimatedInfo(for: track, cover: img)
        }
        #endif
        updateNowPlaying()
    }

    private func tick(_ seconds: Double) {
        guard seconds.isFinite, !isSeeking else { return }
        if isPlaying, let last = lastTick, let t = current {
            let d = seconds - last
            if d > 0 && d < 2 { onListen?(t, d) }
        }
        lastTick = seconds
        currentTime = seconds
        if crossfade, !crossfading, isPlaying, repeatMode != .one,
           duration >= 15, duration - seconds <= fadeSeconds, seconds > 1, canAutoAdvance {
            advanceAuto(crossfade: true)
        }
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
    }

    private func updateNowPlaying() {
        guard let track = current else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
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
