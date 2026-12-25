import SwiftUI

/// Community banner card: the most active community by unread count, the total
/// unread badge, and an "Open" button that jumps straight to the community feed.
struct CommunityBannerCard: View {
    let community: Community?
    let communityCount: Int
    let totalUnread: Int
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            iconTile

            VStack(alignment: .leading, spacing: 4) {
                Text(headline)
                    .font(Theme.Fonts.headline(16.5))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button(action: onOpen) {
                HStack(spacing: 5) {
                    Text("Open")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(Theme.Palette.textPrimary)
                .padding(.horizontal, 16)
                .frame(height: 38)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.12)))
                .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.20), lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(totalUnread > 0 ? "Open community, \(totalUnread) unread" : "Open community")
        }
        .padding(16)
        .glassCard(cornerRadius: Theme.Radius.card, tint: Theme.Palette.accent)
    }

    private var iconTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 52, height: 52)
                .shadow(color: Theme.Palette.accent.opacity(0.40), radius: 10, x: 0, y: 5)
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 52, height: 52)
        .overlay(alignment: .topTrailing) {
            if totalUnread > 0 {
                UnreadBadge(count: totalUnread)
                    .offset(x: 7, y: -6)
            }
        }
        .accessibilityHidden(true)
    }

    private var headline: String {
        community?.name ?? "Community"
    }

    private var subtitle: String {
        if let community {
            if totalUnread > 0 {
                return totalUnread == 1
                    ? "1 new message across your clubs"
                    : "\(totalUnread) new messages while you were away"
            }
            return communityCount > 1
                ? "\(communityCount) clubs · you're all caught up"
                : "You're all caught up"
        }
        return "Join a listening club and see what everyone is playing."
    }
}
