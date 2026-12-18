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
                    return UIColor(hex: dark ? tint.dark : tint.light).withAlphaComponent(RowWash.opacity(dark: dark))
                })
            }
        }
    }
}
