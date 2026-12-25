import Foundation

enum CommunityRole: String, Codable, Sendable, Hashable {
    case owner
    case admin
    case member
}

/// The caller's membership view of a community, including their unread counter.
struct Community: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    let name: String
    let description: String?
    let avatarUrl: URL?
    let role: CommunityRole
    let unreadCount: Int
    let lastReadAt: Date?
    let joinedAt: Date

    var isOwner: Bool { role == .owner }
}

struct CommunityList: Codable, Sendable, Hashable {
    let communities: [Community]
    let totalUnread: Int

    static let empty = CommunityList(communities: [], totalUnread: 0)
}

struct CommunityMessage: Codable, Sendable, Hashable, Identifiable {
    let id: String
    let communityId: UUID
    let author: User
    let body: String
    let createdAt: Date
}

struct CommunityMessagesPage: Codable, Sendable, Hashable {
    let messages: [CommunityMessage]
    let nextBeforeId: String?
}

struct CommunityEnvelope: Codable, Sendable, Hashable {
    let community: Community
}

struct CommunityMessageEnvelope: Codable, Sendable, Hashable {
    let message: CommunityMessage
}

struct CommunityUnreadEnvelope: Codable, Sendable, Hashable {
    let totalUnread: Int
}

struct CreateCommunityBody: Codable, Sendable {
    let name: String
    let description: String?
}

struct PostCommunityMessageBody: Codable, Sendable {
    let body: String
}
