import AuthenticationServices
import SwiftUI
import UIKit

/// Signed-out entry screen: Sign in with Apple (identity token verified by the
/// backend), plus email/password sign-in and account creation. `SessionStore`
/// owns all networking; this view only collects input and renders `authError`.
struct SignInView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case signIn = "Sign in"
        case createAccount = "Create account"

        var id: String { rawValue }
    }

    private enum Field: Hashable {
        case email
        case password
        case username
    }

    @Environment(SessionStore.self) private var session

    @State private var mode: Mode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var username = ""
    @State private var showPassword = false
    @FocusState private var focusedField: Field?

    var body: some View {
        ZStack {
            AmbientBackdrop()

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    appleButton
                    orDivider
                    modePicker
                    fields
                    submitButton
                    feedback
                }
                .padding(24)
                .padding(.top, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            BrandMark(size: 56)
            Text("Your friends are listening.")
                .font(Theme.Fonts.display(32))
                .foregroundStyle(Theme.Palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Fantex is ad-free social listening. See what your people play, talk about it in communities, and sync up in Jams.")
                .font(Theme.Fonts.body(15))
                .foregroundStyle(Theme.Palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Apple

    private var appleButton: some View {
        SignInWithAppleButton(.signIn) { request in
            request.requestedScopes = [.fullName, .email]
        } onCompletion: { result in
            handleAppleCompletion(result)
        }
        .signInWithAppleButtonStyle(.white)
        .frame(height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityLabel("Sign in with Apple")
    }

    private func handleAppleCompletion(_ result: Result<ASAuthorization, Error>) {
        guard case .success(let authorization) = result else {
            return // cancelled or Apple could not complete the request
        }
        guard
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
            let tokenData = credential.identityToken,
            let identityToken = String(data: tokenData, encoding: .utf8)
        else {
            return
        }
        Task {
            _ = await session.signInWithApple(identityToken: identityToken, username: nil)
        }
    }

    private var orDivider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            Text("or use email")
                .font(Theme.Fonts.caption(12))
                .foregroundStyle(Theme.Palette.textTertiary)
                .fixedSize()
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
        }
    }

    // MARK: - Email form

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases) { option in
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        mode = option
                        session.clearAuthError()
                    }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(mode == option ? Color.white : Theme.Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if mode == option {
                                Capsule(style: .continuous).fill(Color.white.opacity(0.14))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(mode == option ? [.isSelected, .isButton] : [.isButton])
            }
        }
        .padding(4)
        .glassPill()
    }

    private var fields: some View {
        VStack(spacing: 12) {
            emailField
            passwordField
            if mode == .createAccount {
                usernameField
            }
        }
    }

    private var emailField: some View {
        HStack(spacing: 10) {
            Image(systemName: "envelope.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
                .frame(width: 20)
            TextField("Email", text: $email)
                .font(Theme.Fonts.body(16))
                .foregroundStyle(Theme.Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .submitLabel(.next)
                .focused($focusedField, equals: .email)
                .onSubmit { focusedField = .password }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(fieldChrome(focused: focusedField == .email))
        .accessibilityLabel("Email")
    }

    private var passwordField: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
                .frame(width: 20)

            Group {
                if showPassword {
                    TextField("Password", text: $password)
                } else {
                    SecureField("Password", text: $password)
                }
            }
            .font(Theme.Fonts.body(16))
            .foregroundStyle(Theme.Palette.textPrimary)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textContentType(mode == .createAccount ? .newPassword : .password)
            .submitLabel(mode == .createAccount ? .next : .go)
            .focused($focusedField, equals: .password)
            .onSubmit {
                if mode == .createAccount {
                    focusedField = .username
                } else {
                    submit()
                }
            }

            Button {
                showPassword.toggle()
            } label: {
                Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.Palette.textTertiary)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showPassword ? "Hide password" : "Show password")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(fieldChrome(focused: focusedField == .password))
        .accessibilityLabel("Password")
    }

    private var usernameField: some View {
        HStack(spacing: 10) {
            Image(systemName: "at")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.Palette.textTertiary)
                .frame(width: 20)
            TextField("Username", text: $username)
                .font(Theme.Fonts.body(16))
                .foregroundStyle(Theme.Palette.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.asciiCapable)
                .textContentType(.username)
                .submitLabel(.go)
                .focused($focusedField, equals: .username)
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
                }
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
        .background(fieldChrome(focused: focusedField == .username))
        .accessibilityLabel("Username")
    }

    private func fieldChrome(focused: Bool) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(Color.white.opacity(0.06))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        focused ? Theme.Palette.accent.opacity(0.75) : Color.white.opacity(0.12),
                        lineWidth: 1
                    )
            )
    }

    private var submitButton: some View {
        Button(action: submit) {
            HStack(spacing: 8) {
                if session.isAuthenticating {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                }
                Text(session.isAuthenticating ? "One moment…" : mode.rawValue)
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
            .shadow(color: Theme.Palette.accent.opacity(0.35), radius: 14, x: 0, y: 8)
            .opacity(canSubmit ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!canSubmit || session.isAuthenticating)
    }

    @ViewBuilder
    private var feedback: some View {
        if let authError = session.authError {
            Label(authError, systemImage: "exclamationmark.circle.fill")
                .font(Theme.Fonts.caption(13))
                .foregroundStyle(Theme.Palette.danger)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Error: \(authError)")
        }
        if let realtimeError = session.realtimeError {
            Label(realtimeError, systemImage: "bolt.horizontal.circle")
                .font(Theme.Fonts.caption(12.5))
                .foregroundStyle(Theme.Palette.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var canSubmit: Bool {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .signIn:
            return trimmedEmail.contains("@") && !password.isEmpty
        case .createAccount:
            return trimmedEmail.contains("@") && password.count >= 8 && username.count >= 3
        }
    }

    private func submit() {
        guard canSubmit, !session.isAuthenticating else { return }
        focusedField = nil
        session.clearAuthError()
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let passwordValue = password
        let usernameValue = username

        Task {
            switch mode {
            case .signIn:
                _ = await session.signIn(email: trimmedEmail, password: passwordValue)
            case .createAccount:
                _ = await session.register(email: trimmedEmail, password: passwordValue, username: usernameValue)
            }
        }
    }
}
