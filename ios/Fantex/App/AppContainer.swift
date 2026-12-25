import Foundation
import Observation

/// Static configuration read from `Info.plist` (see `ios/Config/Info.plist`).
struct AppConfiguration: Sendable {
    let apiBaseURL: URL
    let subsonic: SubsonicConfiguration

    static let current: AppConfiguration = {
        let info = Bundle.main.infoDictionary ?? [:]
        let fallbackAPI = URL(string: "http://127.0.0.1:8080")!

        let apiString = (info["FantexAPIBaseURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let apiBaseURL = URL(string: apiString) ?? fallbackAPI

        let subsonicBase = (info["FantexSubsonicBaseURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let subsonic = SubsonicConfiguration(
            baseURL: subsonicBase.isEmpty ? nil : URL(string: subsonicBase),
            username: (info["FantexSubsonicUsername"] as? String) ?? "",
            password: (info["FantexSubsonicPassword"] as? String) ?? ""
        )

        return AppConfiguration(apiBaseURL: apiBaseURL, subsonic: subsonic)
    }()
}

/// Publishes the local playback snapshot as `presence:update` whenever playback
/// changes, throttled so position ticks do not flood the socket: a change of
/// track or play/pause state publishes immediately, progress-only updates at
/// most every 4 seconds.
@MainActor
final class PresencePublisher {
    private let realtime: RealtimeClient
    private let minimumInterval: TimeInterval
    private var lastPublishedAt: Date = .distantPast
    private var lastTrackId: String?
    private var lastIsPlaying: Bool?

    init(playback: PlaybackCoordinator, realtime: RealtimeClient, minimumInterval: TimeInterval = 4) {
        self.realtime = realtime
        self.minimumInterval = minimumInterval
        playback.onStateChange = { [weak self] state in
            self?.handle(state)
        }
    }

    private func handle(_ state: PlaybackCoordinator.State?) {
        guard let state else { return }

        switch state.status {
        case .playing, .paused:
            break
        case .idle, .loading, .ended, .failed:
            return
        }

        let input = NowPlayingInput(
            track: state.track,
            progressMs: Int((state.positionSeconds * 1000).rounded()),
            isPlaying: state.isPlaying
        )

        let now = Date()
        let trackOrPlaybackChanged = lastTrackId != input.trackId || lastIsPlaying != input.isPlaying
        guard trackOrPlaybackChanged || now.timeIntervalSince(lastPublishedAt) >= minimumInterval else {
            return
        }

        lastTrackId = input.trackId
        lastIsPlaying = input.isPlaying
        lastPublishedAt = now
        realtime.postPresence(input)
    }
}

/// Composition root for the iOS app. Builds infrastructure, audio sources,
/// stores, the realtime client and feature view models once and hands them to
/// SwiftUI through the environment (see `FantexApp`).
@MainActor
@Observable
final class AppContainer {
    let configuration: AppConfiguration

    // Infrastructure
    let apiClient: APIClient
    let realtime: RealtimeClient
    let audioRouter: AudioRouter

    // App-wide state
    let session: SessionStore
    let playback: PlaybackCoordinator
    let router: AppRouter

    // Feature view models
    let friends: FriendsViewModel
    let communities: CommunitiesViewModel

    @ObservationIgnored private let presence: PresencePublisher

    init(configuration: AppConfiguration = .current) {
        self.configuration = configuration

        let api = APIClient(baseURL: configuration.apiBaseURL)
        let realtime = RealtimeClient()
        self.apiClient = api
        self.realtime = realtime

        // The three legal, ad-free sources behind one protocol. Order only
        // affects the status lists; tracks always route by their own sourceType.
        let audioRouter = AudioRouter(sources: [
            AppleMusicSource(),
            SubsonicSource(configuration: configuration.subsonic),
            LocalFileSource(),
        ])
        self.audioRouter = audioRouter

        let playback = PlaybackCoordinator(router: audioRouter)
        self.playback = playback

        let session = SessionStore(baseURL: configuration.apiBaseURL, api: api, realtime: realtime)
        self.session = session

        self.router = AppRouter()
        self.friends = FriendsViewModel(api: api, realtime: realtime, playback: playback)
        self.communities = CommunitiesViewModel(api: api)

        // Hooks playback.onStateChange so playback changes become presence:update events.
        self.presence = PresencePublisher(playback: playback, realtime: realtime)
    }
}
