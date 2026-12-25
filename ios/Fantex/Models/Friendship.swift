import Foundation

enum FriendshipStatus: String, Codable, Sendable, Hashable {
    case pending
    case accepted
}

/// A row of `friendships`. `requesterId` is the user who sent the request;
/// `addresseeId` is the one who can accept it.
struct Friendship: Codable, Sendable, Hashable {
    let requesterId: UUID
    let addresseeId: UUID
    let status: FriendshipStatus
    let createdAt: Date
    let acceptedAt: Date?
}

/// An accepted friend plus their latest playback snapshot.
struct Friend: Codable, Sendable, Hashable, Identifiable {
    let user: User
    let since: Date
    let nowPlaying: NowPlaying?

    var id: UUID { user.id }
}

/// An incoming or outgoing pending request.
struct FriendRequest: Codable, Sendable, Hashable, Identifiable {
    let user: User
    let requestedAt: Date

    var id: UUID { user.id }
}

struct FriendsRequests: Codable, Sendable, Hashable {
    let incoming: [FriendRequest]
    let outgoing: [FriendRequest]

    static let empty = FriendsRequests(incoming: [], outgoing: [])
}

/// Response of `POST /v1/friends/requests`.
struct SendFriendRequestResult: Codable, Sendable, Hashable {
    let friendship: Friendship
    let autoAccepted: Bool
}

struct FriendshipEnvelope: Codable, Sendable, Hashable {
    let friendship: Friendship
}

struct FriendsEnvelope: Codable, Sendable, Hashable {
    let friends: [Friend]
}

struct SendFriendRequestBody: Codable, Sendable {
    let username: String
}
