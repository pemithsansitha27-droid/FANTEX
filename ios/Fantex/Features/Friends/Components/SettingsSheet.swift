import SwiftUI

/// Settings sheet opened from the Friends top bar: account, audio source
/// availability (with the Apple Music permission prompt), realtime connection
/// diagnostics with a Reconnect action, and Sign out.
struct SettingsSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(PlaybackCoordinator.self) private var playback
    @Environment(\.dismiss) private var dismiss

    @State private var sources: [SourceStatus] = []
    @State private var isLoadingSources = true
    @State private var isSigningOut = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    accountCard

                    sectionTitle("Audio sources")
                    sourcesCard

                    sectionTitle("Connection")
                    connectionCard

                    signOutButton
                }
                .padding(20)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .background(Theme.Palette.backgroundElevated.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.Palette.accent)
                }
            }
            .toolbarBackground(Theme.Palette.backgroundElevated, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.Palette.backgroundElevated)
        .task { await loadSources() }
    }

    // MARK: - Account

    @ViewBuilder
    private var accountCard: some View {
        if let user = session.session?.user {
            HStack(spacing: 14) {
                AvatarView(user: user, size: 54)
                VStack(alignment: .leading, spacing: 3) {
                    Text(user.username)
                        .font(Theme.Fonts.title(20))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text(user.handle)
                        .font(Theme.Fonts.caption(13))
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Text("Signed in on this device")
                        .font(Theme.Fonts.caption(12))
                        .foregroundStyle(Theme.Palette.textTertiary)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .glassCard(cornerRadius: 24, tint: Theme.Palette.accent)
        }
    }

    // MARK: - Audio sources

    private var sourcesCard: some View {
        VStack(spacing: 0) {
            if isLoadingSources {
                HStack(spacing: 10) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(Theme.Palette.textSecondary)
                    Text("Checking audio sources…")
                        .font(Theme.Fonts.caption(13))
                        .foregroundStyle(Theme.Palette.textSecondary)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 16)
            } else {
                ForEach(sources) { status in
                    sourceRow(status)
                    if status.id != sources.last?.id {
                        Divider().overlay(Color.white.opacity(0.06))
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glassCard(cornerRadius: 22)
    }

    private func sourceRow(_ status: SourceStatus) -> some View {
        HStack(spacing: 12) {
            Image(systemName: status.type.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(iconColor(for: status.availability))
                .frame(width: 36, height: 36)
                .background(Circle().fill(iconColor(for: status.availability).opacity(0.14)))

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
                        await loadSources()
                    }
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Capsule().fill(Theme.Palette.accent))
                .buttonStyle(.plain)
                .accessibilityLabel("Allow \(status.type.displayName) access")
            }
        }
        .padding(.vertical, 10)
    }

    private func iconColor(for availability: SourceAvailability) -> Color {
        switch availability {
        case .ready:
            return Theme.Palette.mint
        case .needsAuthorization:
            return Theme.Palette.accent
        case .notConfigured, .unavailable:
            return Theme.Palette.textTertiary
        }
    }

    // MARK: - Connection

    private var connectionCard: some View {
        HStack(alignment: .center, spacing: 12) {
            Circle()
                .fill(connectionColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 3) {
                Text(connectionTitle)
                    .font(Theme.Fonts.headline(15))
                    .foregroundStyle(Theme.Palette.textPrimary)
                Text(connectionDetail)
                    .font(Theme.Fonts.caption(12.5))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if session.realtimeState == .disconnected {
                Button("Reconnect") {
                    Task { await session.reconnectRealtime() }
                }
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Theme.Palette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(Capsule().fill(Color.white.opacity(0.10)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .glassCard(cornerRadius: 22)
    }

    private var connectionColor: Color {
        switch session.realtimeState {
        case .connected:
            return Theme.Palette.mint
        case .connecting, .reconnecting:
            return Theme.Palette.amber
        case .disconnected:
            return Theme.Palette.danger
        }
    }

    private var connectionTitle: String {
        switch session.realtimeState {
        case .connected:
            return "Realtime connected"
        case .connecting:
            return "Connecting…"
        case .reconnecting(let attempt):
            return "Reconnecting (attempt \(attempt))"
        case .disconnected:
            return "Realtime offline"
        }
    }

    private var connectionDetail: String {
        switch session.realtimeState {
        case .connected:
            return "Presence and Jams update instantly."
        case .connecting:
            return "Opening a secure socket to the Fantex server."
        case .reconnecting:
            return "The connection dropped. Retrying with backoff."
        case .disconnected:
            return session.realtimeError ?? "Tap Reconnect to try again."
        }
    }

    // MARK: - Sign out

    private var signOutButton: some View {
        Button(role: .destructive) {
            guard !isSigningOut else { return }
            isSigningOut = true
            Task {
                await session.signOut()
                dismiss()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 14, weight: .semibold))
                Text("Sign out")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
            }
            .foregroundStyle(Theme.Palette.danger)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.Palette.danger.opacity(0.12)))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.Palette.danger.opacity(0.35), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isSigningOut)
        .padding(.top, 4)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(Theme.Palette.textTertiary)
            .padding(.horizontal, 4)
    }

    private func loadSources() async {
        sources = await playback.availabilityReport()
        isLoadingSources = false
    }
}
