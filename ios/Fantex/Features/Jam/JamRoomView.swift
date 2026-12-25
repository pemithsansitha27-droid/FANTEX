import SwiftUI
import UIKit

/// Full-screen jam room. Shows the 6-character code (tap to copy), the synced
/// now-playing surface, everyone in the room, the queue, and the playback /
/// host controls allowed by the room's control mode. `JamRoomViewModel` keeps
/// local audio locked to the room's anchor through `JamSyncEngine`.
struct JamRoomView: View {
    @Environment(RealtimeClient.self) private var realtime
    @Environment(SessionStore.self) private var session
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.dismiss) private var dismiss

    @State private var model: JamRoomViewModel
    @State private var copied = false
    @State private var scrubMs: Double?

    init(initialState: JamState) {
        _model = State(initialValue: JamRoomViewModel(initialState: initialState))
    }

    private var userId: UUID? { session.session?.user.id }

    var body: some View {
        ZStack {
            AmbientBackdrop()

            ScrollView {
                VStack(spacing: 22) {
                    topBar

                    if let state = model.state, let track = state.currentTrack {
                        nowPlaying(track)
                    } else {
                        waitingCard
                    }

                    participantsSection
                    controlsSection

                    if model.isHost && !model.isClosed {
                        hostSection
                    }

                    if !model.queue.isEmpty {
                        queueSection
                    }

                    if let error = model.errorMessage {
                        errorBanner(error)
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 28)
                .screenPadding()
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .task {
            guard let userId else { return }
            model.start(localUserId: userId, realtime: realtime, playback: playback)
        }
        .onDisappear {
            Task { await model.leave() }
        }
        .overlay {
            if model.isClosed {
                endedOverlay
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.isClosed)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    await model.leave()
                    dismiss()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .frame(width: 42, height: 42)
                    .background(GlassBackground(cornerRadius: 21, strokeOpacity: 0.24))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave jam")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    if !model.isClosed {
                        LiveDot()
                    }
                    Text(model.isClosed ? "Jam ended" : "Live jam")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                Text("\(model.participants.count) \(model.participants.count == 1 ? "listener" : "listeners")")
                    .font(Theme.Fonts.caption(12))
                    .foregroundStyle(Theme.Palette.textTertiary)
            }

            Spacer(minLength: 0)

            Button(action: copyCode) {
                HStack(spacing: 7) {
                    Text(model.code)
                        .font(Theme.Fonts.mono(19))
                        .contentTransition(.numericText())
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(copied ? Theme.Palette.mint : Theme.Palette.textSecondary)
                }
                .foregroundStyle(Theme.Palette.textPrimary)
                .padding(.horizontal, 16)
                .frame(height: 42)
                .background(GlassBackground(cornerRadius: 21, strokeOpacity: 0.26))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Jam code \(model.code.map { String($0) }.joined(separator: " "))")
            .accessibilityHint(copied ? "Copied to the clipboard" : "Copies the code to the clipboard")
        }
    }

    private func copyCode() {
        UIPasteboard.general.string = model.code
        withAnimation(.snappy(duration: 0.25)) {
            copied = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeOut(duration: 0.2)) {
                copied = false
            }
        }
    }

    // MARK: - Now playing

    private func nowPlaying(_ track: Track) -> some View {
        VStack(spacing: 16) {
            ArtworkView(url: track.artworkUrl, seed: track.id, cornerRadius: 28)
                .frame(maxWidth: 260)
                .shadow(color: .black.opacity(0.55), radius: 26, x: 0, y: 16)
                .overlay(alignment: .bottomTrailing) {
                    if model.state?.isPlaying == true {
                        EqualizerGlyph(isAnimating: true, tint: Theme.Palette.mint)
                            .padding(10)
                            .background(Circle().fill(.black.opacity(0.6)))
                            .padding(10)
                    }
                }

            VStack(spacing: 5) {
                Text(track.title)
                    .font(Theme.Fonts.title(23))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                Text(track.artist)
                    .font(Theme.Fonts.body(15.5))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .lineLimit(1)
            }

            syncedScrubber(track)
        }
        .frame(maxWidth: .infinity)
    }

    private func syncedScrubber(_ track: Track) -> some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let durationMs = max(track.durationMs ?? 0, 1)
            let liveMs = min(max(scrubMs ?? Double(model.livePositionMs(at: context.date)), 0), Double(durationMs))

            VStack(spacing: 8) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.10))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [Theme.Palette.accent, Theme.Palette.accentSoft],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(width: max(6, liveMs / Double(durationMs) * proxy.size.width))
                    }
                }
                .frame(height: 5)
                .animation(.linear(duration: 0.5), value: liveMs)

                HStack {
                    Text((liveMs / 1000).playbackClockText)
                    Spacer()
                    Text((Double(durationMs) / 1000).playbackClockText)
                }
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Theme.Palette.textTertiary)

                if model.canControlPlayback {
                    Slider(
                        value: Binding(
                            get: { liveMs },
                            set: { scrubMs = $0 }
                        ),
                        in: 0...Double(durationMs),
                        onEditingChanged: { editing in
                            guard !editing, let target = scrubMs else { return }
                            scrubMs = nil
                            Task { await model.seek(toSeconds: target / 1000) }
                        }
                    )
                    .tint(Theme.Palette.accent)
                    .accessibilityLabel("Seek in jam")
                }
            }
        }
    }

    private var waitingCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "waveform.badge.plus")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(Theme.Palette.accent)
            Text("Waiting for a track")
                .font(Theme.Fonts.title(20))
                .foregroundStyle(Theme.Palette.textPrimary)

            if model.isHost {
                if let current = playback.currentTrack {
                    Text("Start “\(current.title)” from the top for everyone in the room.")
                        .font(Theme.Fonts.body(14))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        Task { await model.load(current) }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                            Text("Play for everyone")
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
                } else {
                    Text("Start something from Home or Search first, then come back and play it for everyone.")
                        .font(Theme.Fonts.body(14))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("The host hasn't started a track yet. You'll hear it here the moment they do.")
                    .font(Theme.Fonts.body(14))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .glassCard(cornerRadius: Theme.Radius.hero)
    }

    // MARK: - Participants

    private var participantsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("In the room")
                .font(Theme.Fonts.headline(15))
                .foregroundStyle(Theme.Palette.textSecondary)

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(model.participants) { participant in
                        VStack(spacing: 6) {
                            ZStack {
                                ParticipantAvatar(
                                    name: participant.username,
                                    avatarUrl: participant.avatarUrl,
                                    size: 44
                                )
                                if participant.userId == model.state?.hostId {
                                    Image(systemName: "crown.fill")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Theme.Palette.amber)
                                        .padding(5)
                                        .background(Circle().fill(Theme.Palette.background))
                                        .offset(x: 16, y: -16)
                                }
                            }
                            Text(participant.userId == userId ? "You" : participant.username)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(participant.userId == userId ? Theme.Palette.accentSoft : Theme.Palette.textSecondary)
                                .lineLimit(1)
                                .frame(maxWidth: 64)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(
                            "\(participant.userId == userId ? "You" : participant.username)\(participant.userId == model.state?.hostId ? ", host" : "")"
                        )
                    }
                }
                .padding(.horizontal, 2)
                .padding(.top, 4)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    // MARK: - Transport

    @ViewBuilder
    private var controlsSection: some View {
        if let state = model.state, !state.isClosed {
            if model.canControlPlayback {
                HStack(spacing: 28) {
                    Button {
                        Task { await model.skip() }
                    } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(state.queue.isEmpty ? Theme.Palette.textTertiary.opacity(0.5) : Theme.Palette.textPrimary)
                            .frame(width: 52, height: 52)
                    }
                    .buttonStyle(.plain)
                    .disabled(state.queue.isEmpty)
                    .accessibilityLabel("Skip to next queued track")

                    Button {
                        Task { await model.togglePlayPause() }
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
                                .frame(width: 68, height: 68)
                                .shadow(color: Theme.Palette.accent.opacity(0.45), radius: 14, x: 0, y: 8)
                            Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 25, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: state.isPlaying ? 0 : 2)
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .frame(width: 70, height: 70)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(state.currentTrack == nil)
                    .accessibilityLabel(state.isPlaying ? "Pause for everyone" : "Play for everyone")

                    // Balances the skip button so the play button stays centred.
                    Color.clear.frame(width: 52, height: 52)
                }
                .frame(maxWidth: .infinity)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Only the host controls playback in this jam")
                        .font(Theme.Fonts.caption(13))
                }
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, 16)
                .frame(height: 42)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Host controls

    private var hostSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Host controls")
                .font(Theme.Fonts.headline(15))
                .foregroundStyle(Theme.Palette.textSecondary)

            Toggle(
                isOn: Binding(
                    get: { model.state?.controlMode == .collaborative },
                    set: { isOn in
                        Task { await model.setControlMode(isOn ? .collaborative : .hostOnly) }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let everyone control playback")
                        .font(Theme.Fonts.headline(14.5))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text("Listeners can play, pause, seek and skip for the whole room.")
                        .font(Theme.Fonts.caption(12.5))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(Theme.Palette.accent)

            Button {
                Task { await model.closeRoom() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "stop.circle.fill")
                    Text("End jam for everyone")
                }
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.Palette.danger)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Palette.danger.opacity(0.12)))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Theme.Palette.danger.opacity(0.30), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .glassCard(cornerRadius: 24, tint: Theme.Palette.sky)
    }

    // MARK: - Queue

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Up next")
                .font(Theme.Fonts.headline(15))
                .foregroundStyle(Theme.Palette.textSecondary)
            ForEach(Array(model.queue.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.Palette.textTertiary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.track.title)
                            .font(Theme.Fonts.headline(14))
                            .foregroundStyle(Theme.Palette.textPrimary)
                            .lineLimit(1)
                        Text(item.track.artist)
                            .font(Theme.Fonts.caption(12))
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard(cornerRadius: 24)
    }

    // MARK: - Error + ended overlay

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(Theme.Palette.danger)
            Text(message)
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            Button("Dismiss") {
                model.dismissError()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Theme.Palette.accentSoft)
            .buttonStyle(.plain)
        }
        .padding(14)
        .glassCard(cornerRadius: 20, tint: Theme.Palette.danger)
    }

    private var endedOverlay: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "flag.checkered")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Theme.Palette.accent)
                Text("This jam has ended")
                    .font(Theme.Fonts.title(22))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text("The room is closed. Start a new jam from Friends whenever you like.")
                    .font(Theme.Fonts.body(14))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    Task {
                        await model.leave()
                        dismiss()
                    }
                } label: {
                    Text("Done")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 34)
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
            .padding(26)
            .glassCard(cornerRadius: Theme.Radius.card)
            .padding(28)
        }
        .transition(.opacity)
    }
}

/// Compact avatar for jam participants (who arrive as id + username + avatarUrl,
/// not as full `User` values).
private struct ParticipantAvatar: View {
    let name: String
    let avatarUrl: URL?
    let size: CGFloat

    private static let pairs: [(UInt32, UInt32)] = [
        (0xFF6B4A, 0xB23A5E),
        (0x6FA8FF, 0x3D4FC4),
        (0x55E0B8, 0x1B7F7A),
        (0xFFC65C, 0xC2572E),
        (0xB38CFF, 0x5B3AB8),
    ]

    var body: some View {
        let pair = Self.pairs[Int(StableHash.value(name) % UInt64(Self.pairs.count))]
        let initial = name.first.map { String($0).uppercased() } ?? "?"

        ZStack {
            Circle().fill(
                LinearGradient(
                    colors: [Color(hex: pair.0), Color(hex: pair.1)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            Text(initial)
                .font(.system(size: size * 0.4, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
            if let avatarUrl {
                AsyncImage(url: avatarUrl) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
        .accessibilityHidden(true)
    }
}
