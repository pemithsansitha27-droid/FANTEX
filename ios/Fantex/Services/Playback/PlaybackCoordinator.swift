import Foundation
import Observation

/// The single object the UI observes for "what is playing". It drives the
/// `AudioRouter`, keeps Lock Screen info current, auto-advances its queue, and
/// surfaces failures as user-facing messages.
@MainActor
@Observable
final class PlaybackCoordinator {
    struct State: Equatable, Sendable {
        var track: Track
        var status: PlaybackStatus
        var positionSeconds: TimeInterval
        var durationSeconds: TimeInterval?
        var sourceName: String

        var isPlaying: Bool { status == .playing }

        var progress: Double? {
            guard let durationSeconds, durationSeconds > 0 else { return nil }
            return min(1, max(0, positionSeconds / durationSeconds))
        }
    }

    private(set) var current: State?
    private(set) var upNext: [Track] = []
    private(set) var lastError: String?

    var currentTrack: Track? { current?.track }
    var isPlaying: Bool { current?.isPlaying ?? false }
    var progress: Double? { current?.progress }
    var canSkipNext: Bool { !upNext.isEmpty }

    @ObservationIgnored private let router: AudioRouter
    @ObservationIgnored private let nowPlayingCenter: NowPlayingCenter
    @ObservationIgnored private var eventToken = 0

    /// Called on the main actor after every visible playback change (including
    /// nil when playback stops). The presence broadcaster hooks in here.
    @ObservationIgnored var onStateChange: (@MainActor (State?) -> Void)?

    init(router: AudioRouter, nowPlayingCenter: NowPlayingCenter = NowPlayingCenter()) {
        self.router = router
        self.nowPlayingCenter = nowPlayingCenter
        configureRemoteCommands()
    }

    /// Loads and (by default) plays `track` through whichever source owns its
    /// `sourceType`. Switching sources stops the previous engine first.
    func play(_ track: Track, startAtSeconds: TimeInterval = 0, autoPlay: Bool = true) async {
        lastError = nil
        nowPlayingCenter.activate()
        eventToken += 1
        let token = eventToken
        let sourceName = router.displayName(for: track.sourceType)
        let start = max(0, startAtSeconds)

        current = State(
            track: track,
            status: .loading,
            positionSeconds: start,
            durationSeconds: track.duration,
            sourceName: sourceName
        )
        nowPlayingCenter.update(track: track, isPlaying: false, elapsed: start, duration: track.duration)
        onStateChange?(current)

        do {
            let source = try await router.prepare(track: track, startAtSeconds: start) { [weak self] snapshot in
                self?.handle(snapshot, token: token)
            }
            guard token == eventToken else { return }
            if autoPlay {
                try await source.play()
            }
        } catch {
            guard token == eventToken else { return }
            let message = Self.message(for: error)
            lastError = message
            current = State(
                track: track,
                status: .failed(message),
                positionSeconds: start,
                durationSeconds: track.duration,
                sourceName: sourceName
            )
            nowPlayingCenter.update(track: nil, isPlaying: false, elapsed: 0, duration: nil)
            onStateChange?(current)
        }
    }

    /// Plays `tracks[index]` and queues everything after it.
    func play(_ tracks: [Track], startingAt index: Int) async {
        guard tracks.indices.contains(index) else { return }
        upNext = Array(tracks[(index + 1)...])
        await play(tracks[index])
    }

    func enqueue(_ tracks: [Track]) {
        upNext.append(contentsOf: tracks)
    }

    func clearQueue() {
        upNext.removeAll()
    }

    func togglePlayPause() async {
        guard let state = current else { return }
        if state.isPlaying {
            await pause()
        } else {
            await resume()
        }
    }

    func pause() async {
        if let source = router.activeSource {
            await source.pause()
        }
    }

