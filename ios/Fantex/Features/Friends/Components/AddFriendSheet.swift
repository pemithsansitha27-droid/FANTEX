import SwiftUI
import UIKit

/// Sheet for sending a friend request by username. `onSubmit` returns nil on
/// success (the sheet dismisses) or a message that is shown inline.
struct AddFriendSheet: View {
    let onSubmit: @MainActor (String) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Find your people")
                        .font(Theme.Fonts.title(26))
                        .foregroundStyle(Theme.Palette.textPrimary)
                    Text("Enter a Fantex username. If they've already added you, you become friends instantly.")
                        .font(Theme.Fonts.body(14.5))
                        .foregroundStyle(Theme.Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                usernameField

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(Theme.Fonts.caption(13))
                        .foregroundStyle(Theme.Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Error: \(errorMessage)")
                }

                sendButton

                Spacer(minLength: 0)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.Palette.backgroundElevated.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .toolbarBackground(Theme.Palette.backgroundElevated, for: .navigationBar)
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.Palette.backgroundElevated)
        .onAppear { fieldFocused = true }
    }

    private var usernameField: some View {
        HStack(spacing: 6) {
            Text("@")
                .font(Theme.Fonts.headline(18))
                .foregroundStyle(Theme.Palette.textTertiary)
            TextField("username", text: $username)
                .font(Theme.Fonts.headline(18))
                .foregroundStyle(Theme.Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .submitLabel(.send)
                .focused($fieldFocused)
                .onSubmit { submit() }
                .onChange(of: username) { _, newValue in
                    let cleaned = String(
                        newValue.lowercased()
                            .filter { $0.isLetter || $0.isNumber || $0 == "_" }
                            .prefix(24)
                    )
                    if cleaned != newValue {
                        username = cleaned
                    }
                    errorMessage = nil
                }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.06)))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    fieldFocused ? Theme.Palette.accent.opacity(0.75) : Color.white.opacity(0.12),
                    lineWidth: 1
                )
        )
        .accessibilityLabel("Username")
    }

    private var sendButton: some View {
        Button(action: submit) {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .bold))
                }
                Text(isSubmitting ? "Sending…" : "Send request")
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
        .accessibilityLabel("Send friend request")
    }

    private var canSubmit: Bool {
        username.count >= 3 && !isSubmitting
    }

    private func submit() {
        guard canSubmit else { return }
        isSubmitting = true
        errorMessage = nil
        let candidate = username
        Task {
            let failure = await onSubmit(candidate)
            isSubmitting = false
            if let failure {
                errorMessage = failure
            } else {
                dismiss()
            }
        }
    }
}
