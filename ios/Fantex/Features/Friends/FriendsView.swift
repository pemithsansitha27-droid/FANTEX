import SwiftUI

/// Friends tab. Composes the top bar, the horizontal "Listening now" shelf,
/// pending requests, the community banner card (unread count + Open) and the
/// Jams card ("Start a Jam" CTA + "Have a code?" join row).
struct FriendsView: View {
    @Environment(FriendsViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                FriendsTopBar(
                    listeningCount: model.listeningNow.count,
                    pendingRequestCount: model.incomingRequests.count,
                    onAddFriend: { model.isAddFriendPresented = true },
                    onSettings: { model.isSettingsPresented = true }
                )
                .screenPadding()

                if !model.hasLoadedOnce, let loadError = model.loadError {
                    LoadErrorCard(message: loadError) {
                        Task { await model.refresh() }
                    }
                    .screenPadding()
                } else if model.isLoading && !model.hasLoadedOnce {
                    loadingState
                        .screenPadding()
                } else {
                    ListeningNowShelf(friends: model.listeningNow) { friend, date in
                        model.liveProgress(for: friend, at: date)
                    }

                    if !model.incomingRequests.isEmpty {
                        FriendRequestsCard(
                            requests: model.incomingRequests,
                            onAccept: { request in
                                Task { await model.acceptRequest(from: request.user.id) }
                            },
                            onDecline: { request in
                                Task { await model.removeRequest(with: request.user.id) }
                            }
                        )
                        .screenPadding()
                    }

                    if !model.requests.outgoing.isEmpty {
                        outgoingRequestsCard
                            .screenPadding()
                    }

                    CommunityBannerCard(
                        community: model.bannerCommunity,
                        communityCount: model.communities.count,
                        totalUnread: model.totalUnread,
                        onOpen: { router.openCommunity(model.bannerCommunity?.id) }
                    )
                    .screenPadding()

                    JamsCard(
                        isCreating: model.isCreatingJam,
                        isJoining: model.isJoiningJam,
                        joinError: model.joinCodeError,
                        onStartJam: { Task { await model.createJam() } },
                        onJoinCode: { code in await model.joinJam(code: code) },
                        onCodeChanged: { model.clearJoinCodeError() }
                    )
                    .screenPadding()
                }
            }
            .padding(.top, 10)
            .padding(.bottom, Theme.Layout.dockClearance)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refresh() }
        .background(Color.clear)
        .task { await model.activate() }
        .sheet(isPresented: $model.isAddFriendPresented) {
            AddFriendSheet { username in
                await model.sendFriendRequest(username: username)
            }
        }
        .sheet(isPresented: $model.isSettingsPresented) {
            SettingsSheet()
        }
        .alert("Something went wrong", isPresented: actionErrorBinding) {
            Button("OK", role: .cancel) {
                model.dismissActionError()
            }
        } message: {
            Text(model.actionError ?? "")
        }
    }

    // MARK: - Subviews

    private var loadingState: some View {
        HStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(Theme.Palette.accentSoft)
            Text("Loading your friends…")
                .font(Theme.Fonts.body(15))
                .foregroundStyle(Theme.Palette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private var outgoingRequestsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(model.requests.outgoing) { request in
                HStack(spacing: 10) {
                    AvatarView(user: request.user, size: 30)
                    Text("Waiting for @\(request.user.username) to accept")
                        .font(Theme.Fonts.caption(13))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button("Cancel") {
                        Task { await model.removeRequest(with: request.user.id) }
                    }
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.Palette.accentSoft)
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel friend request to \(request.user.username)")
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 20)
    }

    private var actionErrorBinding: Binding<Bool> {
        Binding(
            get: { model.actionError != nil },
            set: { isPresented in
                if !isPresented {
                    model.dismissActionError()
                }
            }
        )
    }
}

/// Inline error card with a retry button, shown when the first load fails.
private struct LoadErrorCard: View {
    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Couldn't load your friends", systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Fonts.headline(16))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text(message)
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onRetry) {
                Text("Try again")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .background(Capsule().fill(Theme.Palette.accent))
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .glassCard(cornerRadius: 24)
    }
}
