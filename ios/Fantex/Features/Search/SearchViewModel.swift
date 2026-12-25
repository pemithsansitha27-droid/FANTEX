import Foundation
import MusicKit
import Observation

/// Debounced Apple Music catalog search for the search sheet. Results are mapped
/// to `Track(sourceType: .appleMusic)` so playing one goes straight through
/// `PlaybackCoordinator` → `AudioRouter` → `AppleMusicSource`.
@MainActor
@Observable
final class SearchViewModel {
    var query = ""

    private(set) var results: [Track] = []
    private(set) var isSearching = false
    private(set) var errorMessage: String?
    private(set) var authorization: MusicAuthorization.Status = MusicAuthorization.currentStatus

    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var lastSearchedTerm = ""

    var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var canSearch: Bool {
        authorization == .authorized && trimmedQuery.count >= 2
    }

    func refreshAuthorization() {
        authorization = MusicAuthorization.currentStatus
    }

    /// Presents the system Apple Music permission prompt, then searches if a query is waiting.
    func requestAccess() async {
        authorization = await MusicAuthorization.request()
        if authorization == .authorized, trimmedQuery.count >= 2 {
            scheduleSearch()
        }
    }

    /// Debounced entry point; call from `.onChange(of: query)`.
    func scheduleSearch() {
        searchTask?.cancel()
        let term = trimmedQuery
        guard term.count >= 2 else {
            results = []
            isSearching = false
            errorMessage = nil
            lastSearchedTerm = ""
            return
        }
        guard term != lastSearchedTerm else { return }
        guard authorization == .authorized else {
            results = []
            errorMessage = nil
            return
        }

        isSearching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            await self.search(term: term)
        }
    }

    private func search(term: String) async {
        lastSearchedTerm = term
        do {
            var request = MusicCatalogSearchRequest(term: term, types: [Song.self])
            request.limit = 25
            let response = try await request.response()
            guard !Task.isCancelled else { return }
            results = response.songs.map(Self.track(from:))
            errorMessage = nil
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            errorMessage = "Apple Music search failed. Check your connection and try again."
        }
        isSearching = false
    }

    private static func track(from song: Song) -> Track {
        Track(
            trackId: song.id.rawValue,
            title: song.title,
            artist: song.artistName,
            artworkUrl: song.artwork?.url(width: 600, height: 600),
            durationMs: song.duration.map { Int(($0 * 1000).rounded()) },
            sourceType: .appleMusic
        )
    }
}
