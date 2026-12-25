import SwiftUI
import UIKit

/// Jams card: primary coral "Start a Jam" CTA plus the "Have a code?" join row
/// (6-character, uppercased, alphanumeric code field + Join button).
struct JamsCard: View {
    let isCreating: Bool
    let isJoining: Bool
    let joinError: String?
    let onStartJam: () -> Void
    let onJoinCode: @MainActor (String) async -> Bool
    let onCodeChanged: () -> Void

    @State private var code = ""
    @FocusState private var codeFieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            Button(action: onStartJam) {
                HStack(spacing: 8) {
                    if isCreating {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                    } else {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 15, weight: .bold))
                    }
                    Text(isCreating ? "Starting…" : "Start a Jam")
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
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                )
                .shadow(color: Theme.Palette.accent.opacity(0.40), radius: 14, x: 0, y: 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isCreating)
            .accessibilityLabel("Start a Jam")
            .accessibilityHint("Creates a room and shares a 6-character code with your friends")

            joinRow
        }
        .padding(18)
        .glassCard(cornerRadius: Theme.Radius.card, tint: Theme.Palette.sky)
        .animation(.easeOut(duration: 0.2), value: joinError)
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Jams")
                    .font(Theme.Fonts.title(22))
                    .foregroundStyle(Theme.Palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Listen together in perfect sync — play, pause and skip for everyone at once.")
                    .font(Theme.Fonts.caption(13))
                    .foregroundStyle(Theme.Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.Palette.accent.opacity(0.14)))
                .accessibilityHidden(true)
        }
    }

    // MARK: - Join by code

    private var joinRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("HAVE A CODE?")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.Palette.textTertiary)

            HStack(spacing: 10) {
                codeField
                joinButton
            }

            if let joinError {
                Label(joinError, systemImage: "exclamationmark.circle.fill")
                    .font(Theme.Fonts.caption(12.5))
                    .foregroundStyle(Theme.Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                    .accessibilityLabel("Join error: \(joinError)")
            }
        }
    }

    private var codeField: some View {
        TextField("ABC123", text: $code)
            .font(Theme.Fonts.mono(18))
            .foregroundStyle(Theme.Palette.textPrimary)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .keyboardType(.asciiCapable)
            .submitLabel(.go)
            .focused($codeFieldFocused)
            .onSubmit { submit() }
            .onChange(of: code) { _, newValue in
                let sanitized = String(newValue.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(6))
                if sanitized != newValue {
                    code = sanitized
                }
                onCodeChanged()
            }
            .padding(.horizontal, 16)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(
                        codeFieldFocused ? Theme.Palette.accent.opacity(0.75) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
            .accessibilityLabel("Jam code")
    }

    private var joinButton: some View {
        Button(action: submit) {
            Group {
                if isJoining {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Text("Join")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 78, height: 48)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(canJoin ? Color.white.opacity(0.16) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(canJoin ? Theme.Palette.mint.opacity(0.65) : Color.white.opacity(0.10), lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canJoin || isJoining)
        .accessibilityLabel("Join jam")
    }

    private var canJoin: Bool {
        code.count == 6 && !isJoining
    }

    private func submit() {
        guard canJoin else { return }
        codeFieldFocused = false
        let submitted = code
        Task {
            let joined = await onJoinCode(submitted)
            if joined {
                code = ""
            }
        }
    }
}
