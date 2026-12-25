import AVFoundation
import CryptoKit
import Foundation

/// Connection to a self-hosted Subsonic-compatible server (Subsonic, Navidrome,
/// Gonic, Airsonic). Supplied from `Info.plist` keys `FantexSubsonicBaseURL`,
/// `FantexSubsonicUsername`, `FantexSubsonicPassword` by `AppContainer`.
struct SubsonicConfiguration: Equatable, Sendable {
    let baseURL: URL?
    let username: String
    let password: String

    var isConfigured: Bool {
        baseURL != nil && !username.isEmpty && !password.isEmpty
    }

    static let unconfigured = SubsonicConfiguration(baseURL: nil, username: "", password: "")
}

enum SubsonicCredentials {
    /// Subsonic token auth: `t = md5(password + salt)`, `s = salt`.
    static func streamURL(configuration: SubsonicConfiguration, trackId: String, salt: String) -> URL? {
        guard let baseURL = configuration.baseURL else { return nil }
        var components = URLComponents(
            url: baseURL.appendingPathComponent("rest/stream"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "id", value: trackId),
            URLQueryItem(name: "u", value: configuration.username),
            URLQueryItem(name: "t", value: md5Hex(salt + configuration.password)),
            URLQueryItem(name: "s", value: salt),
            URLQueryItem(name: "v", value: "1.16.1"),
            URLQueryItem(name: "c", value: "Fantex"),
            URLQueryItem(name: "f", value: "json"),
        ]
        return components?.url
    }

    static func md5Hex(_ string: String) -> String {
        Insecure.MD5.hash(data: Data(string.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
    }
}

/// Streams tracks from a Subsonic/Navidrome server through `AVPlayer`.
/// Nothing is downloaded to disk and nothing is injected between tracks.
@MainActor
final class SubsonicSource: MusicSourceProtocol {
    let sourceType: SourceType = .subsonic
    let displayName = "Subsonic"
    var onEvent: (@MainActor (PlaybackSnapshot) -> Void)?

    private let configuration: SubsonicConfiguration
    private let player = AVPlayer()
    private var currentTrack: Track?
    private var timeObserver: Any?
    private var loadGeneration = 0
    private var didEmitEnd = false

    init(configuration: SubsonicConfiguration) {
        self.configuration = configuration
        player.automaticallyWaitsToMinimizeStalling = true
    }

    func availability() async -> SourceAvailability {
        guard configuration.isConfigured else {
            return .notConfigured("Add your Navidrome / Subsonic server URL, username, and password to stream from it.")
        }
        return .ready
    }

    func load(_ track: Track, startAtSeconds: TimeInterval) async throws {
        guard track.sourceType == .subsonic else {
            throw MusicSourceError.unsupportedTrack
        }
        guard configuration.isConfigured else {
            throw MusicSourceError.notAvailable("Subsonic is not configured on this device.")
        }

        let salt = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        guard let url = SubsonicCredentials.streamURL(configuration: configuration, trackId: track.trackId, salt: salt) else {
            throw MusicSourceError.unsupportedTrack
        }

        loadGeneration += 1
        let generation = loadGeneration
        removeTimeObserver()
        player.pause()
        player.replaceCurrentItem(with: nil)
        didEmitEnd = false
        currentTrack = track

        let startSeconds = max(0, startAtSeconds)
        onEvent?(PlaybackSnapshot(
            status: .loading,
            positionSeconds: startSeconds,
            durationSeconds: track.duration,
            trackId: track.trackId
        ))

        let asset = AVURLAsset(url: url)
        let playable: Bool
        do {
            playable = try await asset.load(.isPlayable)
        } catch {
            if generation == loadGeneration {
                throw MusicSourceError.failed("Could not reach the Subsonic server: \(error.localizedDescription)")
            }
            return
        }
        guard generation == loadGeneration else { return }
        guard playable else {
            throw MusicSourceError.failed("The Subsonic server did not return playable audio for “\(track.title)”.")
        }

        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        let start = CMTime(seconds: startSeconds, preferredTimescale: 600)
        _ = await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        guard generation == loadGeneration else { return }

        attachTimeObserver()
        onEvent?(PlaybackSnapshot(
            status: .paused,
            positionSeconds: startSeconds,
            durationSeconds: track.duration,
            trackId: track.trackId
        ))
    }

    func play() async throws {
        guard let track = currentTrack, player.currentItem != nil else {
            throw MusicSourceError.failed("No Subsonic track is loaded.")
        }
        didEmitEnd = false
        player.play()
        onEvent?(PlaybackSnapshot(
            status: .playing,
            positionSeconds: player.currentTime().seconds,
            durationSeconds: duration(for: track),
            trackId: track.trackId
        ))
    }

    func pause() async {
        guard let track = currentTrack else { return }
        player.pause()
        onEvent?(PlaybackSnapshot(
            status: .paused,
            positionSeconds: player.currentTime().seconds,
            durationSeconds: duration(for: track),
            trackId: track.trackId
        ))
    }

    func seek(toSeconds seconds: TimeInterval) async {
        guard let track = currentTrack, player.currentItem != nil else { return }
        let target = max(0, seconds)
        let time = CMTime(seconds: target, preferredTimescale: 600)
        _ = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        onEvent?(PlaybackSnapshot(
            status: player.timeControlStatus == .playing ? .playing : .paused,
            positionSeconds: target,
            durationSeconds: duration(for: track),
            trackId: track.trackId
        ))
    }

    func stop() async {
        loadGeneration += 1
        removeTimeObserver()
        player.pause()
        player.replaceCurrentItem(with: nil)
        currentTrack = nil
        onEvent?(PlaybackSnapshot(status: .idle, positionSeconds: 0, durationSeconds: nil, trackId: nil))
    }

    // MARK: - Private

    private func attachTimeObserver() {
        removeTimeObserver()
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            let seconds = time.seconds
            Task { @MainActor [weak self] in
                self?.handleTick(seconds)
            }
        }
    }

    private func removeTimeObserver() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
    }

    private func handleTick(_ seconds: TimeInterval) {
        guard let track = currentTrack, !didEmitEnd else { return }
        let knownDuration = duration(for: track)

        switch player.timeControlStatus {
        case .playing:
            if let knownDuration, knownDuration > 0, seconds >= knownDuration - 0.35 {
                didEmitEnd = true
                removeTimeObserver()
                onEvent?(PlaybackSnapshot(
                    status: .ended,
                    positionSeconds: knownDuration,
                    durationSeconds: knownDuration,
                    trackId: track.trackId
                ))
                return
            }
            onEvent?(PlaybackSnapshot(
                status: .playing,
                positionSeconds: seconds,
                durationSeconds: knownDuration,
                trackId: track.trackId
            ))
        case .waitingToPlayAtSpecifiedRate:
            onEvent?(PlaybackSnapshot(
                status: .loading,
                positionSeconds: seconds,
                durationSeconds: knownDuration,
                trackId: track.trackId
            ))
        default:
            break
        }
    }

    /// Prefers the duration reported by the stream when available, else the catalogue value.
    private func duration(for track: Track) -> TimeInterval? {
        if let itemDuration = player.currentItem?.duration, itemDuration.isNumeric {
            let seconds = itemDuration.seconds
            if seconds.isFinite, seconds > 0 {
                return seconds
            }
        }
        return track.duration
    }
}
