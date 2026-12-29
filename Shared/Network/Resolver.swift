import Foundation

/// Turns a URL someone typed or shared into a blyg (spec §12.1, steps 1–5), or else a plain RSS or Atom feed
/// (step 6, the legacy L0 subscription of §13.6). Step 7 (hopper feeds) isn't supported: a hopper's feed under a
/// blyg resolves to the whole blyg, as the spec allows. Failure comes with the trail of URLs tried.
nonisolated struct Resolver: Sendable {
    let fetcher: any Fetching
    /// The Share extension offers only blygs: a plain feed is then neither read nor returned, which spares it
    /// parsing one. Everything that finds a blyg is the same.
    var blygsOnly = false
    /// §12: resolution is bounded at six fetches.
    static let maxFetches = 6

    struct Resolved: Sendable, Equatable {
        var origin: URL
        var manifest: Manifest
        /// Set when what was found is a plain feed, not a blyg. Then `origin` is the feed's address and
        /// `manifest` holds only its title (see `SavedBlyg.feed`).
        var feed: FoundFeed? = nil
    }

    /// A plain feed, as fetched while resolving: its entries need no second fetch.
    struct FoundFeed: Sendable, Equatable {
        var parsed: ParsedFeed
        var etag: String?
        var lastModified: String?
    }

    enum Failure: Error, Equatable {
        case notAURL
        /// `answered`: whether any of those fetches got an HTTP answer. False means nothing is there at all
        /// (no such host, or it never responds), which is when `nearby(after:for:)` looks one domain up.
        /// `limited`: whether one of the answers was a 429, so the address may well be good and asked too often.
        case notFound(tried: [URL], answered: Bool = true, limited: Bool = false)
    }

    /// `@concurrent`: a page of up to 8 MB may be scanned here, so it runs off the caller's actor (see `Syncer.refresh`).
    @concurrent func resolve(_ input: String) async throws -> Resolved {
        guard let candidate = BlygURL.candidateOrigin(from: input) else { throw Failure.notAURL }
        var tried: [URL] = []
        var answered = false, limited = false
        /// Step 3's feed when it's a plain one: held, since a later step may still find a manifest (§12.1).
        var heldFeed: Resolved?
        /// Step 6's autodiscovery: a feed the input's HTML names with `rel="alternate"`.
        var discovered: URL?

        func get(_ url: URL) async -> FetchResult? {
            guard !Task.isCancelled else { return nil } // nobody is waiting for the answer: ask no further
            tried.append(url)
            guard let result = try? await fetcher.get(url) else { return nil }
            answered = true
            if result.status == 429 { limited = true }
            return result
        }

        func probeManifest(_ url: URL) async -> Resolved? {
            guard tried.count < Self.maxFetches, !tried.contains(url) else { return nil }
            guard let result = await get(url), result.isOK,
                  let manifest = try? JSONDecoder().decode(Manifest.self, from: result.data),
                  let origin = BlygURL.identityOrigin(manifestURL: result.finalURL) else { return nil }
            return Resolved(origin: origin, manifest: manifest)
        }

        // Step 2: direct probe.
        if let found = await probeManifest(BlygURL.manifest(origin: candidate)) { return found }

        // Steps 3 and 4: what does the input URL itself serve? A feed with <blyg:manifest>, or HTML with <link rel="blyg">.
        let inputURL = Self.inputURL(input) ?? candidate
        if tried.count < Self.maxFetches, !tried.contains(inputURL) {
            if let result = await get(inputURL), result.isOK {
                if let manifestRef = FeedManifestLink.find(in: result.data),
                   let url = BlygURL.resolve(manifestRef, against: result.finalURL),
                   let found = await probeManifest(url) {
                    return found
                }
                if let html = String(data: result.data, encoding: .utf8) {
                    if let href = Self.relBlyg(in: html),
                       let url = BlygURL.resolve(HTMLText.decodeEntities(href), against: result.finalURL),
                       let found = await probeManifest(url) {
                        return found
                    }
                    discovered = Self.relAlternateFeed(in: html).flatMap { BlygURL.resolve(HTMLText.decodeEntities($0), against: result.finalURL) }
                }
                heldFeed = blygsOnly ? nil : Self.plainFeed(result)
            }
        }

        // Step 5: conventional mounts at the host root.
        if var root = URLComponents(url: candidate, resolvingAgainstBaseURL: false) {
            for path in ["/blyg/blyg.json", "/blyg.json"] {
                root.path = path
                if let url = root.url, let found = await probeManifest(url) { return found }
            }
        }

        // Step 6: the plain feed step 3 held, or the one the page names.
        if let heldFeed { return heldFeed }
        if let discovered, tried.count < Self.maxFetches, !tried.contains(discovered) {
            if let result = await get(discovered), result.isOK {
                // A page may name a blyg's own feed: then it's the blyg, if the bound leaves a fetch for its manifest.
                if let manifestRef = FeedManifestLink.find(in: result.data),
                   let url = BlygURL.resolve(manifestRef, against: result.finalURL),
                   let found = await probeManifest(url) {
                    return found
                }
                if !blygsOnly, let feed = Self.plainFeed(result) { return feed }
            }
        }
        throw Failure.notFound(tried: tried, answered: answered, limited: limited)
    }

    /// After a failed resolution where nothing answered at all: is there a blyg one domain up?
    /// `blyg.example.com` doesn't exist, but `example.com/blyg/` does. This is not part of §12.1, which probes only
    /// the input's own host, so that every reader handed one URL reaches the same blyg. It's a separate resolution
    /// of a different address, for the person to accept or not; never followed without their say.
    @concurrent func nearby(after failure: Error, for input: String) async -> Resolved? {
        guard case Failure.notFound(_, answered: false, _) = failure, let parent = Self.parentAddress(of: input),
              let found = try? await resolve(parent), found.feed == nil else { return nil } // offered as a blyg, so only a blyg
        return found
    }

    /// The input's host one level up, at its root: `https://blyg.example.com/x` → `https://example.com/`.
    /// Only for a host of three labels or more (`example.com` has no parent worth trying), never an IP address.
    /// With no public suffix list, `example.co.uk` would give `co.uk`: it's only ever offered, so that's left.
    static func parentAddress(of input: String) -> String? {
        guard let candidate = BlygURL.candidateOrigin(from: input),
              var parts = URLComponents(url: candidate, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(), !host.contains(":") else { return nil }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 3, !labels.contains(where: \.isEmpty),
              !labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return nil }
        parts.host = labels.dropFirst().joined(separator: ".")
        parts.path = "/"
        return parts.url?.absoluteString
    }

    /// The fetched document as a plain feed, if it is one and has no `<blyg:manifest>`. Its identity is its own
    /// address as finally fetched (§12.2), spelled as `FeedURL` spells it.
    static func plainFeed(_ result: FetchResult) -> Resolved? {
        guard FeedManifestLink.find(in: result.data) == nil,
              let parsed = FeedParser.parse(result.data, base: result.finalURL) else { return nil }
        let origin = FeedURL.normalized(result.finalURL)
        return Resolved(origin: origin, manifest: Manifest(blyg: "", title: parsed.title),
                        feed: FoundFeed(parsed: parsed, etag: result.etag, lastModified: result.lastModified))
    }

    /// The input as typed (scheme added, fragment dropped), for steps 3–4.
    static func inputURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), parts.host != nil else { return nil }
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        return parts.url
    }

    /// `<link rel="blyg" href="…">` in an HTML page (§12.1 step 4).
    static func relBlyg(in html: String) -> String? {
        var search = html[...]
        while let start = search.range(of: "<link", options: .caseInsensitive) {
            guard let end = search[start.upperBound...].firstIndex(of: ">") else { return nil }
            let tag = search[start.upperBound..<end]
            if let rel = HTMLText.attribute("rel", in: tag),
               rel.lowercased().split(separator: " ").contains("blyg"),
               let href = HTMLText.attribute("href", in: tag) {
                return href
            }
            search = search[end...]
        }
        return nil
    }

    /// The first `<link rel="alternate" type="application/rss+xml">` (or Atom's type) in an HTML page: standard
    /// feed autodiscovery, for step 6.
    static func relAlternateFeed(in html: String) -> String? {
        var search = html[...]
        while let start = search.range(of: "<link", options: .caseInsensitive) {
            guard let end = search[start.upperBound...].firstIndex(of: ">") else { return nil }
            let tag = search[start.upperBound..<end]
            if let rel = HTMLText.attribute("rel", in: tag), rel.lowercased().split(separator: " ").contains("alternate"),
               let type = HTMLText.attribute("type", in: tag)?.lowercased(),
               type.contains("rss") || type.contains("atom"),
               let href = HTMLText.attribute("href", in: tag) {
                return href
            }
            search = search[end...]
        }
        return nil
    }
}

/// Finds `<blyg:manifest>` in an RSS feed (§7), by namespace, not by prefix.
nonisolated final class FeedManifestLink: NSObject, XMLParserDelegate {
    static let namespace = "https://blygger.org/ns/0.1"
    private var inManifest = false
    private var text = ""
    private(set) var value: String?

    static func find(in data: Data) -> String? {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        let delegate = FeedManifestLink()
        parser.delegate = delegate
        parser.parse()
        return delegate.value
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if namespaceURI == Self.namespace, elementName == "manifest" { inManifest = true; text = "" }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inManifest { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if inManifest, namespaceURI == Self.namespace, elementName == "manifest" {
            inManifest = false
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { value = trimmed; parser.abortParsing() }
        }
    }
}
