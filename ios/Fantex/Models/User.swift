import Foundation

/// Public profile returned by the backend (`UserDto`).
struct User: Codable, Sendable, Hashable, Identifiable {
    let id: UUID
    let username: String
    let avatarUrl: URL?
    let createdAt: Date
}

extension User {
    /// Two-letter monogram used when no avatar image is available.
    var monogram: String {
        let letters = username.filter { $0.isLetter || $0.isNumber }.prefix(2)
        return letters.isEmpty ? "?" : String(letters).uppercased()
    }

    var handle: String { "@\(username)" }

    /// Stable palette index derived from the user id, for avatar fallbacks.
    var colorSeed: Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.uuidString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Int(hash % 1_000)
    }
}

/// Auth state persisted in the Keychain.
struct AuthSession: Codable, Sendable, Hashable {
    let user: User
    let tokens: AuthTokens
}

struct AuthTokens: Codable, Sendable, Hashable {
    let tokenType: String
    let accessToken: String
    let accessTokenExpiresAt: Date
    let refreshToken: String
    let refreshTokenExpiresAt: Date
}

extension AuthSession {
    /// True when the access token is expired or expires within `leeway` seconds.
    func accessTokenIsStale(now: Date = Date(), leeway: TimeInterval = 30) -> Bool {
        tokens.accessTokenExpiresAt.addingTimeInterval(-leeway) <= now
    }
}

/// Body of `POST /v1/auth/login` and `POST /v1/auth/register`.
struct EmailCredentials: Codable, Sendable {
    let email: String
    let password: String
    var username: String?
}

struct AppleSignInRequest: Codable, Sendable {
    let identityToken: String
    let username: String?
}

struct RefreshTokenRequest: Codable, Sendable {
    let refreshToken: String
}

struct UserEnvelope: Codable, Sendable {
    let user: User
}
