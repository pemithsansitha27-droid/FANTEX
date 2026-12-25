import SwiftUI

/// Home tab: the full Now Playing surface (artwork, scrubber, transport) for
/// whatever `PlaybackCoordinator` is driving, plus the live availability of the
/// three audio sources. Tapping the mini player brings the user here.
struct HomeView: View {
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(SessionStore.self) private var session
    @Environment(AppRouter.self) private var router

    @State private var sources: [SourceStatus] = []
    @State private var scrubPosition: Double?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                if let state = playback.current {
                    nowPlayingCard(state)
                } else {
                    idleCard
                }

                if let error = playback.lastError {
                    errorBanner(error)
                }

                sourcesSection
            }
            .padding(.top, 10)
            .padding(.bottom, Theme.Layout.dockClearance)
            .screenPadding()
        }
        .scrollIndicators(.hidden)
        .task { sources = await playback.availabilityReport() }
        .onChange(of: playback.current?.track.id) { _, _ in
            scrubPosition = nil
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Home")
                .font(Theme.Fonts.display(34))
                .foregroundStyle(Theme.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(greeting)
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textSecondary)
        }
    }

    private var greeting: String {
        if let username = session.session?.user.username {
            return "Signed in as @\(username) · ad-free listening"
        }
        return "Ad-free listening"
    }

    // MARK: - Now playing

    private func nowPlayingCard(_ state: PlaybackCoordinator.State) -> some View {
        VStack(spacing: 20) {
            ArtworkView(url: state.track.artworkUrl, seed: state.track.id, cornerRadius: 28)
                .frame(maxWidth: 300)
                .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 18)
                .overlay(alignment: .bottomTrailing) {
                    if state.isPlaying {
                        EqualizerGlyph(isAnimating: true, tint: Theme.Palette.mint)
                            .padding(10)
                            .background(Circle().fill(.black.opacity(0.6)))
                            .padding(12)
                    }
                }

            VStack(spacing: 6) {
                Text(state.track.title)
                    .font(Theme.Fonts.title(24))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(state.track.artist)
                    .font(Theme.Fonts.body(16))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
                sourceChip(state.track.sourceType, name: state.sourceName)
                    .padding(.top, 2)
            }

            scrubber(state)
            transport(state)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .glassCard(cornerRadius: Theme.Radius.hero, tint: Theme.Palette.accent)
    }

    private func sourceChip(_ type: SourceType, name: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: type.symbolName)
                .font(.system(size: 10, weight: .bold))
            Text(name)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(Theme.Palette.textSecondary)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
    }

    @ViewBuilder
    private func scrubber(_ state: PlaybackCoordinator.State) -> some View {
        let duration = max(state.durationSeconds ?? 0, 0.1)
        let displayed = scrubPosition ?? state.positionSeconds

        VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { min(max(displayed, 0), duration) },
                    set: { scrubPosition = $0 }
                ),
                in: 0...duration,
                onEditingChanged: { editing in
                    guard !editing, let target = scrubPosition else { return }
                    scrubPosition = nil
                    Task { await playback.seek(toSeconds: target) }
                }
            )
            .tint(Theme.Palette.accent)
            .disabled(!playback.isEngineAttached)
            .accessibilityLabel("Playback position")

            HStack {
                Text(displayed.playbackClockText)
                Spacer()
                Text(state.durationSeconds.map { $0.playbackClockText } ?? "–:––")
            }
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(Theme.Palette.textTertiary)
        }
    }

    private func transport(_ state: PlaybackCoordinator.State) -> some View {
        HStack(spacing: 28) {
            Button {
                Task { await playback.seek(toSeconds: max(0, state.positionSeconds - 15)) }
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back 15 seconds")

            Button {
                Task { await playback.togglePlayPause() }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 74, height: 74)
                        .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 16, x: 0, y: 8)
                    if state.status == .loading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                    } else {
                        Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 27, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(x: state.isPlaying ? 0 : 2)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: 76, height: 76)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isPlaying ? "Pause" : "Play")

            Button {
                Task { await playback.skipNext() }
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(playback.canSkipNext ? Theme.Palette.textPrimary : Theme.Palette.textTertiary.opacity(0.5))
                    .frame(width: 52, height: 52)
            }
            .buttonStyle(.plain)
            .disabled(!playback.canSkipNext)
            .accessibilityLabel("Next track")
        }
    }

    private var idleCard: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Theme.Palette.accent.opacity(0.14))
                    .frame(width: 84, height: 84)
                Image(systemName: "waveform")
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }
            Text("Nothing playing yet")
                .font(Theme.Fonts.title(22))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Search Apple Music, or add your own files to the Library tab. Whatever you play here becomes your Listening now presence for friends.")
                .font(Theme.Fonts.body(14.5))
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                router.presentSearch()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                    Text("Find something to play")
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
        .glassCard(cornerRadius: Theme.Radius.hero)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.Palette.amber)
            VStack(alignment: .leading, spacing: 3) {
                Text("Playback problem")
                    .font(Theme.Fonts.headline(14.5))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(message)
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button("Dismiss") {
                playback.dismissError()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.Palette.accentSoft)
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 20, tint: Theme.Palette.amber)
    }

    // MARK: - Sources

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Audio sources")
                .font(Theme.Fonts.title(20))
                .foregroundStyle(Theme.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                ForEach(sources) { status in
                    HStack(spacing: 12) {
                        Image(systemName: status.type.symbolName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(status.availability.isReady ? Theme.Palette.mint : Theme.Palette.textTertiary)
                            .frame(width: 36, height: 36)
                            .background(
                                Circle().fill(
                                    (status.availability.isReady ? Theme.Palette.mint : Theme.Palette.textTertiary).opacity(0.14)
                                )
                            )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(status.type.displayName)
                                .font(Theme.Fonts.headline(15))
                                .foregroundStyle(Theme.Palette.textPrimary)
                            Text(status.availability.summary)
                                .font(Theme.Fonts.caption(12.5))
                                .foregroundStyle(Theme.Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        if case .needsAuthorization = status.availability {
                            Button("Allow") {
                                Task {
                                    _ = await playback.requestAccess(for: status.type)
                                    sources = await playback.availabilityReport()
                                }
                            }
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(height: 34)
                            .background(Capsule().fill(Theme.Palette.accent))
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 10)

                    if status.id != sources.last?.id {
                        Divider().overlay(Color.white.opacity(0.06))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .glassCard(cornerRadius: 22)

            Text("Every source is legal and ad-free. Fantex never injects audio between tracks.")
                .font(Theme.Fonts.caption(12))
                .foregroundStyle(Theme.Palette.textTertiary)
                .padding(.horizontal, 4)
        }
    }
}
