import Foundation

/// Where a track's audio legally comes from. Raw values match the backend's
/// `sourceType` column and the Safari-free audio router in the app.
enum SourceType: String, Codable, Sendable, CaseIterable, Hashable {
    case appleMusic = "apple_music"
    case subsonic = "subsonic"
    case local = "local"

    var displayName: String {
        switch self {
        case .appleMusic: return "Apple Music"
        case .subsonic: return "Subsonic"
        case .local: return "On this iPhone"
        }
    }

    var symbolName: String {
        switch self {
        case .appleMusic: return "apple.logo"
        case .subsonic: return "externaldrive.connected.to.line.below"
        case .local: return "iphone"
        }
    }
}

/// Canonical track value shared by every screen and every audio source. The wire
/// shape is the same object the backend stores and broadcasts (`TrackDto`).
struct Track: Codable, Sendable, Hashable, Identifiable {
    let trackId: String
    let title: String
    let artist: String
    let artworkUrl: URL?
    let durationMs: Int?
    let sourceType: SourceType

    var id: String { "\(sourceType.rawValue):\(trackId)" }

    var duration: TimeInterval? {
        durationMs.map { TimeInterval($0) / 1000 }
    }
}

extension TimeInterval {
    /// `m:ss` (or `h:mm:ss` for long mixes) used by the mini player and jam HUD.
    var playbackClockText: String {
        let total = max(0, Int(self.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}
