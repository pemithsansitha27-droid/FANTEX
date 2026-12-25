import Foundation
import Observation

/// Drives the Friends tab: REST hydration of friends, requests and communities,
/// realtime `presence:update` / `friends:updated` handling, friend-request
/// actions and the jam-create / jam-join entry points.
@MainActor
@Observable
final class FriendsViewModel {
    // Data
    private(set) var friends: [Friend] = []
    private(set) var requests: FriendsRequests = .empty
    private(set) var communities: [Community] = []
    private(set) var totalUnread = 0

    // Load state
    private(set) var isLoading = false
    private(set) var hasLoadedOnce = false
    private(set) var loadError: String?
    private(set) var actionError: String?

    // Presentation state
    var isAddFriendPresented = false
    var isSettingsPresented = false
    var activeJam: JamState?
    private(set) var isCreatingJam = false
    private(set) var isJoiningJam = false
    private(set) var joinCodeError: String?

    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private let realtime: RealtimeClient
    @ObservationIgnored private let playback: PlaybackCoordinator
    /// Per-friend server-clock estimate derived from presence events.
    @ObservationIgnored private var presenceClocks: [UUID: ServerClockModel] = [:]
    @ObservationIgnored private var eventTasks: [Task<Void, Never>] = []
    @ObservationIgnored private var isActivated = false

    init(api: APIClient, realtime: RealtimeClient, playback: PlaybackCoordinator) {
        self.api = api
        self.realtime = realtime
        self.playback = playback
    }

    // MARK: - Derived state

    /// Friends who are playing right now, most recently active first.
    var listeningNow: [Friend] {
        friends
            .filter { $0.nowPlaying?.isPlaying == true }
            .sorted { ($0.nowPlaying?.updatedAt ?? .distantPast) > ($1.nowPlaying?.updatedAt ?? .distantPast) }
    }

    var incomingRequests: [FriendRequest] { requests.incoming }

    /// Badge shown on the Friends tab: community unread + incoming requests.
    var badgeCount: Int { totalUnread + requests.incoming.count }

    /// Community surfaced in the banner: the one with the most unread, else the first joined.
    var bannerCommunity: Community? {
        communities.max { $0.unreadCount < $1.unreadCount } ?? communities.first
    }

    /// 0...1 estimated live progress for a friend at `date`, using the clock
    /// sample from their latest `presence:update`. Nil until a sample exists.
    func liveProgress(for friend: Friend, at date: Date = Date()) -> Double? {
        guard
            let nowPlaying = friend.nowPlaying,
            nowPlaying.isPlaying,
            let clock = presenceClocks[friend.id],
            clock.offsetMs != nil
        else {
            return nil
        }
        let serverNow = clock.serverNowMs(localNowMs: ServerClockModel.localNowMs(date))
        return nowPlaying.progressFraction(atServerMs: Int64(serverNow.rounded()))
    }

    // MARK: - Lifecycle

    /// Hydrates from REST and subscribes to realtime events. Idempotent; call from `.task`.
    func activate() async {
        if !isActivated {
            isActivated = true
            startEventTasks()
        }
        await refreshAll(showSpinner: !hasLoadedOnce)
    }

    func refresh() async {
        await refreshAll(showSpinner: false)
    }

    /// Clears everything when the session ends.
    func reset() {
        friends = []
        requests = .empty
        communities = []
        totalUnread = 0
        hasLoadedOnce = false
        loadError = nil
        actionError = nil
        joinCodeError = nil
        activeJam = nil
        presenceClocks.removeAll()
    }

    func dismissActionError() {
        actionError = nil
    }

    // MARK: - Friend actions

    /// Sends a request by username. Returns nil on success, or a message for the Add Friend sheet.
    func sendFriendRequest(username rawUsername: String) async -> String? {
        let username = rawUsername.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard username.count >= 3 else {
            return "Usernames are at least 3 characters."
        }
        do {
            _ = try await api.sendFriendRequest(username: username)
            await refreshAll(showSpinner: false)
            return nil
        } catch let error as APIError {
            if error.code == "USER_NOT_FOUND" {
                return "No one has the username @\(username)."
            }
            return error.errorDescription ?? "Could not send the request."
        } catch {
            return "Could not reach the server. Check your connection."
        }
    }

    func acceptRequest(from userId: UUID) async {
        actionError = nil
        do {
            _ = try await api.acceptFriendRequest(from: userId)
            await refreshAll(showSpinner: false)
        } catch {
            actionError = Self.message(for: error)
        }
    }

