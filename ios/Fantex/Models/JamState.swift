import Foundation

enum JamControlMode: String, Codable, Sendable, Hashable {
    case hostOnly = "host_only"
    case collaborative

    var displayName: String {
        switch self {
        case .hostOnly: return "Host controls playback"
        case .collaborative: return "Everyone can control playback"
        }
    }
}

struct JamParticipant: Codable, Sendable, Hashable, Identifiable {
    let userId: UUID
    let username: String
    let avatarUrl: URL?
    let joinedAt: Date

    var id: UUID { userId }
}

struct JamQueueItem: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    let position: Int
    let track: Track
    let addedBy: UUID?
    let createdAt: Date
}

/// Authoritative room snapshot broadcast as `jam:state`. `positionMs`,
/// `startedAtMs`, `isPlaying` and `serverTimestampMs` form the shared playback
/// anchor defined by the backend (`backend/src/domain/jam-clock.ts`).
struct JamState: Codable, Sendable, Hashable, Identifiable {
    let roomId: UUID
    let code: String
    let hostId: UUID
    let controlMode: JamControlMode
    let currentTrack: Track?
    let positionMs: Int
    let startedAtMs: Int64
    let isPlaying: Bool
    let participants: [JamParticipant]
    let queue: [JamQueueItem]
    let closedAt: Date?
    let createdAt: Date
    let serverTimestampMs: Int64

    var id: UUID { roomId }
    var isClosed: Bool { closedAt != nil }

    func isHost(_ userId: UUID) -> Bool {
        hostId == userId
    }

    func canControlPlayback(userId: UUID) -> Bool {
        guard !isClosed else { return false }
        return isHost(userId) || controlMode == .collaborative
    }

    /// Room position at a server-clock instant (milliseconds since epoch).
    func positionMs(atServerMs serverMs: Double) -> Int {
        JamPlaybackClock.positionMs(
            atServerMs: serverMs,
            anchorMs: positionMs,
            startedAtMs: startedAtMs,
            isPlaying: isPlaying,
            durationMs: currentTrack?.durationMs
        )
    }
}

/// Public preview returned by `GET /v1/jams/:code`.
struct JamLookup: Codable, Sendable, Hashable {
    let code: String
    let isOpen: Bool
    let host: User
    let participantCount: Int
    let createdAt: Date
}

struct JamLookupEnvelope: Codable, Sendable, Hashable {
    let jam: JamLookup
}

/// Pure playback-anchor math, identical to `backend/src/domain/jam-clock.ts`:
///
///     positionMs(at: T) = isPlaying
///       ? clamp(positionMs + (T - startedAtMs), 0, durationMs)
///       : clamp(positionMs, 0, durationMs)
///
/// `T`, `startedAtMs` and `anchorMs` all live on the server clock.
enum JamPlaybackClock {
    static func clampPosition(_ positionMs: Double, durationMs: Int?) -> Int {
        let floored = max(0, floor(positionMs))
        if let durationMs, durationMs > 0 {
            return Int(min(floored, Double(durationMs)))
        }
        return Int(min(floored, Double(Int.max)))
    }

    static func positionMs(
        atServerMs serverMs: Double,
        anchorMs: Int,
        startedAtMs: Int64,
        isPlaying: Bool,
        durationMs: Int?
    ) -> Int {
        guard isPlaying else {
            return clampPosition(Double(anchorMs), durationMs: durationMs)
        }
        let elapsed = max(0, serverMs - Double(startedAtMs))
        return clampPosition(Double(anchorMs) + elapsed, durationMs: durationMs)
    }
}