    func resume() async {
        guard let state = current else { return }

        // No engine behind the UI state (e.g. after a relaunch) or still loading: reload at the same position.
        guard
            let source = router.activeSource,
            router.activeSourceType == state.track.sourceType,
            state.status != .loading
        else {
            await play(state.track, startAtSeconds: state.positionSeconds, autoPlay: true)
            return
        }

        do {
            lastError = nil
            if let duration = state.durationSeconds, duration > 0, state.positionSeconds >= duration - 0.25 {
                await source.seek(toSeconds: 0)
            }
            try await source.play()
        } catch {
            lastError = Self.message(for: error)
        }
    }

    func seek(toSeconds seconds: TimeInterval) async {
        guard let source = router.activeSource else { return }
        await source.seek(toSeconds: seconds)
    }

    func skipNext() async {
        guard !upNext.isEmpty else { return }
        let next = upNext.removeFirst()
        await play(next)
    }

    func stop() async {
        eventToken += 1
        await router.stopAll()
        current = nil
        lastError = nil
        nowPlayingCenter.update(track: nil, isPlaying: false, elapsed: 0, duration: nil)
        onStateChange?(nil)
    }

    func dismissError() {
        lastError = nil
    }

    /// Availability of every registered audio source, in `SourceType.allCases` order.
    func availabilityReport() async -> [SourceStatus] {
        await router.availabilityReport()
    }

    /// Runs the source's permission prompt (Apple Music) and returns the resulting availability.
    func requestAccess(for type: SourceType) async -> SourceAvailability {
        await router.requestAccess(for: type)
    }

    /// True when an audio engine is currently loaded for the displayed track.
    var isEngineAttached: Bool {
        guard let current else { return false }
        return router.activeSource != nil && router.activeSourceType == current.track.sourceType
    }

    /// Audio files in Documents/Audio (the local legal source).
    func localLibraryTracks() -> [Track] {
        (router.source(for: .local) as? LocalFileSource)?.libraryTracks() ?? []
    }

    // MARK: - Engine events

    private func handle(_ snapshot: PlaybackSnapshot, token: Int) {
        guard token == eventToken, var state = current else { return }
        if let trackId = snapshot.trackId, trackId != state.track.trackId {
            return
        }

        switch snapshot.status {
        case .ended:
            if !upNext.isEmpty {
                let next = upNext.removeFirst()
                Task { await self.play(next) }
            } else {
                state.status = .paused
                if let duration = snapshot.durationSeconds {
                    state.durationSeconds = duration
                }
                state.positionSeconds = snapshot.durationSeconds ?? state.durationSeconds ?? state.positionSeconds
                current = state
                nowPlayingCenter.update(
                    track: state.track,
                    isPlaying: false,
                    elapsed: state.positionSeconds,
                    duration: state.durationSeconds
                )
                onStateChange?(current)
            }

        case .idle:
            break

        default:
            state.status = snapshot.status
            state.positionSeconds = snapshot.positionSeconds
            if let duration = snapshot.durationSeconds, duration > 0 {
                state.durationSeconds = duration
            }
            current = state
            if case .failed(let message) = snapshot.status {
                lastError = message
            }
            nowPlayingCenter.update(
                track: state.track,
                isPlaying: snapshot.status == .playing,
                elapsed: snapshot.positionSeconds,
                duration: state.durationSeconds
            )
            onStateChange?(current)
        }
    }

    // MARK: - Remote commands

    private func configureRemoteCommands() {
        nowPlayingCenter.onPlay = { [weak self] in
            Task { @MainActor in await self?.resume() }
        }
        nowPlayingCenter.onPause = { [weak self] in
            Task { @MainActor in await self?.pause() }
        }
        nowPlayingCenter.onToggle = { [weak self] in
            Task { @MainActor in await self?.togglePlayPause() }
        }
        nowPlayingCenter.onNext = { [weak self] in
            Task { @MainActor in await self?.skipNext() }
        }
        nowPlayingCenter.onSeek = { [weak self] position in
            Task { @MainActor in await self?.seek(toSeconds: position) }
        }
    }

    private static func message(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
