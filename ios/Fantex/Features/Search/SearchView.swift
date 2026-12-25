import MusicKit
import SwiftUI

/// Search sheet opened from the circular search button: debounced Apple Music
/// catalog search. Picking a result plays it through `PlaybackCoordinator`,
/// which routes it to `AppleMusicSource` without the caller knowing.
struct SearchView: View {
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.dismiss) private var dismiss

    @State private var model = SearchViewModel()
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 12)

                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.Palette.backgroundElevated.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.Palette.accent)
                }
            }
            .toolbarBackground(Theme.Palette.backgroundElevated, for: .navigationBar)
        }
        .onAppear {
            model.refreshAuthorization()
            searchFocused = true
        }
        .onChange(of: model.query) { _, _ in
            model.scheduleSearch()
        }
    }

    // MARK: - Search field

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
            TextField("Songs, artists…", text: $model.query)
                .font(Theme.Fonts.body(16.5))
                .foregroundStyle(Theme.Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($searchFocused)
            if !model.query.isEmpty {
                Button {
                    model.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.Palette.textTertiary)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    searchFocused ? Theme.Palette.accent.opacity(0.7) : Color.white.opacity(0.12),
                    lineWidth: 1
                )
        )
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch model.authorization {
        case .authorized:
            authorizedContent
        case .notDetermined:
            permissionPrompt
        default:
            unavailableState
        }
    }

    private var permissionPrompt: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Theme.Palette.accent.opacity(0.14))
                    .frame(width: 80, height: 80)
                Image(systemName: "apple.logo")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
            }
            Text("Play from Apple Music")
                .font(Theme.Fonts.title(22))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Fantex plays full songs through your Apple Music subscription. Allow access to search the catalog.")
                .font(Theme.Fonts.body(14.5))
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await model.requestAccess() }
            } label: {
                Text("Allow Apple Music")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .frame(height: 48)
                    .background(Capsule().fill(Theme.Palette.accent))
            }
            .buttonStyle(.plain)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var unavailableState: some View {
        ContentUnavailableView(
            "Apple Music unavailable",
            systemImage: "music.note.slash",
            description: Text("Apple Music access is off or restricted on this device. You can still play local files from the Library tab.")
        )
        .padding(24)
    }

    @ViewBuilder
    private var authorizedContent: some View {
        if model.trimmedQuery.count < 2 {
            ContentUnavailableView(
                "Search Apple Music",
                systemImage: "magnifyingglass",
                description: Text("Type at least two characters to find songs.")
            )
            .padding(24)
        } else if let error = model.errorMessage {
            ContentUnavailableView {
                Label("Search failed", systemImage: "wifi.exclamationmark")
            } description: {
                Text(error)
            } actions: {
                Button("Try again") { model.scheduleSearch() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.Palette.accent)
            }
            .padding(24)
        } else if model.results.isEmpty && !model.isSearching {
            ContentUnavailableView.search(text: model.trimmedQuery)
                .padding(24)
        } else {
            resultsList
        }
    }

    private var resultsList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if model.isSearching && model.results.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().progressViewStyle(.circular).tint(Theme.Palette.accentSoft)
                        Text("Searching Apple Music…")
                            .font(Theme.Fonts.caption(13))
                            .foregroundStyle(Theme.Palette.textSecondary)
                        Spacer(minLength: 0)
                    }
                    .padding(20)
                }

                ForEach(model.results) { track in
                    resultRow(track)
                    if track.id != model.results.last?.id {
                        Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 76)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
    }

    private func resultRow(_ track: Track) -> some View {
        let isCurrent = playback.currentTrack?.id == track.id

        return Button {
            Task {
                await playback.play(track)
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: track.artworkUrl, seed: track.id, cornerRadius: 12)
                    .frame(width: 50, height: 50)

                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title)
                        .font(Theme.Fonts.headline(15.5))
                        .foregroundStyle(isCurrent ? Theme.Palette.accentSoft : Theme.Palette.textPrimary)
                        .lineLimit(1)
                    Text(track.artist)
                        .font(Theme.Fonts.caption(12.5))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let duration = track.duration {
                    Text(duration.playbackClockText)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.Palette.textTertiary)
                }

                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Theme.Palette.accent))
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Play \(track.title) by \(track.artist)")
    }
}
