import SwiftUI

/// Horizontal "Listening now" shelf: a live section header followed by square
/// cards for every friend who is currently playing, or a calm glass empty state.
struct ListeningNowShelf: View {
    let friends: [Friend]
    let progress: (Friend, Date) -> Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
                .screenPadding()

            if friends.isEmpty {
                emptyState
                    .screenPadding()
            } else {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(friends) { friend in
                            ListeningNowCard(friend: friend) { date in
                                progress(friend, date)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.screen)
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if !friends.isEmpty {
                LiveDot()
            }
            Text("Listening now")
                .font(Theme.Fonts.title(20))
                .foregroundStyle(Theme.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)

            if !friends.isEmpty {
                Text("\(friends.count)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.Palette.accentSoft)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Theme.Palette.accent.opacity(0.18)))
                    .contentTransition(.numericText())
            }

            Spacer(minLength: 0)
        }
    }

    private var emptyState: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Theme.Palette.mint.opacity(0.14))
                    .frame(width: 52, height: 52)
                Image(systemName: "waveform")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.Palette.mint)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Nobody's playing right now")
                    .font(Theme.Fonts.headline(15.5))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text("Start something from Search or Library and your friends will see it here.")
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(16)
        .glassCard(cornerRadius: 24)
    }
}
