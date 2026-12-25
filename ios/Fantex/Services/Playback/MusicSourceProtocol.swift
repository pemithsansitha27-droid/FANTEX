import Foundation

/// Whether a source can play right now, and why not when it cannot.
enum SourceAvailability: Equatable, Sendable {
    case ready
    case needsAuthorization(String)
    case notConfigured(String)
    case unavailable(String)

    var isReady: Bool { self == .ready }

    var summary: String {
        switch self {
        case .ready:
            return "Ready"
        case .needsAuthorization(let reason), .notConfigured(let reason), .unavailable(let reason):
            return reason
        }
    }
}

/// Playback status reported by audio engines to the coordinator.
enum PlaybackStatus: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case ended
    case failed(String)
}

/// Engine-originated state change. Engines emit these on the main actor whenever
/// playback state, position, duration or track changes.
struct PlaybackSnapshot: Equatable, Sendable {
    let status: PlaybackStatus
    let positionSeconds: TimeInterval
    let durationSeconds: TimeInterval?
    let trackId: String?
}

enum MusicSourceError: Error, LocalizedError, Equatable, Sendable {
    case notAvailable(String)
    case unsupportedTrack
    case trackNotFound(String)
    case notAuthorized(String)
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notAvailable(let reason):
            return reason
        case .unsupportedTrack:
            return "This audio source cannot play that track."
        case .trackNotFound(let title):
            return "“\(title)” could not be found at this source."
        case .notAuthorized(let reason):
            return reason
        case .failed(let reason):
            return reason
        }
    }
}

/// Contract every legal, ad-free audio backend implements:
///
///  * `AppleMusicSource`  — Apple Music catalog through MusicKit (requires a subscription)
///  * `SubsonicSource`    — a self-hosted Subsonic / Navidrome server over HTTP streaming
///  * `LocalFileSource`   — files on the device through AVFoundation
///
/// The UI and `PlaybackCoordinator` only ever talk to this protocol, so adding or
/// swapping a source never touches a screen.
@MainActor
protocol MusicSourceProtocol: AnyObject {
    var sourceType: SourceType { get }
    var displayName: String { get }

    /// Can this source play right now (authorised, configured, reachable)?
    func availability() async -> SourceAvailability

    /// Loads `track`, paused at `startAtSeconds`, and prepares it for immediate
    /// playback. Engine state changes are delivered through `onEvent`.
    func load(_ track: Track, startAtSeconds: TimeInterval) async throws
    func play() async throws
    func pause() async
    func seek(toSeconds seconds: TimeInterval) async
    func stop() async

    /// Assigned by `AudioRouter` for the active source. Always invoked on the main actor.
    var onEvent: (@MainActor (PlaybackSnapshot) -> Void)? { get set }
}

extension MusicSourceProtocol {
    /// Asks for whatever permission the source needs (system authorisation
    /// prompt, etc.). Sources without a permission step just report availability.
    func requestAccess() async -> SourceAvailability {
        await availability()
    }
}

/// Availability of one registered source, for the Settings and Home status lists.
struct SourceStatus: Identifiable, Equatable, Sendable {
    let type: SourceType
    let availability: SourceAvailability

    var id: SourceType { type }
}
