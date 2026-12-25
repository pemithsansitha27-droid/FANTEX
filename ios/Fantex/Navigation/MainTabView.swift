import SwiftUI

/// Signed-in shell: ambient backdrop, the four tabs, the docked mini player and
/// the floating tab bar + circular search button. The dock lives in a bottom
/// `safeAreaInset`, so tab content scrolls beneath the glass.
struct MainTabView: View {
    @Environment(AppRouter.self) private var router
    @Environment(FriendsViewModel.self) private var friends
    @Environment(PlaybackCoordinator.self) private var playback

    var body: some View {
        @Bindable var router = router
        @Bindable var friends = friends

        ZStack {
            AmbientBackdrop()
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            dock
        }
        .sheet(isPresented: $router.isSearchPresented) {
            SearchView()
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationBackground(Theme.Palette.backgroundElevated)
        }
        .fullScreenCover(item: $friends.activeJam) { jam in
            JamRoomView(initialState: jam)
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch router.selectedTab {
        case .home:
            HomeView()
        case .explore:
            ExploreView()
        case .friends:
            FriendsView()
        case .library:
            LibraryView()
        }
    }

    private var dock: some View {
        VStack(spacing: 10) {
            if let current = playback.current {
                MiniPlayerView(
                    track: current.track,
                    isPlaying: current.isPlaying,
                    isLoading: current.status == .loading,
                    progress: current.progress,
                    elapsedText: elapsedText(for: current),
                    canSkipNext: playback.canSkipNext,
                    onTap: { router.selectedTab = .home },
                    onTogglePlay: { Task { await playback.togglePlayPause() } },
                    onNext: { Task { await playback.skipNext() } }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            FloatingTabBar(
                selection: Binding(
                    get: { router.selectedTab },
                    set: { router.selectedTab = $0 }
                ),
                friendsBadgeCount: friends.badgeCount,
                onSearch: { router.presentSearch() }
            )
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .animation(.snappy(duration: 0.3), value: playback.current?.track.id)
        .background(alignment: .bottom) {
            // Soft scrim so the dock stays legible over artwork scrolling beneath it.
            LinearGradient(
                colors: [Color.clear, Theme.Palette.background.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private func elapsedText(for state: PlaybackCoordinator.State) -> String? {
        guard let duration = state.durationSeconds, duration > 0 else {
            return nil
        }
        return "\(state.positionSeconds.playbackClockText) / \(duration.playbackClockText)"
    }
}

/// Ambient background for every screen: a dark 3x3 mesh gradient with two soft
/// colour glows. The glass surfaces blur it; it never intercepts touches.
struct AmbientBackdrop: View {
    var body: some View {
        ZStack {
            Theme.Palette.background
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.5, 0.0), SIMD2<Float>(1.0, 0.0),
                    SIMD2<Float>(0.0, 0.5), SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1.0, 0.5),
                    SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5, 1.0), SIMD2<Float>(1.0, 1.0),
                ],
                colors: [
                    Color(hex: 0x1D1128), Color(hex: 0x0C0E16), Color(hex: 0x151019),
                    Color(hex: 0x120E1B), Color(hex: 0x23131A), Color(hex: 0x0B1322),
                    Color(hex: 0x08090D), Color(hex: 0x0F0A13), Color(hex: 0x06070A),
                ]
            )
            RadialGradient(
                colors: [Theme.Palette.accent.opacity(0.18), Color.clear],
                center: .topTrailing,
                startRadius: 10,
                endRadius: 380
            )
            RadialGradient(
                colors: [Theme.Palette.sky.opacity(0.12), Color.clear],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 420
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
