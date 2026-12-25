import SwiftUI

/// Docked mini player that floats directly above the floating tab bar.
///
/// Layout: artwork with a live equalizer chip · title + "artist · elapsed /
/// duration" with a source glyph · optional next-track button · coral play/pause
/// button. A hairline progress bar runs along the bottom edge of the glass card.
struct MiniPlayerView: View {
    let track: Track
    let isPlaying: Bool
    let isLoading: Bool
    /// 0...1, or nil when the duration is unknown (hidden hairline).
    let progress: Double?
    let elapsedText: String?
    let canSkipNext: Bool
    let onTap: () -> Void
    let onTogglePlay: () -> Void
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    artwork
                    titleBlock
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Now playing: \(track.title) by \(track.artist)")
            .accessibilityHint("Opens the player")

            controls
        }
        .padding(.leading, 10)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .background {
            ZStack(alignment: .bottom) {
                GlassBackground(cornerRadius: 24, tint: Theme.Palette.accent, strokeOpacity: 0.24)
                progressBar
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 12)
    }

    private var artwork: some View {
        ArtworkView(url: track.artworkUrl, seed: track.id, cornerRadius: 14)
            .frame(width: 46, height: 46)
            .overlay(alignment: .bottomTrailing) {
                if isPlaying {
                    EqualizerGlyph(isAnimating: true, tint: Theme.Palette.mint)
                        .padding(4)
                        .background(Circle().fill(.black.opacity(0.6)))
                        .offset(x: 5, y: 5)
                }
            }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(track.title)
                .font(Theme.Fonts.headline(15))
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            HStack(spacing: 5) {
                Image(systemName: track.sourceType.symbolName)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Theme.Palette.textTertiary)
                Text(subtitle)
                    .font(Theme.Fonts.caption(12.5))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var subtitle: String {
        if let elapsedText {
            return "\(track.artist) · \(elapsedText)"
        }
        return track.artist
    }

    private var progressBar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.white.opacity(0.08))
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [Theme.Palette.accent, Theme.Palette.accentSoft],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, min(1, progress ?? 0)) * proxy.size.width)
                    .animation(.linear(duration: 0.25), value: progress)
            }
        }
        .frame(height: 2.5)
        .padding(.horizontal, 12)
        .padding(.bottom, 2)
        .opacity(progress == nil ? 0 : 1)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack(spacing: 2) {
            if canSkipNext {
                Button(action: onNext) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next track")
            }

            Button(action: onTogglePlay) {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                        .shadow(color: Theme.Palette.accent.opacity(0.4), radius: 8, x: 0, y: 3)

                    if isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .scaleEffect(0.7)
                    } else {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: isPlaying ? 0 : 1)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
        }
    }
}
