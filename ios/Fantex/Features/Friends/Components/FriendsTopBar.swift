import SwiftUI

/// Top bar of the Friends tab: big rounded title with a live subtitle, plus the
/// Add Friend (with pending-request badge) and Settings glass buttons.
struct FriendsTopBar: View {
    let listeningCount: Int
    let pendingRequestCount: Int
    let onAddFriend: () -> Void
    let onSettings: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Friends")
                    .font(Theme.Fonts.display(34))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: 6) {
                    if listeningCount > 0 {
                        LiveDot()
                        Text("\(listeningCount) listening now")
                            .font(Theme.Fonts.caption(13))
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .contentTransition(.numericText())
                    } else {
                        Image(systemName: "waveform")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.Palette.textTertiary)
                        Text("See what your people are playing")
                            .font(Theme.Fonts.caption(13))
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
            }

            Spacer(minLength: 0)

            GlassIconButton(
                systemName: "person.badge.plus",
                accessibilityLabel: pendingRequestCount > 0 ? "Add friend, \(pendingRequestCount) pending requests" : "Add friend",
                badgeCount: pendingRequestCount,
                action: onAddFriend
            )
            GlassIconButton(
                systemName: "gearshape.fill",
                accessibilityLabel: "Settings",
                action: onSettings
            )
        }
    }
}
