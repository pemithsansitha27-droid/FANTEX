import Foundation

/// Socket.IO event names shared with `backend/src/domain/realtime.ts`.
enum RealtimeEvent {
    static let presenceUpdate = "presence:update"
    static let friendsUpdated = "friends:updated"
    static let jamCreate = "jam:create"
    static let jamJoin = "jam:join"
    static let jamLeave = "jam:leave"
    static let jamControl = "jam:control"
    static let jamState = "jam:state"
}

/// Server -> client `presence:update`: an accepted friend's playback snapshot.
struct PresenceUpdate: Codable, Sendable, Hashable {
    let userId: UUID
    let nowPlaying: NowPlaying
    let serverTimestampMs: Int64
}

/// Server -> client `friends:updated`: friendship accepted or removed.
struct FriendsUpdatedPayload: Codable, Sendable, Hashable {
    let reason: String
    let userId: UUID

    var isRemoval: Bool { reason == "removed" }
}
