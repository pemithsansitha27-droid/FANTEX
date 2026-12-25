import Foundation
import Observation

/// Keeps local audio locked to a jam room: folds every `jam:state` broadcast
/// into a server-clock estimate, asks `JamSyncEngine` how to converge, and
/// applies that plan through `PlaybackCoordinator` (load / seek / play / pause).
/// Also issues the host/collaborative `jam:control` commands.
@MainActor
@Observable
final class JamRoomViewModel {
    private(set) var state: JamState?
    private(set) var localUserId: UUID?
    private(set) var clock = ServerClockModel()
    private(set) var errorMessage: String?
    private(set) var hasEnded = false

    @ObservationIgnored private let syncEngine = JamSyncEngine()
    @ObservationIgnored private let roomId: UUID
    @ObservationIgnored private var realtime: RealtimeClient?
    @ObservationIgnored private var playback: PlaybackCoordinator?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var left = false

    init(initialState: JamState) {
        self.roomId = initialState.roomId
        self.state = initialState
    }

    // MARK: - Derived state

    var code: String { state?.code ?? "" }
    var isClosed: Bool { state?.isClosed ?? false }
    var participants: [JamParticipant] { state?.participants ?? [] }
    var queue: [JamQueueItem] { state?.queue ?? [] }

    var isHost: Bool {
        guard let state, let localUserId else { return false }
        return state.isHost(localUserId)
    }

    var canControlPlayback: Bool {
        guard let state, let localUserId else { return false }
        return state.canControlPlayback(userId: localUserId)
    }

    /// Live room position (ms) for a device-clock instant, using the estimated server clock.
    func livePositionMs(at date: Date = Date()) -> Int {
        guard let state else { return 0 }
        let serverNow = clock.serverNowMs(localNowMs: ServerClockModel.localNowMs(date))
        return state.positionMs(atServerMs: serverNow)
    }

    // MARK: - Lifecycle

    /// Begins observing the room and syncing local playback. Idempotent; call from `.task`.
    func start(localUserId: UUID, realtime: RealtimeClient, playback: PlaybackCoordinator) {
        guard !started else { return }
        started = true
        self.localUserId = localUserId
        self.realtime = realtime
        self.playback = playback

        eventTask = Task { [weak self] in
            guard let self else { return }
            for await room in realtime.jamStates() where room.roomId == self.roomId {
                self.apply(room)
            }
        }

        if let state {
            apply(state)
        }
    }

    /// Leaves the socket room, stops local synced playback and releases the observer.
    func leave() async {
        guard !left else { return }
        left = true
        eventTask?.cancel()
        eventTask = nil
        if let realtime, let state {
            try? await realtime.leaveJam(roomId: state.roomId)
        }
        await playback?.stop()
    }

    func dismissError() {
        errorMessage = nil
    }

    // MARK: - Control commands

    func togglePlayPause() async {
        guard let state else { return }
        await send(state.isPlaying ? .pause(roomId: state.roomId) : .play(roomId: state.roomId))
    }

    func seek(toSeconds seconds: TimeInterval) async {
        guard let state else { return }
        await send(.seek(roomId: state.roomId, positionMs: max(0, Int((seconds * 1000).rounded()))))
    }

    func skip() async {
        guard let state else { return }
        await send(.skip(roomId: state.roomId))
    }

    /// Host action: load a specific track for the whole room (also used to seed an empty jam).
    func load(_ track: Track) async {
        guard let state else { return }
        await send(.load(roomId: state.roomId, track: track))
    }

    func setControlMode(_ mode: JamControlMode) async {
        guard let state else { return }
        await send(.setMode(roomId: state.roomId, controlMode: mode))
    }

    func closeRoom() async {
        guard let state else { return }
        await send(.close(roomId: state.roomId))
    }

    private func send(_ command: JamControlCommand) async {
        guard let realtime else { return }
        errorMessage = nil
        do {
            let updated = try await realtime.controlJam(command)
            apply(updated)
        } catch let payload as ServerErrorPayload {
            errorMessage = payload.message
        } catch let failure as WebSocketManager.Failure {
            errorMessage = failure.errorDescription ?? "The jam connection dropped. Reconnecting…"
        } catch {
            errorMessage = "The jam server did not respond. Try again."
        }
    }

    // MARK: - Sync

    private func apply(_ newState: JamState) {
        var updatedClock = clock
        updatedClock.observe(
            serverTimestampMs: newState.serverTimestampMs,
            localTimestampMs: ServerClockModel.localNowMs()
        )
        clock = updatedClock
        state = newState

        if newState.isClosed {
            hasEnded = true
            if let playback {
                Task { await playback.stop() }
            }
            return
        }

        guard !left, let playback, let localUserId else { return }
        guard
            newState.hostId == localUserId
                || newState.participants.contains(where: { $0.userId == localUserId })
        else {
            return
        }

        Task { [weak self] in
            await self?.converge(with: newState, playback: playback)
        }
    }

    private func converge(with room: JamState, playback: PlaybackCoordinator) async {
        let localNow = ServerClockModel.localNowMs()
        let localPositionMs = Int(((playback.current?.positionSeconds ?? 0) * 1000).rounded())

        guard let plan = syncEngine.plan(
            state: room,
            clock: clock,
            localNowMs: localNow,
            currentTrack: playback.currentTrack,
            localIsPlaying: playback.isPlaying,
            localPositionMs: localPositionMs
        ) else {
            return
        }

        // A newer room state (or a closed room) arrived while this plan was being computed.
        guard !left, state?.serverTimestampMs == room.serverTimestampMs, !room.isClosed else {
            return
        }

        let targetSeconds = Double(plan.targetPositionMs) / 1000

        if plan.needsTrackLoad || !playback.isEngineAttached {
            await playback.play(plan.track, startAtSeconds: targetSeconds, autoPlay: plan.shouldPlay)
            return
        }
        if plan.needsSeek {
            await playback.seek(toSeconds: targetSeconds)
        }
        if plan.shouldPlay && !playback.isPlaying {
            await playback.resume()
        } else if !plan.shouldPlay, playback.isPlaying {
            await playback.pause()
        }
    }
}
