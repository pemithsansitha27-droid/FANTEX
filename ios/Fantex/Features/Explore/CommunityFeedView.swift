import SwiftUI

/// Message feed for one community: chat-style list (newest at the bottom),
/// "Load older" keyset pagination, and a composer. Opening the feed marks it
/// read, which clears its contribution to the Friends tab badge.
struct CommunityFeedView: View {
    let community: Community

    @Environment(CommunitiesViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var draft = ""
    @FocusState private var composerFocused: Bool

    private let bottomAnchor = "feed.bottom"

    var body: some View {
        NavigationStack {
            content
                .background(Theme.Palette.backgroundElevated.ignoresSafeArea())
                .navigationTitle(community.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Close") { dismiss() }
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .toolbarBackground(Theme.Palette.backgroundElevated, for: .navigationBar)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    composer
                }
        }
        .presentationBackground(Theme.Palette.backgroundElevated)
        .task {
            await model.openFeed(community)
        }
        .onDisappear {
            model.closeFeed()
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if model.isLoadingFeed && model.messages.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Theme.Palette.accentSoft)
                Text("Loading messages…")
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let feedError = model.feedError, model.messages.isEmpty {
            ContentUnavailableView {
                Label("Couldn't load the feed", systemImage: "exclamationmark.triangle.fill")
            } description: {
                Text(feedError)
            } actions: {
                Button("Try again") {
                    Task { await model.reloadFeed() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.Palette.accent)
            }
            .padding(24)
        } else if model.messages.isEmpty {
            ContentUnavailableView(
                "No messages yet",
                systemImage: "bubble.left.and.bubble.right",
                description: Text("Say hello to \(community.name).")
            )
            .padding(24)
        } else {
            messageList
        }
    }

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if model.nextBeforeId != nil {
                        Button {
                            Task { await model.loadOlderMessages() }
                        } label: {
                            HStack(spacing: 6) {
                                if model.isLoadingOlder {
                                    ProgressView()
                                        .progressViewStyle(.circular)
                                        .tint(Theme.Palette.textSecondary)
                                        .scaleEffect(0.7)
                                }
                                Text(model.isLoadingOlder ? "Loading…" : "Load older messages")
                                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.Palette.textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isLoadingOlder)
                    }

                    ForEach(model.messages) { message in
                        messageBubble(message)
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(bottomAnchor)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .onChange(of: model.messages.count, initial: true) { oldCount, newCount in
                guard newCount > 0 else { return }
                if oldCount == newCount {
                    // First layout of an already-loaded page: jump without animating.
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                } else {
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo(bottomAnchor, anchor: .bottom)
                    }
                }
            }
        }
    }

    private func messageBubble(_ message: CommunityMessage) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(user: message.author, size: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(message.author.username)
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text(message.createdAt, style: .relative)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.Palette.textTertiary)
                }
                Text(message.body)
                    .font(Theme.Fonts.body(15))
                    .foregroundStyle(Theme.Palette.textPrimary.opacity(0.94))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
                    )
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(message.author.username): \(message.body)")
    }

    // MARK: - Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let postError = model.postError {
                Text(postError)
                    .font(Theme.Fonts.caption(12))
                    .foregroundStyle(Theme.Palette.danger)
                    .padding(.horizontal, 4)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("Message \(community.name)", text: $draft, axis: .vertical)
                    .font(Theme.Fonts.body(15.5))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1...4)
                    .focused($composerFocused)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.white.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(
                                composerFocused ? Theme.Palette.accent.opacity(0.6) : Color.white.opacity(0.10),
                                lineWidth: 1
                            )
                    )

                Button(action: send) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 44, height: 44)
                        if model.isPosting {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(.white)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .opacity(canSend ? 1 : 0.4)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("Send message")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isPosting
    }

    private func send() {
        guard canSend else { return }
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await model.postMessage(body) {
                draft = ""
            }
        }
    }
}
