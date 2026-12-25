import SwiftUI

/// Library tab: the user's own audio files from `Documents/Audio` played through
/// `LocalFileSource` (AVFoundation). Populated through the Files app — no ads,
/// no network, and every row still routes through `PlaybackCoordinator`.
struct LibraryView: View {
    @Environment(PlaybackCoordinator.self) private var playback

    @State private var tracks: [Track] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if tracks.isEmpty {
                    emptyState
                } else {
                    trackList
                    Text("Add or remove files in the Files app under On My iPhone › Fantex › Audio.")
                        .font(Theme.Fonts.caption(12))
                        .foregroundStyle(Theme.Palette.textTertiary)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.top, 10)
            .padding(.bottom, Theme.Layout.dockClearance)
            .screenPadding()
        }
        .scrollIndicators(.hidden)
        .task { tracks = playback.localLibraryTracks() }
        .refreshable { tracks = playback.localLibraryTracks() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Library")
                .font(Theme.Fonts.display(34))
                .foregroundStyle(Theme.Palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(tracks.isEmpty ? "Your files, on this iPhone" : "\(tracks.count) local \(tracks.count == 1 ? "track" : "tracks") · no account, no ads")
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textSecondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.Palette.sky.opacity(0.14))
                    .frame(width: 76, height: 76)
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.Palette.sky)
            }
            Text("No local files yet")
                .font(Theme.Fonts.title(21))
                .foregroundStyle(Theme.Palette.textPrimary)
            Text("Open the Files app, go to On My iPhone › Fantex › Audio, and drop in MP3, M4A, AAC, WAV, AIFF or CAF files. They show up here instantly.")
                .font(Theme.Fonts.body(14.5))
                .foregroundStyle(Theme.Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .glassCard(cornerRadius: Theme.Radius.hero, tint: Theme.Palette.sky)
    }

    private var trackList: some View {
        VStack(spacing: 0) {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                trackRow(track, index: index)
                if track.id != tracks.last?.id {
                    Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 66)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .glassCard(cornerRadius: Theme.Radius.card)
    }

    private func trackRow(_ track: Track, index: Int) -> some View {
        let isCurrent = playback.currentTrack?.id == track.id
        let isPlaying = isCurrent && playback.isPlaying

        return Button {
            Task { await playback.play(tracks, startingAt: index) }
        } label: {
            HStack(spacing: 12) {
                ArtworkView(url: nil, seed: track.id, cornerRadius: 12)
                    .frame(width: 44, height: 44)
                    .overlay {
                        if isCurrent {
                            Image(systemName: isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(Circle().fill(.black.opacity(0.55)))
                        }
                    }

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

                Image(systemName: "play.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.Palette.textTertiary)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.white.opacity(0.07)))
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(track.title) by \(track.artist)")
        .accessibilityHint(isCurrent ? "Currently loaded" : "Plays on this device")
    }
}
