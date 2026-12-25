import SwiftUI

/// Explore tab: the caller's listening clubs (communities) with unread badges,
/// an entry point to start a new community, and the community feed presented
/// when a club is opened (including from the Friends community banner).
struct ExploreView: View {
    @Environment(CommunitiesViewModel.self) private var model
    @Environment(AppRouter.self) private var router

    @State private var selectedCommunity: Community?

    var body: some View {
        @Bindable var model = model

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if model.communities.isEmpty, model.isLoading, !model.hasLoaded {
                    loadingRow
                } else if model.communities.isEmpty, let error = model.errorMessage {
                    errorCard(error)
                } else if model.communities.isEmpty {
                    emptyState
                } else {
                    communityList
                    Button { model.openCreate() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                            Text("Start another community")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                        }
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(Capsule(style: .continuous).fill(Color.white.opacity(0.08)))
                        .overlay(Capsule(style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, Theme.Layout.dockClearance)
            .screenPadding()
        }
        .scrollIndicators(.hidden)
        .refreshable { await model.load() }
        .background(Color.clear)
        .task { await model.activate() }
        .task(id: router.pendingCommunityId) {
            guard let pendingId = router.pendingCommunityId else { return }
            if !model.hasLoaded {
                await model.load()
            }
            if let match = model.communities.first(where: { $0.id == pendingId }) ?? model.communities.first {
                selectedCommunity = match
            }
            router.pendingCommunityId = nil
        }
        .sheet(item: $selectedCommunity) { community in
            CommunityFeedView(community: community)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.Palette.backgroundElevated)
        }
        .sheet(isPresented: $model.isCreatePresented) {
            CreateCommunitySheet()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.Palette.backgroundElevated)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Explore")
                    .font(Theme.Fonts.display(34))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(model.totalUnread > 0 ? "\(model.totalUnread) unread across your clubs" : "Listening clubs for your people")
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .contentTransition(.numericText())
            }
            Spacer(minLength: 0)
            GlassIconButton(
                systemName: "plus",
                accessibilityLabel: "Start a community",
                action: { model.openCreate() }
            )
        }
    }

    // MARK: - States

    private var loadingRow: some View {
        HStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(Theme.Palette.accentSoft)
            Text("Loading your communities…")
                .font(Theme.Fonts.body(15))
                .foregroundStyle(Theme.Palette.textSecondary)
            Spacer(minLength: 0)
        }
        .padding(18)
        .glassCard(cornerRadius: 24)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Couldn't load communities", systemImage: "exclamationmark.triangle.fill")
                .font(Theme.Fonts.headline(16))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text(message)
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await model.load(showSpinner: true) }
            } label: {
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

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.Palette.accent.opacity(0.14))
                    .frame(width: 76, height: 76)
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }
            Text("No clubs yet")
                .font(Theme.Fonts.title(21))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Start a community for your crew — share what's on repeat, swap recommendations, and keep the unread count honest.")
                .font(Theme.Fonts.body(14.5))
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.openCreate() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                    Text("Start a community")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(height: 46)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                )
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .glassCard(cornerRadius: Theme.Radius.hero, tint: Theme.Palette.accent)
    }

    // MARK: - List

    private var communityList: some View {
        VStack(spacing: 12) {
            ForEach(model.communities) { community in
                Button {
                    selectedCommunity = community
                } label: {
                    communityRow(community)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    community.unreadCount > 0
                        ? "\(community.name), \(community.unreadCount) unread"
                        : community.name
                )
                .accessibilityHint("Opens the community feed")
            }
        }
    }

    private func communityRow(_ community: Community) -> some View {
        HStack(spacing: 14) {
            CommunityGlyph(name: community.name, size: 50)

            VStack(alignment: .leading, spacing: 3) {
                Text(community.name)
                    .font(Theme.Fonts.headline(16.5))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .lineLimit(1)
                Text(community.description ?? (community.isOwner ? "You own this club" : "Member"))
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if community.unreadCount > 0 {
                UnreadBadge(count: community.unreadCount)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.Palette.textTertiary)
        }
        .padding(14)
        .glassCard(cornerRadius: 24)
    }
}

/// Deterministic gradient tile with the community's initial.
struct CommunityGlyph: View {
    let name: String
    var size: CGFloat = 50

    private static let pairs: [(UInt32, UInt32)] = [
        (0xFF6B4A, 0xB23A5E),
        (0x6FA8FF, 0x3D4FC4),
        (0x55E0B8, 0x1B7F7A),
        (0xFFC65C, 0xC2572E),
        (0xB38CFF, 0x5B3AB8),
    ]

    var body: some View {
        let pair = Self.pairs[Int(StableHash.value(name) % UInt64(Self.pairs.count))]
        let initial = name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "#"

        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(hex: pair.0), Color(hex: pair.1)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text(initial)
                .font(.system(size: size * 0.42, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Sheet for creating a community. Reads/writes `CommunitiesViewModel` from the
/// environment; the view model closes the sheet on success.
private struct CreateCommunitySheet: View {
    @Environment(CommunitiesViewModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var about = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 18) {
                Text("Start a listening club")
                    .font(Theme.Fonts.title(24))
                    .foregroundStyle(Theme.Palette.textPrimary)

                VStack(alignment: .leading, spacing: 8) {
                    Text("NAME")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Theme.Palette.textTertiary)
                    TextField("Sunday Vinyl Club", text: $name)
                        .font(Theme.Fonts.body(16.5))
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .focused($nameFocused)
                        .submitLabel(.next)
                        .onSubmit { nameFocused = false }
                        .onChange(of: name) { _, _ in model.dismissCreateError() }
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .background(fieldChrome)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("ABOUT (OPTIONAL)")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.2)
                        .foregroundStyle(Theme.Palette.textTertiary)
                    TextField("What is this club about?", text: $about, axis: .vertical)
                        .font(Theme.Fonts.body(16))
                        .foregroundStyle(Theme.Palette.textPrimary)
                        .lineLimit(2...4)
                        .padding(16)
                        .background(fieldChrome)
                }

                if let error = model.createError {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(Theme.Fonts.caption(13))
                        .foregroundStyle(Theme.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    Task {
                        _ = await model.create(name: name, description: about)
                    }
                } label: {
                    HStack(spacing: 8) {
                        if model.isCreating {
                            ProgressView().progressViewStyle(.circular).tint(.white)
                        }
                        Text(model.isCreating ? "Creating…" : "Create community")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    )
                    .opacity(canSubmit ? 1 : 0.45)
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)

                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.Palette.backgroundElevated.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .toolbarBackground(Theme.Palette.backgroundElevated, for: .navigationBar)
        }
        .onAppear { nameFocused = true }
    }

    private var canSubmit: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isCreating
    }

    private var fieldChrome: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
    }
}
