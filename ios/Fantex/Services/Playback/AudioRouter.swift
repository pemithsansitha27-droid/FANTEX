import Foundation

/// Routes a `Track` to the `MusicSourceProtocol` registered for its `sourceType`
/// and guarantees a single active engine. The UI never references a concrete
/// source: `PlaybackCoordinator` asks the router to prepare a track, and the
/// router resolves Apple Music / Subsonic / local files transparently.
@MainActor
final class AudioRouter {
    private var sources: [SourceType: any MusicSourceProtocol] = [:]
    private(set) var activeSource: (any MusicSourceProtocol)?
    private(set) var activeSourceType: SourceType?

    init(sources: [any MusicSourceProtocol] = []) {
        for source in sources {
            register(source)
        }
    }

    func register(_ source: any MusicSourceProtocol) {
        sources[source.sourceType] = source
    }

    func source(for type: SourceType) -> (any MusicSourceProtocol)? {
        sources[type]
    }

    func displayName(for type: SourceType) -> String {
        sources[type]?.displayName ?? type.displayName
    }

    func availability(for type: SourceType) async -> SourceAvailability {
        guard let source = sources[type] else {
            return .unavailable("\(type.displayName) is not available in this build.")
        }
        return await source.availability()
    }

    /// Availability for every registered source, in `SourceType.allCases` order.
    func availabilityReport() async -> [SourceStatus] {
        var report: [SourceStatus] = []
        for type in SourceType.allCases where sources[type] != nil {
            report.append(SourceStatus(type: type, availability: await availability(for: type)))
        }
        return report
    }

    /// Runs the source's permission step (e.g. the Apple Music prompt), then reports availability.
    func requestAccess(for type: SourceType) async -> SourceAvailability {
        guard let source = sources[type] else {
            return .unavailable("\(type.displayName) is not available in this build.")
        }
        return await source.requestAccess()
    }

    /// Picks the source for `track.sourceType`, checks availability, stops any
    /// other active engine, installs `onEvent`, then loads the track paused at
    /// `startAtSeconds`. Throws `MusicSourceError` when the source cannot serve it.
    @discardableResult
    func prepare(
        track: Track,
        startAtSeconds: TimeInterval,
        onEvent: @escaping @MainActor (PlaybackSnapshot) -> Void
    ) async throws -> any MusicSourceProtocol {
        guard let source = sources[track.sourceType] else {
            throw MusicSourceError.notAvailable("\(track.sourceType.displayName) is not available in this build.")
        }

        switch await source.availability() {
        case .ready:
            break
        case .needsAuthorization(let reason):
            throw MusicSourceError.notAuthorized(reason)
        case .notConfigured(let reason), .unavailable(let reason):
            throw MusicSourceError.notAvailable(reason)
        }

        // Stop whatever was playing elsewhere before the new engine starts, so
        // switching Apple Music -> Subsonic -> local never overlaps audio.
        if let previous = activeSource, previous !== source {
            previous.onEvent = nil
            await previous.stop()
        }

        source.onEvent = onEvent
        activeSource = source
        activeSourceType = track.sourceType

        do {
            try await source.load(track, startAtSeconds: startAtSeconds)
        } catch {
            source.onEvent = nil
            activeSource = nil
            activeSourceType = nil
            throw error
        }
        return source
    }

    /// Stops every registered engine and clears the active route.
    func stopAll() async {
        for source in sources.values {
            source.onEvent = nil
            await source.stop()
        }
        activeSource = nil
        activeSourceType = nil
    }
}
