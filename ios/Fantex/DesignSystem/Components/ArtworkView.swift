import SwiftUI

/// Square artwork with a deterministic gradient fallback when there is no
/// remote image (or it is still loading). The fallback colours are derived from
/// a stable hash of `seed`, so the same track or user always gets the same tile.
struct ArtworkView: View {
    let url: URL?
    let seed: String
    var cornerRadius: CGFloat = Theme.Radius.tile

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ArtworkPlaceholder(seed: seed)
                if let url {
                    AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                        if case .success(let image) = phase {
                            image
                                .resizable()
                                .scaledToFill()
                        }
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

struct ArtworkPlaceholder: View {
    let seed: String

    private static let pairs: [(UInt32, UInt32)] = [
        (0x2A1E5C, 0x0F4C5C),
        (0x5C1E2F, 0x2A1240),
        (0x1E3A5C, 0x0F2A2E),
        (0x5C3A1E, 0x2E1A14),
        (0x1E5C46, 0x12303A),
        (0x3F1E5C, 0x5C2440),
        (0x263238, 0x0F1720),
    ]

    var body: some View {
        let pair = Self.pairs[Int(StableHash.value(seed) % UInt64(Self.pairs.count))]
        ZStack {
            LinearGradient(
                colors: [Color(hex: pair.0), Color(hex: pair.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(.white.opacity(0.10))
                .frame(width: 96, height: 96)
                .blur(radius: 10)
                .offset(x: 44, y: -44)
            Circle()
                .fill(.black.opacity(0.25))
                .frame(width: 110, height: 110)
                .blur(radius: 18)
                .offset(x: -40, y: 52)
            Image(systemName: "music.note")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}

/// Circular avatar with remote image support and a monogram fallback.
struct AvatarView: View {
    let user: User
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            Circle()
                .fill(avatarGradient)
            Text(user.monogram)
                .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
            if let url = user.avatarUrl {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image
                            .resizable()
                            .scaledToFill()
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.75))
        .accessibilityHidden(true)
    }

    private var avatarGradient: LinearGradient {
        let pairs: [(UInt32, UInt32)] = [
            (0xFF6B4A, 0xB23A5E),
            (0x6FA8FF, 0x3D4FC4),
            (0x55E0B8, 0x1B7F7A),
            (0xFFC65C, 0xC2572E),
            (0xB38CFF, 0x5B3AB8),
        ]
        let pair = pairs[user.colorSeed % pairs.count]
        return LinearGradient(
            colors: [Color(hex: pair.0), Color(hex: pair.1)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}
