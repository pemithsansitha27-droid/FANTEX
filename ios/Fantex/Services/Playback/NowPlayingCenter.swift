import AVFoundation
import MediaPlayer
import UIKit

/// Lock Screen / Control Center integration: configures the playback audio
/// session (so audio keeps running in the background), publishes
/// `MPNowPlayingInfoCenter` metadata and artwork, and forwards remote commands
/// to the `PlaybackCoordinator`.
@MainActor
final class NowPlayingCenter: NSObject {
    var onPlay: (@MainActor () -> Void)?
    var onPause: (@MainActor () -> Void)?
    var onToggle: (@MainActor () -> Void)?
    var onNext: (@MainActor () -> Void)?
    var onSeek: (@MainActor (TimeInterval) -> Void)?

    private var commandsConfigured = false
    private var artworkTask: Task<Void, Never>?
    private var artworkTrackId: String?

    /// Configures `AVAudioSession` for background playback and registers remote
    /// commands. Idempotent.
    func activate() {
        guard !commandsConfigured else { return }
        commandsConfigured = true

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
        } catch {
            // Foreground playback still works; engine errors are surfaced by the coordinator.
        }

        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget(self, action: #selector(handlePlay(_:)))
        center.pauseCommand.addTarget(self, action: #selector(handlePause(_:)))
        center.togglePlayPauseCommand.addTarget(self, action: #selector(handleToggle(_:)))
        center.nextTrackCommand.addTarget(self, action: #selector(handleNext(_:)))
        center.changePlaybackPositionCommand.addTarget(self, action: #selector(handleChangePosition(_:)))
    }

    /// Publishes the now-playing metadata. Passing `nil` for `track` clears the
    /// Lock Screen panel.
    func update(track: Track?, isPlaying: Bool, elapsed: TimeInterval, duration: TimeInterval?) {
        artworkTask?.cancel()
        artworkTask = nil

        guard let track else {
            artworkTrackId = nil
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            MPNowPlayingInfoCenter.default().playbackState = .stopped
            return
        }

        let resolvedDuration = duration ?? track.duration
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.artist,
            MPMediaItemPropertyAlbumTitle: track.sourceType.displayName,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, elapsed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyExternalContentIdentifier: track.trackId,
        ]
        if let resolvedDuration, resolvedDuration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = resolvedDuration
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused

        guard let artworkUrl = track.artworkUrl, artworkTrackId != track.trackId else {
            return
        }
        artworkTrackId = track.trackId
        artworkTask = Task { [weak self] in
            guard
                let (data, _) = try? await URLSession.shared.data(from: artworkUrl),
                let image = UIImage(data: data),
                !Task.isCancelled
            else {
                return
            }
            self?.attachArtwork(image, trackId: track.trackId)
        }
    }

    private func attachArtwork(_ image: UIImage, trackId: String) {
        guard artworkTrackId == trackId, var info = MPNowPlayingInfoCenter.default().nowPlayingInfo else {
            return
        }
        info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Remote commands

    @objc private func handlePlay(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onPlay?()
        return .success
    }

    @objc private func handlePause(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onPause?()
        return .success
    }

    @objc private func handleToggle(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        onToggle?()
        return .success
    }

    @objc private func handleNext(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let onNext else { return .commandFailed }
        onNext()
        return .success
    }

    @objc private func handleChangePosition(_ event: MPChangePlaybackPositionCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let onSeek else { return .commandFailed }
        onSeek(event.positionTime)
        return .success
    }
}
