import SwiftUI

/// Compact numeric badge used on the Friends tab and community rows. Collapses
/// to `99+` and hides itself at zero.
struct UnreadBadge: View {
    let count: Int
    var tint: Color = Theme.Palette.accent
    var maxDisplayed: Int = 99

    var body: some View {
        if count > 0 {
            Text(count > maxDisplayed ? "\(maxDisplayed)+" : "\(count)")
                .font(.system(size: 11, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, count > 9 ? 5 : 0)
                .frame(minWidth: 18, minHeight: 18)
                .background(Capsule().fill(tint))
                .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.5))
                .contentTransition(.numericText())
                .accessibilityLabel("\(count) unread")
        }
    }
}

/// Small live dot with a soft breathing halo, used for "listening now" states.
struct LiveDot: View {
    var color: Color = Theme.Palette.mint
    var size: CGFloat = 8
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.35))
                .frame(width: size * 2.4, height: size * 2.4)
                .scaleEffect(pulsing ? 1.15 : 0.7)
                .opacity(pulsing ? 0.25 : 0.8)
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 2.4, height: size * 2.4)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// Three-bar equalizer that only moves while audio is playing.
struct EqualizerGlyph: View {
    var isAnimating: Bool
    var tint: Color = Theme.Palette.mint

    @State private var phase = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<3, id: \.self) { index in
                Capsule()
                    .fill(tint)
                    .frame(width: 3, height: phase ? barHeight(index, high: true) : barHeight(index, high: false))
            }
        }
        .frame(width: 16, height: 16, alignment: .bottom)
        .onAppear { updateAnimation() }
        .onChange(of: isAnimating) { _, _ in updateAnimation() }
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int, high: Bool) -> CGFloat {
        let highs: [CGFloat] = [14, 16, 11]
        let lows: [CGFloat] = [6, 7, 5]
        return high ? highs[index] : lows[index]
    }

    private func updateAnimation() {
        if isAnimating {
            withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                phase = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                phase = false
            }
        }
    }
}
