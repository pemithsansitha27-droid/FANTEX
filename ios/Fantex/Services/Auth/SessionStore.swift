import Foundation
import Observation

/// Owns the signed-in session: persists it in the Keychain, authenticates via
/// e-mail / Apple, keeps access tokens fresh (deduplicated refresh + periodic
/// maintenance), and keeps the realtime socket authenticated alongside REST.
@MainActor
@Observable
final class SessionStore {
    private(set) var session: AuthSession?
    private(set) var isRestoring = true
    private(set) var isAuthenticating = false
    private(set) var authError: String?
    private(set) var realtimeError: String?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let realtime: RealtimeClient
    @ObservationIgnored private let keychain: KeychainTokenStore
    @ObservationIgnored private let baseURL: URL
    @ObservationIgnored private var refreshTask: Task<AuthSession?, Never>?
    @ObservationIgnored private var maintenanceTask: Task<Void, Never>?

    init(
        baseURL: URL,
        api: APIClient,
        realtime: RealtimeClient,
        keychain: KeychainTokenStore = KeychainTokenStore()
    ) {
        self.baseURL = baseURL
        self.api = api
        self.realtime = realtime
        self.keychain = keychain

        api.accessTokenProvider = { [weak self] in self?.session?.tokens.accessToken }
        api.reauthorize = { [weak self] in await self?.refreshAccessToken() }
    }

    var isSignedIn: Bool { session != nil }

    /// Live realtime connection state. Reading it in a view body observes the
    /// underlying `WebSocketManager` (the socket is an `@Observable` itself).
    var realtimeState: WebSocketManager.ConnectionState { realtime.state }

    /// Restores a stored session, refreshes it if stale, and opens the realtime socket.
    func bootstrap() async {
        defer { isRestoring = false }
        guard let stored = keychain.load() else { return }

        session = stored
        realtime.updateAccessToken(stored.tokens.accessToken)
        if stored.accessTokenIsStale() {
            _ = await refreshAccessToken()
        }
        await reconnectRealtime()
        startMaintenance()
    }

    // MARK: - Credentials

    func register(email: String, password: String, username: String) async -> Bool {
        await authenticate {
            try await self.api.register(email: email, password: password, username: username)
        }
    }

    func signIn(email: String, password: String) async -> Bool {
        await authenticate {
            try await self.api.login(email: email, password: password)
        }
    }

    func signInWithApple(identityToken: String, username: String?) async -> Bool {
        await authenticate {
            try await self.api.signInWithApple(identityToken: identityToken, username: username)
        }
    }

    func clearAuthError() {
        authError = nil
    }

    /// Local sign-out is immediate; server-side refresh-family revocation is best effort.
    func signOut() async {
        guard let current = session else { return }
        let refreshToken = current.tokens.refreshToken

        maintenanceTask?.cancel()
        maintenanceTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        session = nil
        authError = nil
        realtimeError = nil
        keychain.clear()
        realtime.disconnect()

        let api = self.api
        Task {
            try? await api.logout(refreshToken: refreshToken)
        }
    }

    // MARK: - Token refresh

    /// Returns a fresh access token, or nil when the session can no longer be
    /// refreshed. Concurrent callers share one in-flight refresh.
    func refreshAccessToken() async -> String? {
        guard let current = session else { return nil }
        if let refreshTask {
            return (await refreshTask.value)?.tokens.accessToken
        }

        let task = Task { [weak self] () -> AuthSession? in
            guard let self else { return nil }
            do {
                let refreshed = try await self.api.refreshSession(refreshToken: current.tokens.refreshToken)
                _ = try? self.adopt(refreshed)
                return self.session
            } catch {
                if Self.isSessionRejection(error) {
                    self.expireSession()
                }
                return nil
            }
        }
        refreshTask = task
        let result = await task.value
        refreshTask = nil
        return result?.tokens.accessToken
    }

    // MARK: - Realtime

    /// Connects the realtime socket if it is not already connected or retrying.
    func reconnectRealtime() async {
        guard let current = session else { return }
        switch realtime.state {
        case .connected, .connecting, .reconnecting:
            return
        case .disconnected:
            break
        }

        var token = current.tokens.accessToken
        if current.accessTokenIsStale() {
            token = await refreshAccessToken() ?? token
        }
        guard let latest = session else { return }
        token = latest.tokens.accessToken

        do {
            realtimeError = nil
            try await realtime.connect(baseURL: baseURL, accessToken: token)
        } catch {
            realtimeError = Self.message(for: error)
        }
    }

    // MARK: - Private

    private func authenticate(_ operation: @escaping @MainActor () async throws -> AuthSession) async -> Bool {
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }

        do {
            let newSession = try await operation()
            try adopt(newSession)
            await reconnectRealtime()
            startMaintenance()
            return true
        } catch {
            authError = Self.message(for: error)
            return false
        }
    }

    /// Installs a new session in memory, on the socket, and in the Keychain.
    private func adopt(_ newSession: AuthSession) throws {
        session = newSession
        realtime.updateAccessToken(newSession.tokens.accessToken)
        try keychain.save(newSession)
    }

    private func expireSession() {
        session = nil
        keychain.clear()
        realtime.disconnect()
        authError = "Your session expired. Sign in again."
    }

    /// Periodically refreshes a nearly expired access token and revives a socket
    /// that gave up (for example after a reconnect handshake was rejected).
    private func startMaintenance() {
        maintenanceTask?.cancel()
        maintenanceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(240))
                guard !Task.isCancelled, let self, let current = self.session else { return }

                if current.accessTokenIsStale(leeway: 480) {
                    _ = await self.refreshAccessToken()
                }
                if self.session != nil, self.realtime.state == .disconnected {
                    await self.reconnectRealtime()
                }
            }
        }
    }

    private static func isSessionRejection(_ error: Error) -> Bool {
        if let apiError = error as? APIError, apiError.isUnauthorized {
            return true
        }
        return false
    }

    private static func message(for error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.errorDescription ?? "Request failed."
        }
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }
}
