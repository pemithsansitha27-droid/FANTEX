import Foundation

/// A friend's playback snapshot as stored in `now_playing` and delivered by REST
/// (`GET /v1/friends`) and realtime (`presence:update`).
struct NowPlaying: Codable, Sendable, Hashable {
    let trackId: String
    let title: String
    let artist: String
    let artworkUrl: URL?
    let durationMs: Int?
    let sourceType: SourceType
    let progressMs: Int
    let isPlaying: Bool
    let updatedAt: Date

    var track: Track {
        Track(
            trackId: trackId,
            title: title,
            artist: artist,
            artworkUrl: artworkUrl,
            durationMs: durationMs,
            sourceType: sourceType
        )
    }

    var durationSeconds: TimeInterval? {
        durationMs.map { TimeInterval($0) / 1000 }
    }

    /// Progress at a server-clock instant. `progressMs` was sampled at `updatedAt`
    /// (both on the DB clock), so live progress is `progressMs + elapsed` while
    /// playing, clamped to the track duration.
    func progressMs(atServerMs serverMs: Int64) -> Int {
        let capMs = durationMs ?? Int.max
        let base = min(max(progressMs, 0), capMs)
        guard isPlaying else {
            return base
        }
        let updatedMs = Int64((updatedAt.timeIntervalSince1970 * 1000).rounded())
        let elapsed = max(0, serverMs - updatedMs)
        let projected = Int64(base) + elapsed
        return Int(min(max(0, projected), Int64(capMs)))
    }

    /// 0...1 progress at a server-clock instant, or nil when duration is unknown.
    func progressFraction(atServerMs serverMs: Int64) -> Double? {
        guard let durationMs, durationMs > 0 else {
            return nil
        }
        return Double(progressMs(atServerMs: serverMs)) / Double(durationMs)
    }
}

/// Payload the app sends with `presence:update`.
struct NowPlayingInput: Codable, Sendable, Hashable {
    let trackId: String
    let title: String
    let artist: String
    let artworkUrl: URL?
    let durationMs: Int?
    let sourceType: SourceType
    let progressMs: Int
    let isPlaying: Bool

    init(track: Track, progressMs: Int, isPlaying: Bool) {
        self.trackId = track.trackId
        self.title = track.title
        self.artist = track.artist
        self.artworkUrl = track.artworkUrl
        self.durationMs = track.durationMs
        self.sourceType = track.sourceType
        self.progressMs = max(0, progressMs)
        self.isPlaying = isPlaying
    }
}
