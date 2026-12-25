import Foundation

/// Estimates the offset between the device clock and the Fantex server clock
/// (the database clock that stamps every jam anchor and ack).
///
/// `offsetMs = serverMs - localMs`, so `serverNowMs(localNowMs:)` converts an
/// instant from the device clock to the server clock. Samples are smoothed with
/// an exponential moving average to shrug off network jitter; the first sample
/// is adopted as-is.
struct ServerClockModel: Equatable, Sendable {
    private(set) var offsetMs: Double?
    private(set) var sampleCount = 0
    var smoothing: Double = 0.25

    init(offsetMs: Double? = nil) {
        self.offsetMs = offsetMs
        if offsetMs != nil {
            self.sampleCount = 1
        }
    }

    /// Feed a server timestamp received at `localTimestampMs` (both epoch ms).
    mutating func observe(serverTimestampMs: Int64, localTimestampMs: Int64) {
        let sample = Double(serverTimestampMs - localTimestampMs)
        if let current = offsetMs {
            offsetMs = current + (sample - current) * smoothing
        } else {
            offsetMs = sample
        }
        sampleCount += 1
    }

    /// Best estimate of "now" on the server clock for a device-clock instant.
    func serverNowMs(localNowMs: Int64) -> Double {
        Double(localNowMs) + (offsetMs ?? 0)
    }

    /// Device-clock instant (ms) at which the server clock reads `serverMs`.
    func localMs(forServerMs serverMs: Int64) -> Int64 {
        Int64((Double(serverMs) - (offsetMs ?? 0)).rounded())
    }

    static func localNowMs(_ date: Date = Date()) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }
}

/// Decides how local playback should converge on a room's authoritative anchor.
/// Pure value logic (no AVFoundation, no sockets) shared by `JamRoomViewModel`
/// and the unit tests; mirrors the server's anchor contract:
///
///     target(T) = isPlaying ? clamp(positionMs + (T - startedAtMs), 0, durationMs) : positionMs
struct JamSyncEngine: Equatable, Sendable {
    /// Drift beyond this threshold triggers a corrective seek.
    static let defaultSeekThresholdMs = 400

    struct Plan: Equatable, Sendable {
        let track: Track
        let targetPositionMs: Int
        let shouldPlay: Bool
        let needsTrackLoad: Bool
        let needsSeek: Bool
        /// Local position minus target position (ms) at planning time; 0 when a track load is required.
        let driftMs: Int
    }

    var seekThresholdMs: Int = JamSyncEngine.defaultSeekThresholdMs

    /// Computes the convergence plan for `state` given what the local engine is
    /// currently doing. Returns nil when the room has no track or is closed.
    func plan(
        state: JamState,
        clock: ServerClockModel,
        localNowMs: Int64,
        currentTrack: Track?,
        localIsPlaying: Bool,
        localPositionMs: Int
    ) -> Plan? {
        guard !state.isClosed, let track = state.currentTrack else {
            return nil
        }

        let target = state.positionMs(atServerMs: clock.serverNowMs(localNowMs: localNowMs))
        let shouldPlay = state.isPlaying

        if currentTrack?.id != track.id {
            return Plan(
                track: track,
                targetPositionMs: target,
                shouldPlay: shouldPlay,
                needsTrackLoad: true,
                needsSeek: true,
                driftMs: 0
            )
        }

        let drift = localPositionMs - target
        return Plan(
            track: track,
            targetPositionMs: target,
            shouldPlay: shouldPlay,
            needsTrackLoad: false,
            needsSeek: abs(drift) > seekThresholdMs,
            driftMs: drift
        )
    }
}
