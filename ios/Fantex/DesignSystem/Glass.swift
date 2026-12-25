import SwiftUI

/// Glassmorphic surface tuned for the dark Fantex canvas:
///  1. `.ultraThinMaterial` blurs whatever lies underneath (the ambient mesh
///     gradient, scrolling artwork, rows sliding under the tab bar),
///  2. an optional translucent tint layer,
///  3. a top-left light sheen and a hairline gradient stroke for the glass edge.
struct GlassBackground: View {
    var cornerRadius: CGFloat = Theme.Radius.card
    var tint: Color = .clear
    var strokeOpacity: Double = 0.22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(.ultraThinMaterial)
            if tint != Color.clear {
                shape.fill(tint.opacity(0.20))
            }
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.10), Color.white.opacity(0.015)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(strokeOpacity), Color.white.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
        }
    }
}

extension View {
    /// Glass card background with a soft drop shadow.
    func glassCard(
        cornerRadius: CGFloat = Theme.Radius.card,
        tint: Color = .clear,
        shadow: Bool = true
    ) -> some View {
        self
            .background(GlassBackground(cornerRadius: cornerRadius, tint: tint))
            .shadow(color: .black.opacity(shadow ? 0.35 : 0), radius: 18, x: 0, y: 10)
    }

    /// Glass capsule for the tab bar and floating pill controls.
    func glassPill(tint: Color = .clear) -> some View {
        self.background(GlassBackground(cornerRadius: Theme.Radius.pill, tint: tint, strokeOpacity: 0.26))
    }

    /// Standard horizontal screen padding.
    func screenPadding() -> some View {
        self.padding(.horizontal, Theme.Spacing.screen)
    }
}

/// Circular glass icon button used in top bars and transport controls.
struct GlassIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    var size: CGFloat = 44
    var tint: Color = Theme.Palette.textPrimary
    var badgeCount: Int = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(GlassBackground(cornerRadius: size / 2, strokeOpacity: 0.24))
                .overlay(alignment: .topTrailing) {
                    if badgeCount > 0 {
                        UnreadBadge(count: badgeCount)
                            .offset(x: 4, y: -4)
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }
}
