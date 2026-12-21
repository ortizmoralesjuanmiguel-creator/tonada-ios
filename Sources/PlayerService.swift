import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Se crea fuera del actor principal: iOS pide la imagen desde otro hilo.
private func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
}

@MainActor
final class PlayerService: ObservableObject {
    @Published private(set) var queue: [Track] = []
    @Published private(set) var index: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var seekToken = 0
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

    init() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor in self?.tick(seconds) }
        }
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

    // MARK: - Control

    func play(_ track: Track, in list: [Track]) {
        queue = list
        index = list.firstIndex(of: track) ?? 0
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
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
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
        player.pause()
        player.replaceCurrentItem(with: nil)
        queue.removeAll { $0.id == track.id }
        index = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Interno

    private func startCurrent() {
        guard let track = current else { return }
        activateSession()

        let item = AVPlayerItem(url: track.url)
        player.replaceCurrentItem(with: item)

        if let old = endObserver { NotificationCenter.default.removeObserver(old) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.next() }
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
        currentTime = seconds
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
