import AVFoundation
import Foundation

/// Plays audio files stored in the app's `Documents/Audio` directory. The
/// directory is exposed in the Files app (`UIFileSharingEnabled` +
/// `LSSupportsOpeningDocumentsInPlace`), so users can drop their own MP3/M4A/WAV
/// files in and play them with zero network and zero ads.
///
/// `Track.trackId` for local tracks is the file name inside `Documents/Audio`.
@MainActor
final class LocalFileSource: NSObject, MusicSourceProtocol {
    let sourceType: SourceType = .local
    let displayName = "On this iPhone"
    var onEvent: (@MainActor (PlaybackSnapshot) -> Void)?

    static let supportedExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "caf"]

    private let directory: URL
    private var player: AVAudioPlayer?
    private var currentTrack: Track?
    private var tickTask: Task<Void, Never>?

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            self.directory = documents.appendingPathComponent("Audio", isDirectory: true)
        }
        super.init()
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    func availability() async -> SourceAvailability { .ready }

    /// Files currently in `Documents/Audio`, newest names sorted naturally.
    func libraryTracks() -> [Track] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return urls
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .map { url in
                Track(
                    trackId: url.lastPathComponent,
                    title: url.deletingPathExtension().lastPathComponent,
                    artist: "Local file",
                    artworkUrl: nil,
                    durationMs: nil,
                    sourceType: .local
                )
            }
    }

    // MARK: - MusicSourceProtocol

    func load(_ track: Track, startAtSeconds: TimeInterval) async throws {
        guard track.sourceType == .local else {
            throw MusicSourceError.unsupportedTrack
        }
        guard let url = fileURL(forTrackId: track.trackId), FileManager.default.fileExists(atPath: url.path) else {
            throw MusicSourceError.trackNotFound(track.title)
        }

        stopTicking()
        player?.stop()

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            let start = min(max(0, startAtSeconds), player.duration)
            player.currentTime = start

            self.player = player
            self.currentTrack = track
            onEvent?(PlaybackSnapshot(
                status: .paused,
                positionSeconds: start,
                durationSeconds: player.duration,
                trackId: track.trackId
            ))
        } catch {
            throw MusicSourceError.failed("“\(track.title)” could not be decoded: \(error.localizedDescription)")
        }
    }

    func play() async throws {
        guard let player, let track = currentTrack else {
            throw MusicSourceError.failed("No local track is loaded.")
        }
        player.prepareToPlay()
        guard player.play() else {
            throw MusicSourceError.failed("The audio session refused to start playback.")
        }
        onEvent?(PlaybackSnapshot(
            status: .playing,
            positionSeconds: player.currentTime,
            durationSeconds: player.duration,
            trackId: track.trackId
        ))
        startTicking()
    }

    func pause() async {
        guard let player, let track = currentTrack else { return }
        player.pause()
        stopTicking()
        onEvent?(PlaybackSnapshot(
            status: .paused,
            positionSeconds: player.currentTime,
            durationSeconds: player.duration,
            trackId: track.trackId
        ))
    }

    func seek(toSeconds seconds: TimeInterval) async {
        guard let player, let track = currentTrack else { return }
        let target = min(max(0, seconds), player.duration)
        player.currentTime = target
        onEvent?(PlaybackSnapshot(
            status: player.isPlaying ? .playing : .paused,
            positionSeconds: target,
            durationSeconds: player.duration,
            trackId: track.trackId
        ))
    }

    func stop() async {
        stopTicking()
        player?.stop()
        player = nil
        currentTrack = nil
        onEvent?(PlaybackSnapshot(status: .idle, positionSeconds: 0, durationSeconds: nil, trackId: nil))
    }

    // MARK: - Private

    /// Only plain file names inside `Documents/Audio` are addressable (no path traversal).
    private func fileURL(forTrackId trackId: String) -> URL? {
        guard
            !trackId.isEmpty,
            !trackId.contains("/"),
            !trackId.contains("\\"),
            trackId != ".",
            trackId != ".."
        else {
            return nil
        }
        return directory.appendingPathComponent(trackId)
    }

    private func startTicking() {
        stopTicking()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self, let player = self.player, let track = self.currentTrack else {
                    return
                }
                guard player.isPlaying else { continue }
                self.onEvent?(PlaybackSnapshot(
                    status: .playing,
                    positionSeconds: player.currentTime,
                    durationSeconds: player.duration,
                    trackId: track.trackId
                ))
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func handleFinished() {
        stopTicking()
        guard let track = currentTrack else { return }
        let duration = player?.duration ?? track.duration
        onEvent?(PlaybackSnapshot(
            status: .ended,
            positionSeconds: duration ?? 0,
            durationSeconds: duration,
            trackId: track.trackId
        ))
    }
}

// MARK: - AVAudioPlayerDelegate

extension LocalFileSource: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.handleFinished()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let message = error?.localizedDescription ?? "The file could not be decoded."
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.stopTicking()
            guard let track = self.currentTrack else { return }
            self.onEvent?(PlaybackSnapshot(
                status: .failed(message),
                positionSeconds: self.player?.currentTime ?? 0,
                durationSeconds: self.player?.duration,
                trackId: track.trackId
            ))
        }
    }
}
