import SwiftUI

/// Switches between restoring a stored session, the sign-in screen, and the
/// signed-in main shell.
struct RootView: View {
    @Environment(SessionStore.self) private var session
    @Environment(FriendsViewModel.self) private var friends

    var body: some View {
        Group {
            if session.isRestoring {
                LaunchView()
            } else if session.isSignedIn {
                MainTabView()
                    .transition(.opacity)
            } else {
                SignInView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: session.isSignedIn)
        .animation(.easeInOut(duration: 0.25), value: session.isRestoring)
        .task {
            await session.bootstrap()
        }
        .onChange(of: session.isSignedIn) { _, isSignedIn in
            if !isSignedIn {
                friends.reset()
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct LaunchView: View {
    var body: some View {
        ZStack {
            AmbientBackdrop()
            VStack(spacing: 14) {
                BrandMark(size: 64)
                Text("Fantex")
                    .font(Theme.Fonts.display(30))
                    .foregroundStyle(Theme.Palette.textPrimary)
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Theme.Palette.accentSoft)
            }
        }
    }
}

/// Fantex brand mark: coral rounded tile with a white waveform glyph.
struct BrandMark: View {
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Theme.Palette.accent, Theme.Palette.accentDeep],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)
                .shadow(color: Theme.Palette.accent.opacity(0.45), radius: size * 0.22, x: 0, y: size * 0.1)
            Image(systemName: "waveform")
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
        }
        .accessibilityHidden(true)
    }
}
