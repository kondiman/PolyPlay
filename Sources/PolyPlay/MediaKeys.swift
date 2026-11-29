import AppKit
import Combine
import MediaPlayer

// MARK: - mac'ens afspilningstaster (f7, f8, f9) og "now playing" i menulinjen
//
// macOS sender afspilningstasterne til den app, der er meldt ind som "now playing".
// Uden det åbner systemet Musik/iTunes. Her melder poly play sig ind og holder
// titel, kunstner, tid og play/pause opdateret.

@MainActor
final class MediaKeys {
    private weak var player: Player?
    private var bag = Set<AnyCancellable>()
    private var sentPosition: Double = 0
    private var sentAt = Date()
    private var sentPlaying = false

    init(player: Player) {
        self.player = player
        let c = MPRemoteCommandCenter.shared()

        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor (Player) -> Void) {
            command.isEnabled = true
            command.addTarget { [weak self] _ in
                Task { @MainActor [weak self] in
                    if let p = self?.player { action(p) }
                }
                return .success
            }
        }
        on(c.playCommand) { $0.playPressed() }
        on(c.pauseCommand) { $0.pause() }
        on(c.togglePlayPauseCommand) { $0.togglePlayPause() }
        on(c.stopCommand) { $0.stop() }
        on(c.nextTrackCommand) { $0.next() }
        on(c.previousTrackCommand) { $0.previous() }

        // træk i tidslinjen i kontrolcenteret
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = e.positionTime
            Task { @MainActor [weak self] in
                if let p = self?.player, p.duration > 0 { p.seek(toFraction: time / p.duration) }
            }
            return .success
        }

        // opdatér, når nummer, tilstand eller billede skifter.
        // @Published sender før værdien er sat, så vi venter til næste runde i run loop'en
        player.$state.map { _ in () }
            .merge(with: player.$current.map { _ in () },
                   player.$currentStream.map { _ in () },
                   player.$streamTitle.map { _ in () },
                   player.$duration.map { _ in () },
                   player.$artwork.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.update() }
            .store(in: &bag)

        // spring i tiden (seek eller forrige nummer): send den nye position
        player.meter.$position
            .receive(on: RunLoop.main)
            .sink { [weak self] p in self?.positionChanged(p) }
            .store(in: &bag)
    }

    private func positionChanged(_ position: Double) {
        let expected = sentPlaying ? sentPosition + Date().timeIntervalSince(sentAt) : sentPosition
        if abs(position - expected) > 1.5 { update() }
    }

    private func update() {
        guard let p = player else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [:]

        if p.source == .library, let t = p.current {
            info[MPMediaItemPropertyTitle] = t.title
            info[MPMediaItemPropertyArtist] = t.artist
            info[MPMediaItemPropertyAlbumTitle] = t.album
            info[MPMediaItemPropertyPlaybackDuration] = p.duration > 0 ? p.duration : t.duration
            info[MPNowPlayingInfoPropertyIsLiveStream] = false
        } else if p.source == .stream, let s = p.currentStream {
            info[MPMediaItemPropertyTitle] = p.streamTitle.isEmpty ? s.name : p.streamTitle
            info[MPMediaItemPropertyArtist] = s.name
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        } else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            sentPlaying = false
            return
        }

        if let img = p.artwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
        }
        let playing = p.state == .playing
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = p.position
        info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
        center.nowPlayingInfo = info
        center.playbackState = playing ? .playing : (p.state == .paused ? .paused : .stopped)

        sentPosition = p.position
        sentAt = Date()
        sentPlaying = playing
    }
}
