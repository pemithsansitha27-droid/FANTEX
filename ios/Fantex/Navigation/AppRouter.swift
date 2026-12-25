import Foundation
import Observation

/// Tabs of the signed-in shell, in the visual order of the floating pill.
enum AppTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case home
    case explore
    case friends
    case library

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return "Home"
        case .explore: return "Explore"
        case .friends: return "Friends"
        case .library: return "Library"
        }
    }

    var symbolName: String {
        switch self {
        case .home: return "house.fill"
        case .explore: return "safari.fill"
        case .friends: return "person.2.fill"
        case .library: return "books.vertical.fill"
        }
    }
}

/// Navigation state shared across the shell: the selected tab, the search
/// sheet, and the community the Explore tab should open when the Friends
/// community banner's "Open" button is tapped.
@MainActor
@Observable
final class AppRouter {
    var selectedTab: AppTab = .friends
    var isSearchPresented = false
    /// Set by `openCommunity(_:)`; consumed by ExploreView when it appears.
    var pendingCommunityId: UUID?

    func openCommunity(_ communityId: UUID?) {
        pendingCommunityId = communityId
        selectedTab = .explore
    }

    func presentSearch() {
        isSearchPresented = true
    }

    func dismissSearch() {
        isSearchPresented = false
    }
}
