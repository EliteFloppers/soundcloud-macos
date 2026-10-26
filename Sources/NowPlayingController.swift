import AppKit
import MediaPlayer

/// Publishes the current track to Control Center / the Now Playing widget and
/// routes media keys, AirPods and headset buttons to the web player.
@MainActor
final class NowPlayingController {
    private let bridge: PlayerBridge
    private var artwork: (url: URL, item: MPMediaItemArtwork)?
    private var artworkTask: URLSessionDataTask?

    init(bridge: PlayerBridge) {
        self.bridge = bridge
        registerCommands()
        bridge.observe { [weak self] state in self?.update(state) }
    }

    private func registerCommands() {
        let center = MPRemoteCommandCenter.shared()
        let bridge = self.bridge
        center.togglePlayPauseCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.togglePlayPause() }
            return .success
        }
        center.playCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.play() }
            return .success
        }
        center.pauseCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.previous() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            MainActor.assumeIsolated { bridge.seek(to: time) }
            return .success
        }
        center.likeCommand.localizedTitle = "Нравится"
        center.likeCommand.addTarget { _ in
            MainActor.assumeIsolated { bridge.toggleLike() }
            return .success
        }
    }

    private func update(_ state: PlayerState) {
        let center = MPNowPlayingInfoCenter.default()
        guard state.hasTrack else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: state.title,
            MPMediaItemPropertyArtist: state.artist,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: state.position,
            MPNowPlayingInfoPropertyPlaybackRate: state.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if state.duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = state.duration
        }
        if let url = state.artworkURL {
            if let artwork, artwork.url == url {
                info[MPMediaItemPropertyArtwork] = artwork.item
            } else {
                loadArtwork(url)
            }
        }
        center.nowPlayingInfo = info
        center.playbackState = state.isPlaying ? .playing : .paused
        MPRemoteCommandCenter.shared().likeCommand.isActive = state.isLiked
    }

    private func loadArtwork(_ url: URL) {
        if artworkTask?.originalRequest?.url == url { return }
        artworkTask?.cancel()
        artworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let item = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                    self.artwork = (url, item)
                    self.artworkTask = nil
                    self.update(self.bridge.state)
                }
            }
        }
        artworkTask?.resume()
    }
}
