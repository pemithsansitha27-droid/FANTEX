import Foundation

enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case delete = "DELETE"
}

/// Declarative description of one backend REST call. Bodies are encoded with the
/// shared wire encoder (`JSONEncoder.fantex()`); auth is opt-out for the public
/// `/v1/auth/*` endpoints.
struct APIEndpoint: Sendable {
    let method: HTTPMethod
    let path: String
    let queryItems: [URLQueryItem]
    let body: Data?
    let requiresAuth: Bool

    init(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        requiresAuth: Bool = true
    ) {
        self.method = method
        self.path = path
        self.queryItems = queryItems
        self.body = body
        self.requiresAuth = requiresAuth
    }

    static func get(_ path: String, query: [URLQueryItem] = [], authenticated: Bool = true) -> APIEndpoint {
        APIEndpoint(method: .get, path: path, queryItems: query, requiresAuth: authenticated)
    }

    static func delete(_ path: String, authenticated: Bool = true) -> APIEndpoint {
        APIEndpoint(method: .delete, path: path, requiresAuth: authenticated)
    }

    static func post(_ path: String, authenticated: Bool = true) -> APIEndpoint {
        APIEndpoint(method: .post, path: path, requiresAuth: authenticated)
    }

    static func post<Body: Encodable>(_ path: String, body: Body, authenticated: Bool = true) -> APIEndpoint {
        let encoded = (try? JSONEncoder.fantex().encode(body)) ?? Data()
        return APIEndpoint(method: .post, path: path, body: encoded, requiresAuth: authenticated)
    }

    func url(baseURL: URL) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let basePath = components.path.hasSuffix("/") ? String(components.path.dropLast()) : components.path
        let suffix = path.hasPrefix("/") ? path : "/" + path
        components.path = basePath + suffix
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }
}

/// Typed REST surface over `APIClient`. Each method maps to one row of the
/// backend README's REST table.
extension APIClient {
    // MARK: Auth (public)

    func register(email: String, password: String, username: String) async throws -> AuthSession {
        try await send(APIEndpoint.post(
            "/v1/auth/register",
            body: EmailCredentials(email: email, password: password, username: username),
            authenticated: false
        ))
    }

    func login(email: String, password: String) async throws -> AuthSession {
        try await send(APIEndpoint.post(
            "/v1/auth/login",
            body: EmailCredentials(email: email, password: password),
            authenticated: false
        ))
    }

    func signInWithApple(identityToken: String, username: String?) async throws -> AuthSession {
        try await send(APIEndpoint.post(
            "/v1/auth/apple",
            body: AppleSignInRequest(identityToken: identityToken, username: username),
            authenticated: false
        ))
    }

    func refreshSession(refreshToken: String) async throws -> AuthSession {
        try await send(APIEndpoint.post(
            "/v1/auth/refresh",
            body: RefreshTokenRequest(refreshToken: refreshToken),
            authenticated: false
        ))
    }

    func logout(refreshToken: String) async throws {
        try await sendNoContent(APIEndpoint.post(
            "/v1/auth/logout",
            body: RefreshTokenRequest(refreshToken: refreshToken),
            authenticated: false
        ))
    }

    func currentUser() async throws -> User {
        let envelope: UserEnvelope = try await send(APIEndpoint.get("/v1/auth/me"))
        return envelope.user
    }

    // MARK: Friends

    func friends() async throws -> [Friend] {
        let envelope: FriendsEnvelope = try await send(APIEndpoint.get("/v1/friends"))
        return envelope.friends
    }

    func friendRequests() async throws -> FriendsRequests {
        try await send(APIEndpoint.get("/v1/friends/requests"))
    }

    /// 201 pending, or 200 when the other side had already requested (auto-accepted).
    func sendFriendRequest(username: String) async throws -> SendFriendRequestResult {
        try await send(APIEndpoint.post("/v1/friends/requests", body: SendFriendRequestBody(username: username)))
    }

    func acceptFriendRequest(from userId: UUID) async throws -> Friendship {
        let envelope: FriendshipEnvelope = try await send(APIEndpoint.post("/v1/friends/requests/\(userId.uuidString.lowercased())/accept"))
        return envelope.friendship
    }

    /// Cancels a sent request, declines an incoming one, or unfriends.
    func removeFriend(_ userId: UUID) async throws {
        try await sendNoContent(APIEndpoint.delete("/v1/friends/\(userId.uuidString.lowercased())"))
    }

    // MARK: Communities

    func communities() async throws -> CommunityList {
        try await send(APIEndpoint.get("/v1/communities"))
    }

    func createCommunity(name: String, description: String?) async throws -> Community {
        let envelope: CommunityEnvelope = try await send(APIEndpoint.post(
            "/v1/communities",
            body: CreateCommunityBody(name: name, description: description)
        ))
        return envelope.community
    }

    func joinCommunity(_ communityId: UUID) async throws -> Community {
        let envelope: CommunityEnvelope = try await send(APIEndpoint.post("/v1/communities/\(communityId.uuidString.lowercased())/join"))
        return envelope.community
    }

    func communityMessages(communityId: UUID, limit: Int = 30, beforeId: String? = nil) async throws -> CommunityMessagesPage {
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let beforeId {
            query.append(URLQueryItem(name: "beforeId", value: beforeId))
        }
        return try await send(APIEndpoint.get(
            "/v1/communities/\(communityId.uuidString.lowercased())/messages",
            query: query
        ))
    }

    func postCommunityMessage(communityId: UUID, body: String) async throws -> CommunityMessage {
        let envelope: CommunityMessageEnvelope = try await send(APIEndpoint.post(
            "/v1/communities/\(communityId.uuidString.lowercased())/messages",
            body: PostCommunityMessageBody(body: body)
        ))
        return envelope.message
    }

    /// Marks the community read and returns the caller's new total unread badge.
    func markCommunityRead(_ communityId: UUID) async throws -> Int {
        let envelope: CommunityUnreadEnvelope = try await send(APIEndpoint.post("/v1/communities/\(communityId.uuidString.lowercased())/read"))
        return envelope.totalUnread
    }

    // MARK: Jams

    func lookupJam(code: String) async throws -> JamLookup {
        let encoded = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? code
        let envelope: JamLookupEnvelope = try await send(APIEndpoint.get("/v1/jams/\(encoded)"))
        return envelope.jam
    }
}
