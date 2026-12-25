import SwiftUI

/// Incoming friend requests with Accept / Decline actions. FriendsView hides
/// this card when there are no pending incoming requests.
struct FriendRequestsCard: View {
    let requests: [FriendRequest]
    let onAccept: (FriendRequest) -> Void
    let onDecline: (FriendRequest) -> Void

    @State private var handledIds: Set<UUID> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Friend requests")
                    .font(Theme.Fonts.title(18))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                UnreadBadge(count: requests.count, tint: Theme.Palette.mint)
                Spacer(minLength: 0)
            }

            ForEach(requests) { request in
                requestRow(request)
                if request.id != requests.last?.id {
                    Divider().overlay(Color.white.opacity(0.06))
                }
            }
        }
        .padding(16)
        .glassCard(cornerRadius: Theme.Radius.card, tint: Theme.Palette.mint)
    }

    private func requestRow(_ request: FriendRequest) -> some View {
        let isHandled = handledIds.contains(request.id)

        return HStack(spacing: 12) {
            AvatarView(user: request.user, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(request.user.username)
                    .font(Theme.Fonts.headline(15))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text("wants to be friends")
                    .font(Theme.Fonts.caption(12.5))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }

            Spacer(minLength: 6)

            Button {
                guard !isHandled else { return }
                handledIds.insert(request.id)
                onAccept(request)
            } label: {
                Text("Accept")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(Capsule().fill(Theme.Palette.accent))
                    .opacity(isHandled ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .disabled(isHandled)
            .accessibilityLabel("Accept friend request from \(request.user.username)")

            Button {
                guard !isHandled else { return }
                handledIds.insert(request.id)
                onDecline(request)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .opacity(isHandled ? 0.5 : 1)
            }
            .buttonStyle(.plain)
            .disabled(isHandled)
            .accessibilityLabel("Decline friend request from \(request.user.username)")
        }
        .opacity(isHandled ? 0.6 : 1)
    }
}
