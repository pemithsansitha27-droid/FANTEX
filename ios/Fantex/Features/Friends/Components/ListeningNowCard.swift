import SwiftUI

/// One square "Listening now" card: square artwork with a play badge and a
/// source chip, a live progress hairline, then title, artist and the friend's
/// avatar + username.
struct ListeningNowCard: View {
    let friend: Friend
    /// Estimated 0...1 progress evaluated on a coarse timeline; nil hides the fill.
    let progress: (Date) -> Double?

    private var nowPlaying: NowPlaying? { friend.nowPlaying }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            artwork
                .padding(.bottom, 7)

            progressHairline
                .padding(.bottom, 7)

            Text(nowPlaying?.title ?? "Nothing playing")
                .font(Theme.Fonts.headline(15))
                .foregroundStyle(Theme.Palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Text(nowPlaying?.artist ?? "—")
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.bottom, 6)

            HStack(spacing: 7) {
                AvatarView(user: friend.user, size: 22)
                Text(friend.user.username)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(width: Theme.Layout.shelfCardWidth, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(friend.user.username) is listening to \(nowPlaying?.title ?? "nothing") by \(nowPlaying?.artist ?? "unknown")"
        )
    }

    // MARK: - Artwork

    private var artwork: some View {
        ArtworkView(
            url: nowPlaying?.artworkUrl,
            seed: nowPlaying?.trackId ?? friend.id.uuidString,
            cornerRadius: 22
        )
        .frame(width: Theme.Layout.shelfCardWidth, height: Theme.Layout.shelfCardWidth)
        .shadow(color: .black.opacity(0.45), radius: 16, x: 0, y: 10)
        .overlay(alignment: .bottomTrailing) {
            playBadge.padding(10)
        }
        .overlay(alignment: .topLeading) {
            if let source = nowPlaying?.sourceType {
                sourceChip(source).padding(10)
            }
        }
    }

    private var playBadge: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
            Circle()
                .fill(Theme.Palette.accent.opacity(0.94))
            Image(systemName: "play.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 1)
        }
        .frame(width: 36, height: 36)
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
        .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 8, x: 0, y: 4)
        .accessibilityHidden(true)
    }

    private func sourceChip(_ source: SourceType) -> some View {
        HStack(spacing: 4) {
            Image(systemName: source.symbolName)
                .font(.system(size: 9, weight: .bold))
            Text(source.displayName)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Capsule().fill(.black.opacity(0.45)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
        .accessibilityHidden(true)
    }

    // MARK: - Live progress

    private var progressHairline: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let fraction = progress(context.date)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(fraction == nil ? 0 : 0.10))
                    if let fraction {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Theme.Palette.accent, Theme.Palette.accentSoft],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(3, min(1, fraction) * proxy.size.width))
                    }
                }
            }
        }
        .frame(width: Theme.Layout.shelfCardWidth, height: 3)
        .accessibilityHidden(true)
    }
}
