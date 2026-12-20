import Foundation

/// What a blyg's own public look gives this app: the editor's-pencil color its Blygger Studio shows, light and dark.
/// The protocol has no color member; Studio writes the author's chosen theme into its public `style.css`
/// (src/pages.ts `themeCss`) as a `/* theme: Name */` comment followed by a `:root` block of variables and, for a
/// theme with a dark side, a `prefers-color-scheme: dark` block. Only `--pencil` is read.
nonisolated struct PublicTheme: Codable, Sendable, Equatable, Hashable {
    /// Studio's own pencil, which a blyg on its "auto" theme shows. That is no color of the blyg's own.
    static let studioLightPencil: UInt32 = 0x23608C
    static let studioDarkPencil: UInt32 = 0x8CC0E4
    /// How long a read of `style.css` stands, answered or not, before the next refresh asks again.
    static let reasks: TimeInterval = 86_400

    /// The pencil the stylesheet's theme block sets for light and dark; nil when it has no theme block (Studio's auto theme).
    var pencilLight: UInt32?
    var pencilDark: UInt32?
    /// When `style.css` was last asked for, whatever the answer.
    var checkedAt: Date
    /// For asking next time whether the file has changed.
    var etag: String?
    var lastModified: String?

    /// The color to wash this blyg's rows with, or nil when it has none of its own. Each side is judged alone: an author
    /// can pair Studio's default pencil for one scheme with a color of their own for the other.
    var tint: BlygTint? {
        let tint = BlygTint(light: pencilLight.flatMap { Self.own($0, default: Self.studioLightPencil) },
                            dark: pencilDark.flatMap { Self.own($0, default: Self.studioDarkPencil, Self.studioLightPencil) })
        return tint.light == nil && tint.dark == nil ? nil : tint
    }

    /// A pencil that is not Studio's default for its side. On the light page only its light default is no color: an
    /// author may choose the sky blue there. On the dark page both defaults are, as a theme that kept one default
    /// for both sides carries it into its dark block.
    private static func own(_ pencil: UInt32, default studio: UInt32...) -> UInt32? {
        studio.contains(pencil) ? nil : pencil
    }

    func isDue(now: Date) -> Bool {
        let age = now.timeIntervalSince(checkedAt)
        return age >= Self.reasks || age < 0 // a clock set back must not hold the next read off for good
    }

    /// Blygs whose manifest names Blygger Studio as the generator are the ones whose `style.css` carries a theme block.
    static func isStudio(_ manifest: Manifest) -> Bool { manifest.generator?.hasPrefix("blygger-studio/") == true }
}

/// A blyg's own colors for its rows: the pencil in light and in dark, each nil where the blyg has no color of its own.
nonisolated struct BlygTint: Sendable, Equatable, Hashable {
    var light: UInt32?
    var dark: UInt32?

    func pencil(dark isDark: Bool) -> UInt32? { isDark ? dark : light }
}

nonisolated enum StudioStylesheet {
    /// The theme block's pencils, or nil when the stylesheet has none. The light pencil is in the `:root` block that
    /// follows the marker; the dark one is in the dark block that comes straight after it, and is the light one when
    /// there is no dark block. The reading stops at a block's own closing brace, so a later rule isn't taken for it.
    static func pencils(in css: String) -> (light: UInt32, dark: UInt32)? {
        guard let marker = css.range(of: "/* theme:") else { return nil }
        let rest = css[marker.upperBound...]
        guard let lightEnd = rest.firstIndex(of: "}"), let light = pencil(in: rest[..<lightEnd]) else { return nil }
        let after = rest[rest.index(after: lightEnd)...].drop(while: \.isWhitespace)
        let dark = after.hasPrefix("@media (prefers-color-scheme: dark)")
            ? after.firstIndex(of: "}").flatMap { pencil(in: after[..<$0]) } : nil
        return (light, dark ?? light)
    }

    private static func pencil(in block: Substring) -> UInt32? {
        guard let name = block.range(of: "--pencil:") else { return nil }
        let value = block[name.upperBound...].drop(while: \.isWhitespace)
        guard value.first == "#" else { return nil }
        let digits = value.dropFirst().prefix(6)
        guard digits.count == 6 else { return nil }
        return UInt32(digits, radix: 16)
    }
}

nonisolated extension Syncer {
    /// The same for a blyg this device doesn't follow itself, whose `blyg.json` isn't in hand: that is read first, on the
    /// blyg's own site, to learn whether it is a Studio. One that isn't is remembered as a theme with no color, and asked
    /// again a day later. One that can't be reached keeps what was known.
    @concurrent func readTheme(ofStudioAt origin: URL, known: PublicTheme?, now: Date) async -> PublicTheme? {
        if let known, !known.isDue(now: now) { return known }
        var unread = known ?? PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: now)
        unread.checkedAt = now
        guard let answer = try? await fetcher.get(BlygURL.manifest(origin: origin), headers: [:], confinedTo: origin), answer.isOK,
              let manifest = try? JSONDecoder().decode(Manifest.self, from: answer.data) else { return unread }
        return await readTheme(origin: origin, manifest: manifest, known: known, now: now)
            ?? PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: now)
    }

    /// The blyg's public theme, read from `{origin}style.css`: only for a Studio, and at most once a day, asking whether
    /// it has changed. Nil for a blyg that isn't a Studio. An answer that isn't a Studio stylesheet (an error page, a
    /// redirect off the blyg's site, no answer) keeps what was known and waits the day out all the same.
    /// `@concurrent`: runs off the main actor, after the blyg's posts have been published.
    @concurrent func readTheme(origin: URL, manifest: Manifest, known: PublicTheme?, now: Date) async -> PublicTheme? {
        guard PublicTheme.isStudio(manifest) else { return nil }
        if let known, !known.isDue(now: now) { return known }
        var theme = known ?? PublicTheme(pencilLight: nil, pencilDark: nil, checkedAt: now)
        theme.checkedAt = now
        guard let url = BlygURL.resolve("style.css", against: origin) else { return theme }
        var headers: [String: String] = [:]
        if let etag = known?.etag { headers["If-None-Match"] = etag }
        if let lastModified = known?.lastModified { headers["If-Modified-Since"] = lastModified }
        // The request and its redirects stay on the blyg's own site: no other site is contacted.
        guard let result = try? await fetcher.get(url, headers: headers, confinedTo: origin), result.isOK,
              result.finalURL.host() == url.host(),
              result.contentType.map({ $0.lowercased().contains("text/css") }) ?? true,
              let css = String(data: result.data, encoding: .utf8),
              css.contains("--pencil:") // every Studio stylesheet's own base rules set it; an error page has none
        else { return theme }
        let pencils = StudioStylesheet.pencils(in: css)
        theme.pencilLight = pencils?.light
        theme.pencilDark = pencils?.dark
        theme.etag = result.etag
        theme.lastModified = result.lastModified
        return theme
    }
}
