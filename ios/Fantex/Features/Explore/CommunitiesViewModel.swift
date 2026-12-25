import Foundation
import Observation

/// Drives the Explore tab: the caller's communities (with unread totals), the
/// create-community flow, and the paginated message feed of one community.
@MainActor
@Observable
final class CommunitiesViewModel {
    // List
    private(set) var communities: [Community] = []
    private(set) var totalUnread = 0
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var errorMessage: String?

    // Create sheet
    var isCreatePresented = false
    private(set) var isCreating = false
    private(set) var createError: String?

    // Feed
    private(set) var feedCommunity: Community?
    /// Oldest -> newest, ready for a chat-style list.
    private(set) var messages: [CommunityMessage] = []
    private(set) var nextBeforeId: String?
    private(set) var isLoadingFeed = false
    private(set) var isLoadingOlder = false
    private(set) var feedError: String?
    private(set) var isPosting = false
    private(set) var postError: String?

    @ObservationIgnored private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    var unreadByCommunityId: [UUID: Int] {
        Dictionary(uniqueKeysWithValues: communities.map { ($0.id, $0.unreadCount) })
    }

    // MARK: - List

    func activate() async {
        await load(showSpinner: !hasLoaded)
    }

    func load(showSpinner: Bool = false) async {
        if showSpinner {
            isLoading = true
        }
        defer {
            isLoading = false
        }

        do {
            let list = try await api.communities()
            communities = list.communities
            totalUnread = list.totalUnread
            errorMessage = nil
            hasLoaded = true
        } catch {
            if !hasLoaded {
                errorMessage = Self.message(for: error)
            }
        }
    }

    // MARK: - Create

    func openCreate() {
        createError = nil
        isCreatePresented = true
    }

    func dismissCreate() {
        createError = nil
        isCreatePresented = false
    }

    func dismissCreateError() {
        createError = nil
    }

    /// Creates a community (caller becomes owner). Returns true on success.
    func create(name rawName: String, description rawDescription: String) async -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = rawDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            createError = "Give your community a name."
            return false
        }
        guard !isCreating else { return false }

        isCreating = true
        createError = nil
        defer {
            isCreating = false
        }

        do {
            _ = try await api.createCommunity(name: name, description: description.isEmpty ? nil : description)
            isCreatePresented = false
            await load()
            return true
        } catch let error as APIError {
            createError = error.code == "COMMUNITY_NAME_TAKEN"
                ? "That name is already taken. Try another."
                : (error.errorDescription ?? "Could not create the community.")
            return false
        } catch {
            createError = "Could not reach the server. Check your connection."
            return false
        }
    }

    // MARK: - Feed

    func openFeed(_ community: Community) async {
        feedCommunity = community
        messages = []
        nextBeforeId = nil
        feedError = nil
        postError = nil
        await reloadFeed()
        await markRead(community.id)
    }

    func closeFeed() {
        feedCommunity = nil
        messages = []
        nextBeforeId = nil
        feedError = nil
        postError = nil
    }

    func reloadFeed() async {
        guard let community = feedCommunity else { return }
        isLoadingFeed = true
        feedError = nil
        defer {
            isLoadingFeed = false
        }

        do {
            let page = try await api.communityMessages(communityId: community.id, limit: 30, beforeId: nil)
            guard feedCommunity?.id == community.id else { return }
            messages = Array(page.messages.reversed())
            nextBeforeId = page.nextBeforeId
        } catch {
            feedError = Self.message(for: error)
        }
    }

    func loadOlderMessages() async {
        guard let community = feedCommunity, let cursor = nextBeforeId, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer {
            isLoadingOlder = false
        }

        do {
            let page = try await api.communityMessages(communityId: community.id, limit: 30, beforeId: cursor)
            guard feedCommunity?.id == community.id else { return }
            messages.insert(contentsOf: Array(page.messages.reversed()), at: 0)
            nextBeforeId = page.nextBeforeId
        } catch {
            feedError = Self.message(for: error)
        }
    }

    /// Posts a message to the open feed. Returns true when it was appended.
    func postMessage(_ rawBody: String) async -> Bool {
        guard let community = feedCommunity else { return false }
        let body = rawBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !isPosting else { return false }

        isPosting = true
        postError = nil
        defer {
            isPosting = false
        }

        do {
            let message = try await api.postCommunityMessage(communityId: community.id, body: body)
            if feedCommunity?.id == community.id {
                messages.append(message)
            }
            return true
        } catch {
            postError = Self.message(for: error)
            return false
        }
    }

    /// Clears this community's unread counter and refreshes the list/badge totals.
    func markRead(_ communityId: UUID) async {
        do {
            totalUnread = try await api.markCommunityRead(communityId)
            await load()
        } catch {
            // Best effort: the unread badge simply stays until the next refresh.
        }
    }

    func dismissPostError() {
        postError = nil
    }

    private static func message(for error: Error) -> String {
        if let apiError = error as? APIError {
            return apiError.errorDescription ?? "Request failed."
        }
        return error.localizedDescription
    }
}
