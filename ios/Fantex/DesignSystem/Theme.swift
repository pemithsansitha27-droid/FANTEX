import SwiftUI

/// Fantex visual language: ink-black canvas, warm "signal" coral accent, mint
/// for live presence, glass surfaces and rounded display type.
enum Theme {
    enum Palette {
        static let background = Color(hex: 0x07080B)
        static let backgroundElevated = Color(hex: 0x0E1015)
        static let surface = Color(hex: 0x14171E)
        static let surfaceHigh = Color(hex: 0x1C2029)
        static let textPrimary = Color.white
        static let textSecondary = Color(hex: 0x9AA1AF)
        static let textTertiary = Color(hex: 0x6C7382)
        static let accent = Color(hex: 0xFF6B4A)
        static let accentDeep = Color(hex: 0xE04E2E)
        static let accentSoft = Color(hex: 0xFFB199)
        static let mint = Color(hex: 0x55E0B8)
        static let sky = Color(hex: 0x6FA8FF)
        static let amber = Color(hex: 0xFFC65C)
        static let danger = Color(hex: 0xFF5D6C)
    }

    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 20
        static let xl: CGFloat = 26
        static let xxl: CGFloat = 34
        static let screen: CGFloat = 20
    }

    enum Radius {
        static let small: CGFloat = 12
        static let tile: CGFloat = 18
        static let card: CGFloat = 26
        static let hero: CGFloat = 32
        static let pill: CGFloat = 999
    }

    enum Layout {
        /// Width of one square card in the Listening now shelf.
        static let shelfCardWidth: CGFloat = 152
        /// Height reserved at the bottom of scroll content for mini player + tab bar.
        static let dockClearance: CGFloat = 24
    }

    enum Fonts {
        static func display(_ size: CGFloat = 32) -> Font {
            .system(size: size, weight: .bold, design: .rounded)
        }

        static func title(_ size: CGFloat = 22) -> Font {
            .system(size: size, weight: .bold, design: .rounded)
        }

        static func headline(_ size: CGFloat = 17) -> Font {
            .system(size: size, weight: .semibold, design: .rounded)
        }

        static func body(_ size: CGFloat = 15) -> Font {
            .system(size: size, weight: .regular, design: .default)
        }

        static func caption(_ size: CGFloat = 13) -> Font {
            .system(size: size, weight: .medium, design: .default)
        }

        static func mono(_ size: CGFloat = 15) -> Font {
            .system(size: size, weight: .semibold, design: .monospaced)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

/// FNV-1a hash so fallback artwork and avatar colours are stable across launches
/// (Swift's `Hasher` is randomly seeded per process and must not drive visuals).
enum StableHash {
    static func value(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
