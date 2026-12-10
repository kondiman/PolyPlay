import Foundation
import MediaPlayer
import Combine

/// Apple-tastaturets medietaster (◀◀ ▶❚❚ ▶▶) og macOS' "afspiller nu".
/// macOS sender tasterne til den app, der senest har meldt "afspiller nu".
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()

    private weak var player: Player?
    private weak var video: VideoController?
    private weak var browser: Browser?
    private var cancellables = Set<AnyCancellable>()
    private var attached = false

    func attach(player: Player, video: VideoController, browser: Browser) {
        guard !attached else { return }
        attached = true
        self.player = player
        self.video = video
        self.browser = browser

        let cc = MPRemoteCommandCenter.shared()
        cc.togglePlayPauseCommand.isEnabled = true
        cc.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.togglePlayPause)
            return .success
        }
        cc.playCommand.isEnabled = true
        cc.playCommand.addTarget { [weak self] _ in
            self?.dispatch(.play)
            return .success
        }
        cc.pauseCommand.isEnabled = true
        cc.pauseCommand.addTarget { [weak self] _ in
            self?.dispatch(.pause)
            return .success
        }
        cc.nextTrackCommand.isEnabled = true
        cc.nextTrackCommand.addTarget { [weak self] _ in
            self?.dispatch(.next)
            return .success
        }
        cc.previousTrackCommand.isEnabled = true
        cc.previousTrackCommand.addTarget { [weak self] _ in
            self?.dispatch(.previous)
            return .success
        }
        // holdes spoletasterne nede: spol hurtigere og hurtigere (som ◀◀/▶▶ på afspilleren)
        for (cmd, dir) in [(cc.seekForwardCommand, 1.0), (cc.seekBackwardCommand, -1.0)] {
            cmd.isEnabled = true
            cmd.addTarget { [weak self] event in
                let begin = (event as? MPSeekCommandEvent)?.type != .endSeeking
                self?.dispatch(begin ? .spool(dir) : .spool(0))
                return .success
            }
        }
        cc.changePlaybackPositionCommand.isEnabled = true
        cc.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let t = e.positionTime
            self?.dispatch(.seek(t))
            return .success
        }

        // hold "afspiller nu" opdateret
        player.objectWillChange
            .merge(with: video.objectWillChange)
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.update() }
            .store(in: &cancellables)
        update()
    }

    // MARK: kommandoer → film eller musik

    private enum Action {
        case togglePlayPause, play, pause, next, previous, seek(Double), spool(Double)
    }

    /// tasterne kan komme fra en anden tråd: udfør altid på main
    nonisolated private func dispatch(_ a: Action) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.perform(a) }
        }
    }

    private var spoolTimer: Timer?

    /// spoling: 1, 3, derefter 8 sekunder pr. tiendedel, jo længere tasten holdes
    private func spool(_ dir: Double) {
        spoolTimer?.invalidate(); spoolTimer = nil
        guard dir != 0 else { return }
        let start = Date()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let held = Date().timeIntervalSince(start)
                let step = (held < 1.2 ? 1 : held < 3 ? 3 : 8) * dir
                if let v = self.video, v.isActive { v.skip(step) } else { self.player?.skip(step) }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        spoolTimer = t
    }

    private func perform(_ a: Action) {
        if case .spool(let d) = a { spool(d); return }
        if let v = video, v.isActive {
            switch a {
            case .togglePlayPause: v.togglePause()
            case .play: v.play()
            case .pause: v.pause()
            case .next: v.skip(10)
            case .previous: v.skip(-10)
            case .seek(let t): if v.duration > 0 { v.seek(toFraction: t / v.duration) }
            case .spool: break
            }
        } else if let p = player {
            switch a {
            case .togglePlayPause:
                if p.hasSomething {
                    p.togglePlayPause()
                } else if let b = browser {
                    // intet i gang: spil det markerede nummer/album
                    if let t = b.tracks.first(where: { $0.id == b.trackID }) {
                        p.play(t, queue: b.tracks)
                    } else if let al = b.album {
                        p.playAlbum(al)
                    }
                }
            case .play: p.playPressed()
            case .pause: p.pause()
            case .next: p.next()
            case .previous: p.previous()
            case .seek(let t): if p.duration > 0 { p.seek(toFraction: t / p.duration) }
            case .spool: break
            }
        }
        update()
    }

    // MARK: "afspiller nu"

    private func update() {
        guard let p = player, let v = video else { return }
        let center = MPNowPlayingInfoCenter.default()
        var info: [String: Any] = [:]

        if v.isActive {
            info[MPMediaItemPropertyTitle] = v.title
            info[MPMediaItemPropertyPlaybackDuration] = v.duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = v.clock.position
            info[MPNowPlayingInfoPropertyPlaybackRate] = v.isPlaying ? 1.0 : 0.0
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
            center.nowPlayingInfo = info
            center.playbackState = v.isPlaying ? .playing : .paused
            return
        }

        if let t = p.current {
            info[MPMediaItemPropertyTitle] = t.title
            info[MPMediaItemPropertyArtist] = t.artist
            info[MPMediaItemPropertyAlbumTitle] = t.album
            info[MPMediaItemPropertyPlaybackDuration] = p.duration
        } else if let s = p.currentStream {
            info[MPMediaItemPropertyTitle] = p.streamTitle.isEmpty ? s.name : p.streamTitle
            info[MPMediaItemPropertyArtist] = s.name
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        } else {
            // Intet i gang: bliv alligevel stående som "afspiller nu" (på pause),
            // så medietasterne går til poly play og ikke vækker Musik/iTunes.
            info[MPMediaItemPropertyTitle] = "poly play"
            info[MPMediaItemPropertyArtist] = "ready"
            info[MPNowPlayingInfoPropertyPlaybackRate] = 0.0
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
            center.nowPlayingInfo = info
            center.playbackState = .paused
            return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = p.position
        info[MPNowPlayingInfoPropertyPlaybackRate] = p.state == .playing ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        center.nowPlayingInfo = info
        // "stopped" ville slippe tasterne igen – brug pause i stedet
        center.playbackState = p.state == .playing ? .playing : .paused
    }
}