    /// Declines an incoming request or cancels an outgoing one.
    func removeRequest(with userId: UUID) async {
        actionError = nil
        do {
            try await api.removeFriend(userId)
            await refreshAll(showSpinner: false)
        } catch {
            actionError = Self.message(for: error)
        }
    }

    // MARK: - Jams

    /// Starts a jam hosted by the caller, seeded with whatever is playing locally
    /// plus the local up-next queue. Any jam the caller hosted before is closed server-side.
    func createJam() async {
        guard !isCreatingJam else { return }
        isCreatingJam = true
        actionError = nil
        defer { isCreatingJam = false }

        do {
            let state = try await realtime.createJam(
                controlMode: .hostOnly,
                track: playback.currentTrack,
                queue: playback.upNext
            )
            activeJam = state
        } catch {
            actionError = Self.jamMessage(for: error)
        }
    }

    /// Joins a room by code. Returns true when `activeJam` was set.
    func joinJam(code rawCode: String) async -> Bool {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 6, code.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            joinCodeError = "Jam codes are 6 letters or numbers."
            return false
        }
        guard !isJoiningJam else { return false }

        isJoiningJam = true
        joinCodeError = nil
        defer { isJoiningJam = false }

        do {
            activeJam = try await realtime.joinJam(code: code)
            return true
        } catch let payload as ServerErrorPayload {
            joinCodeError = payload.code == "JAM_NOT_FOUND"
                ? "No jam matches that code. Check it and try again."
                : payload.message
            return false
        } catch {
            joinCodeError = Self.jamMessage(for: error)
            return false
        }
    }

    func clearJoinCodeError() {
        joinCodeError = nil
    }

    /// Called by the jam room when the user leaves or closes it.
    func dismissJam() {
        activeJam = nil
    }

    // MARK: - Realtime

    private func startEventTasks() {
        for task in eventTasks {
            task.cancel()
        }
        eventTasks = [
            Task { [weak self] in
                guard let self else { return }
                for await update in self.realtime.presenceUpdates() {
                    self.apply(presence: update)
                }
            },
            Task { [weak self] in
                guard let self else { return }
                for await change in self.realtime.friendsUpdates() {
                    self.apply(friendsUpdate: change)
                }
            },
        ]
    }

    private func apply(presence update: PresenceUpdate) {
        // Feed the per-friend clock estimate used for live progress interpolation.
        var clock = presenceClocks[update.userId] ?? ServerClockModel()
        clock.observe(
            serverTimestampMs: update.serverTimestampMs,
            localTimestampMs: ServerClockModel.localNowMs()
        )
        presenceClocks[update.userId] = clock

        guard hasLoadedOnce else { return } // the initial REST load already includes these snapshots

        if let index = friends.firstIndex(where: { $0.user.id == update.userId }) {
            let existing = friends[index]
            friends[index] = Friend(user: existing.user, since: existing.since, nowPlaying: update.nowPlaying)
        } else {
            // A listening friend this device did not know about yet (new friendship).
            Task { [weak self] in
                await self?.refreshAll(showSpinner: false)
            }
        }
    }

    private func apply(friendsUpdate update: FriendsUpdatedPayload) {
        presenceClocks[update.userId] = nil
        Task { [weak self] in
            await self?.refreshAll(showSpinner: false)
        }
    }

    // MARK: - Loading

    private func refreshAll(showSpinner: Bool) async {
        if showSpinner {
            isLoading = true
        }
        defer {
            isLoading = false
        }

        do {
            async let friendsTask = api.friends()
            async let requestsTask = api.friendRequests()
            async let communitiesTask = api.communities()
            let (loadedFriends, loadedRequests, loadedCommunities) = try await (friendsTask, requestsTask, communitiesTask)

            friends = loadedFriends
            requests = loadedRequests
            communities = loadedCommunities.communities
            totalUnread = loadedCommunities.totalUnread
            loadError = nil
            hasLoadedOnce = true
        } catch {
            if !hasLoadedOnce {
                loadError = Self.message(for: error)
            }
        }
    }

    // MARK: - Message helpers

    private static func message(for error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.errorDescription ?? "Request failed."
        }
        return error.localizedDescription
    }

    private static func jamMessage(for error: Error) -> String {
        if let failure = error as? WebSocketManager.Failure {
            return failure.errorDescription ?? "The realtime connection is unavailable."
        }
        if let payload = error as? ServerErrorPayload {
            return payload.message
        }
        return "Couldn't reach the jam service. Check your connection."
    }
}
