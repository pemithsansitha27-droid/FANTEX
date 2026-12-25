import Foundation
import MusicKit

/// Plays full-length Apple Music catalog tracks through `ApplicationMusicPlayer`
/// (MusicKit). Requires the user's Apple Music subscription and MusicKit
/// authorisation; `availability()` reports both the permission state and, when
/// playback fails, the player's error is surfaced through `MusicSourceError`.
@MainActor
final class AppleMusicSource: MusicSourceProtocol {
    let sourceType: SourceType = .appleMusic
    let displayName = "Apple Music"
    var onEvent: (@MainActor (PlaybackSnapshot) -> Void)?

    private let player = ApplicationMusicPlayer.shared
    private var currentTrack: Track?
    private var durationSeconds: TimeInterval?
    private var tickTask: Task<Void, Never>?
    private var didEmitEnd = false

    func availability() async -> SourceAvailability {
        switch MusicAuthorization.currentStatus {
        case .authorized:
            return .ready
        case .notDetermined:
            return .needsAuthorization("Allow Apple Music access to play full tracks from the catalog.")
        case .denied:
            return .unavailable("Apple Music access is turned off in Settings.")
        case .restricted:
            return .unavailable("Apple Music is restricted on this device.")
        @unknown default:
            return .unavailable("Apple Music is unavailable on this device.")
        }
    }

    func requestAccess() async -> SourceAvailability {
        if MusicAuthorization.currentStatus == .notDetermined {
            _ = await MusicAuthorization.request()
        }
        return await availability()
    }

    func load(_ track: Track, startAtSeconds: TimeInterval) async throws {
        guard track.sourceType == .appleMusic else {
            throw MusicSourceError.unsupportedTrack
        }
        guard MusicAuthorization.currentStatus == .authorized else {
            throw MusicSourceError.notAuthorized("Allow Apple Music access in Settings to play catalog tracks.")
        }

        stopTicking()

        // `trackId` is the Apple Music catalog song id.
        let request = MusicCatalogResourceRequest<Song>(
            matching: \.id,
            equalTo: MusicItemID(track.trackId)
        )
        let response: MusicCatalogResourceResponse<Song>
        do {
            response = try await request.response()
        } catch {
            throw MusicSourceError.failed("Apple Music could not look up “\(track.title)”: \(error.localizedDescription)")
        }
        guard let song = response.items.first else {
            throw MusicSourceError.trackNotFound(track.title)
        }

        player.stop()
        player.queue = ApplicationMusicPlayer.Queue(for: [song])
        do {
            try await player.prepareToPlay()
        } catch {
            throw MusicSourceError.failed("Apple Music could not prepare “\(track.title)”: \(error.localizedDescription)")
        }

        let startSeconds = max(0, startAtSeconds)
        player.playbackTime = startSeconds
        currentTrack = track
        durationSeconds = song.duration ?? track.duration
        didEmitEnd = false

        onEvent?(PlaybackSnapshot(
            status: .paused,
            positionSeconds: startSeconds,
            durationSeconds: durationSeconds,
            trackId: track.trackId
        ))
    }

    func play() async throws {
        guard let track = currentTrack else {
            throw MusicSourceError.failed("No Apple Music track is loaded.")
        }
        didEmitEnd = false
        do {
            try await player.play()
        } catch {
            throw MusicSourceError.failed("Apple Music could not start playback: \(error.localizedDescription)")
        }
        onEvent?(PlaybackSnapshot(
            status: .playing,
            positionSeconds: player.playbackTime,
            durationSeconds: durationSeconds,
            trackId: track.trackId
        ))
        startTicking()
    }

    func pause() async {
        guard let track = currentTrack else { return }
        player.pause()
        stopTicking()
        onEvent?(PlaybackSnapshot(
            status: .paused,
            positionSeconds: player.playbackTime,
            durationSeconds: durationSeconds,
            trackId: track.trackId
        ))
    }

    func seek(toSeconds seconds: TimeInterval) async {
        guard let track = currentTrack else { return }
        let target = max(0, seconds)
        player.playbackTime = target
        onEvent?(PlaybackSnapshot(
            status: player.state.playbackStatus == .playing ? .playing : .paused,
            positionSeconds: target,
            durationSeconds: durationSeconds,
            trackId: track.trackId
        ))
    }

    func stop() async {
        stopTicking()
        player.stop()
        currentTrack = nil
        durationSeconds = nil
        onEvent?(PlaybackSnapshot(status: .idle, positionSeconds: 0, durationSeconds: nil, trackId: nil))
    }

    // MARK: - Private

    private func startTicking() {
        stopTicking()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, let track = self.currentTrack, !self.didEmitEnd else {
                    return
                }

                let status = self.player.state.playbackStatus
                let position = self.player.playbackTime

                if status == .playing, let duration = self.durationSeconds, duration > 0, position >= duration - 0.5 {
                    self.didEmitEnd = true
                    self.onEvent?(PlaybackSnapshot(
                        status: .ended,
                        positionSeconds: duration,
                        durationSeconds: duration,
                        trackId: track.trackId
                    ))
                    return
                }

                let mapped: PlaybackStatus
                switch status {
                case .playing, .seekingForward, .seekingBackward:
                    mapped = .playing
                case .paused, .stopped, .interrupted:
                    mapped = .paused
                @unknown default:
                    mapped = .paused
                }

                self.onEvent?(PlaybackSnapshot(
                    status: mapped,
                    positionSeconds: position,
                    durationSeconds: self.durationSeconds,
                    trackId: track.trackId
                ))
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }
}
