#if DEBUG
import Foundation

/// A burst as Studio 0.80.0 publishes it, for the feed's fold (spec §13.7): one thread whose five `![[+ text]]` spans
/// became five posts in the same second. The documents are what the sandbox blyg served on 2026-12-17 (a thread
/// created 29 s before its version, every span created in that version's second), with only the origin changed.
/// Studio makes a span a thread of its own, not a fragment.
nonisolated enum BurstFixtures {
    static let origin = URL(string: "https://burst.example/")!
    static let thread = "7t1h6x2y4xeqtsnyqz90cv4de6"
    /// "Now" for the feed's window, after the burst.
    static let now = "2026-12-17T19:00:00Z"

    private static func json(_ body: String) -> Fixtures.Response { Fixtures.Response(status: 200, contentType: "application/json", body: body) }

    static let responses: [String: Fixtures.Response] = [
        "https://burst.example/blyg.json": json(#"{"blyg":"0.4","title":"Burst Notes","author":{"name":"Bo Burst"},"items":"items/index.json"}"#),
        "https://burst.example/items/index.json": json(#"""
{"updated":"2026-12-17T18:22:32Z","items":[{"id":"4d3aws2mdeyrc0b23axza637sw","kind":"thread","created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1},{"id":"2y01736vkdzh5brj2an55gc91n","kind":"thread","created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1},{"id":"0zjhb0mk6rc44fj50zxd716d8d","kind":"thread","created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1},{"id":"5j6c5tzh9f6j5f46dd2jksewwm","kind":"thread","created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1},{"id":"0q8gpwb0rzh48mtfs6t581nsze","kind":"thread","created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1},{"id":"7t1h6x2y4xeqtsnyqz90cv4de6","kind":"thread","created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:22:32Z","version":1}]}
"""#),
        "https://burst.example/items/4d3aws2mdeyrc0b23axza637sw.json": json(#"""
{"blyg":"0.4","id":"4d3aws2mdeyrc0b23axza637sw","kind":"thread","origin":"https://burst.example/","page":"t/4d3aws2mdeyrc0b23axza637sw/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"Fifth span of the burst.","content_html":"<p>Fifth span of the burst.</p>\n","content_hash":"sha256:332ce40f1df28903495ed4b336ac52cf0b7137d064411367913f51bf12203f20","media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
        "https://burst.example/items/2y01736vkdzh5brj2an55gc91n.json": json(#"""
{"blyg":"0.4","id":"2y01736vkdzh5brj2an55gc91n","kind":"thread","origin":"https://burst.example/","page":"t/2y01736vkdzh5brj2an55gc91n/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"Fourth span of the burst.","content_html":"<p>Fourth span of the burst.</p>\n","content_hash":"sha256:5d341643b3a1e7a89909147ac4393c75837f54421ae09c92b897351b1152f44a","media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
        "https://burst.example/items/0zjhb0mk6rc44fj50zxd716d8d.json": json(#"""
{"blyg":"0.4","id":"0zjhb0mk6rc44fj50zxd716d8d","kind":"thread","origin":"https://burst.example/","page":"t/0zjhb0mk6rc44fj50zxd716d8d/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"Third span of the burst.","content_html":"<p>Third span of the burst.</p>\n","content_hash":"sha256:2a91ac17587ffd34eda9a8b8c2ae1c7b27192d268de7d8842db274f5b8c8caaf","media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
        "https://burst.example/items/5j6c5tzh9f6j5f46dd2jksewwm.json": json(#"""
{"blyg":"0.4","id":"5j6c5tzh9f6j5f46dd2jksewwm","kind":"thread","origin":"https://burst.example/","page":"t/5j6c5tzh9f6j5f46dd2jksewwm/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"Second span of the burst.","content_html":"<p>Second span of the burst.</p>\n","content_hash":"sha256:c55c33a5533ce87c486b9f8b520215aa50d8f851c803a1856f9f7b1441227b6d","media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
        "https://burst.example/items/0q8gpwb0rzh48mtfs6t581nsze.json": json(#"""
{"blyg":"0.4","id":"0q8gpwb0rzh48mtfs6t581nsze","kind":"thread","origin":"https://burst.example/","page":"t/0q8gpwb0rzh48mtfs6t581nsze/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:32Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"First span of the burst.","content_html":"<p>First span of the burst.</p>\n","content_hash":"sha256:02be22a1b490ccfcfc231f6c0a400dd4a55e6f9c0e35ace8ac8a34e0d6f0c5d0","media":[],"transclusions":[],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
        "https://burst.example/items/7t1h6x2y4xeqtsnyqz90cv4de6.json": json(#"""
{"blyg":"0.4","id":"7t1h6x2y4xeqtsnyqz90cv4de6","kind":"thread","origin":"https://burst.example/","page":"t/7t1h6x2y4xeqtsnyqz90cv4de6/","author":{"name":"","url":"https://burst.example/"},"created":"2026-12-17T18:22:03Z","updated":"2026-12-17T18:22:32Z","version":1,"content_md":"Burst fixture thread: five spans published with it.\n\n![[0q8gpwb0rzh48mtfs6t581nsze | First span of the burst.]]\n\n![[5j6c5tzh9f6j5f46dd2jksewwm | Second span of the burst.]]\n\n![[0zjhb0mk6rc44fj50zxd716d8d | Third span of the burst.]]\n\n![[2y01736vkdzh5brj2an55gc91n | Fourth span of the burst.]]\n\n![[4d3aws2mdeyrc0b23axza637sw | Fifth span of the burst.]]\n","content_html":"<p>Burst fixture thread: five spans published with it.</p>\n\n<blockquote class=\"blyg-transclusion\" data-blyg-id=\"0q8gpwb0rzh48mtfs6t581nsze\" data-blyg-version=\"1\" data-blyg-label=\"First span of the burst.\">\n<p>First span of the burst.</p>\n\n</blockquote>\n\n<blockquote class=\"blyg-transclusion\" data-blyg-id=\"5j6c5tzh9f6j5f46dd2jksewwm\" data-blyg-version=\"1\" data-blyg-label=\"Second span of the burst.\">\n<p>Second span of the burst.</p>\n\n</blockquote>\n\n<blockquote class=\"blyg-transclusion\" data-blyg-id=\"0zjhb0mk6rc44fj50zxd716d8d\" data-blyg-version=\"1\" data-blyg-label=\"Third span of the burst.\">\n<p>Third span of the burst.</p>\n\n</blockquote>\n\n<blockquote class=\"blyg-transclusion\" data-blyg-id=\"2y01736vkdzh5brj2an55gc91n\" data-blyg-version=\"1\" data-blyg-label=\"Fourth span of the burst.\">\n<p>Fourth span of the burst.</p>\n\n</blockquote>\n\n<blockquote class=\"blyg-transclusion\" data-blyg-id=\"4d3aws2mdeyrc0b23axza637sw\" data-blyg-version=\"1\" data-blyg-label=\"Fifth span of the burst.\">\n<p>Fifth span of the burst.</p>\n\n</blockquote>\n","content_hash":"sha256:3931c4a02ca474d0b09c394f43518682a5fec109347dbeb18ae07bbd9130385e","media":[],"transclusions":[{"id":"0q8gpwb0rzh48mtfs6t581nsze","version":1},{"id":"5j6c5tzh9f6j5f46dd2jksewwm","version":1},{"id":"0zjhb0mk6rc44fj50zxd716d8d","version":1},{"id":"2y01736vkdzh5brj2an55gc91n","version":1},{"id":"4d3aws2mdeyrc0b23axza637sw","version":1}],"changelog":[{"version":1,"at":"2026-12-17T18:22:32Z","note":null}]}
"""#),
    ]
}
#endif
