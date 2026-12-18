import SwiftUI
import UIKit

/// The light wash of a blyg's own color behind each of its rows in the feed, so one blyg's posts are easy to tell apart.
/// Stored as `tintPosts` in UserDefaults (privacy manifest: CA92.1); on unless turned off in Settings.
nonisolated enum RowWash {
    static let storageKey = "tintPosts"
    /// Of the tint over the theme's page: a dark page takes more to show at all.
    static let lightOpacity = 0.08
    static let darkOpacity = 0.14

    static func opacity(dark: Bool) -> Double { dark ? darkOpacity : lightOpacity }

    /// WCAG contrast ratio between two sRGB colors.
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        func luminance(_ v: UInt32) -> Double {
            let c = [16, 8, 0].map { Double((v >> UInt32($0)) & 0xFF) / 255 }
                .map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// `text` when it holds `minimum`:1 on `ground`; otherwise the nearest color to it, on the line toward black (on a
    /// light ground) or white (on a dark one), that does. The wash is faint, so a theme's own colors almost always pass
    /// and only the ones already close to the limit move, and by a little.
    static let minimumContrast = 4.5

    static func legible(_ text: UInt32, on ground: UInt32, minimum: Double = minimumContrast) -> UInt32 {
        guard contrast(text, ground) < minimum else { return text }
        let target: UInt32 = contrast(0x000000, ground) >= contrast(0xFFFFFF, ground) ? 0x000000 : 0xFFFFFF
        for step in 1...100 {
            let t = Double(step) / 100
            func channel(_ shift: UInt32) -> UInt32 {
                let (a, b) = (Double((text >> shift) & 0xFF), Double((target >> shift) & 0xFF))
                return UInt32((a + (b - a) * t).rounded())
            }
            let mixed = channel(16) << 16 | channel(8) << 8 | channel(0)
            if contrast(mixed, ground) >= minimum { return mixed }
        }
        return target
    }

    /// The color a row ends up with: `tint` at the wash's opacity over `page`, in sRGB as the screen mixes it.
    static func blend(_ tint: UInt32, over page: UInt32, dark: Bool) -> UInt32 {
        let alpha = opacity(dark: dark)
        func channel(_ shift: UInt32) -> UInt32 {
            let (t, p) = (Double((tint >> shift) & 0xFF), Double((page >> shift) & 0xFF))
            return UInt32((t * alpha + p * (1 - alpha)).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }
}

/// A feed row's background: the theme's page, and over it the blyg's wash when it has one.
struct RowBackground: View {
    let tint: BlygTint?
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            theme.page
            if let tint {
                Color(UIColor { traits in
                    let dark = traits.userInterfaceStyle == .dark
                    guard let pencil = tint.pencil(dark: dark) else { return .clear }
                    return UIColor(hex: pencil).withAlphaComponent(RowWash.opacity(dark: dark))
                })
            }
        }
    }
}
