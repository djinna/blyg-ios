import Foundation
import Testing
@testable import Blyg

@Suite("Resolution (§12.1)")
struct ResolverTests {
    @Test func directProbeFindsTheManifest() async throws {
        let resolved = try await Resolver(fetcher: FakeFetcher.sample()).resolve("sample.example")
        #expect(resolved.origin == Fixtures.origin)
        #expect(resolved.manifest.title == "Sample Notes")
    }

    @Test func aPostLinkFallsBackToTheConventionalRootMount() async throws {
        let fetcher = FakeFetcher.sample()
        let resolved = try await Resolver(fetcher: fetcher).resolve("https://sample.example/f/\(Fixtures.fragmentEdited)/")
        #expect(resolved.origin == Fixtures.origin)
        #expect(fetcher.requestCount <= Resolver.maxFetches)
    }

    @Test func aFeedURLUpgradesThroughBlygManifest() async throws {
        let fetcher = FakeFetcher([
            "https://feeds.example/sample.xml": .init(body: Fixtures.feed),
            "https://sample.example/blyg.json": .init(body: Fixtures.manifest),
        ])
        let resolved = try await Resolver(fetcher: fetcher).resolve("https://feeds.example/sample.xml")
        #expect(resolved.origin == Fixtures.origin)
    }

    @Test func anHTMLPageWithRelBlygResolves() async throws {
        let fetcher = FakeFetcher([
            "https://www.example.com/about": .init(body: #"<html><head><link href="/notes/blyg.json" rel="blyg"></head></html>"#),
            "https://www.example.com/notes/blyg.json": .init(body: Fixtures.manifest),
        ])
        let resolved = try await Resolver(fetcher: fetcher).resolve("www.example.com/about")
        #expect(resolved.origin.absoluteString == "https://www.example.com/notes/")
    }

    @Test func identityFollowsRedirectsNotTheSiteKey() async throws {
        let fetcher = FakeFetcher([
            "https://old.example/blyg.json": .init(body: Fixtures.manifest, finalURL: "https://new.example/b/blyg.json"),
        ])
        let resolved = try await Resolver(fetcher: fetcher).resolve("old.example")
        #expect(resolved.origin.absoluteString == "https://new.example/b/")
    }

    @Test func failureReportsTheURLsTriedWithinTheBound() async throws {
        let fetcher = FakeFetcher()
        await #expect {
            try await Resolver(fetcher: fetcher).resolve("https://nothing.example/a/b")
        } throws: { error in
            guard case Resolver.Failure.notFound(let tried, _, _) = error else { return false }
            return tried.map(\.absoluteString) == [
                "https://nothing.example/a/b/blyg.json",
                "https://nothing.example/a/b",
                "https://nothing.example/blyg/blyg.json",
                "https://nothing.example/blyg.json",
            ]
        }
        #expect(fetcher.requestCount <= Resolver.maxFetches)
    }

    @Test func aHostThatDoesntExistIsOfferedTheBlygOneDomainUp() async throws {
        let fetcher = FakeFetcher(["https://example.com/blyg/blyg.json": .init(body: Fixtures.manifest)])
        fetcher.fail("blyg.example.com", with: .cannotFindHost)
        let resolver = Resolver(fetcher: fetcher)
        // §12.1 itself never leaves the host it was given: it fails, with the same trail as ever.
        var failure: Error?
        do { _ = try await resolver.resolve("blyg.example.com") } catch { failure = error }
        let tried = ["https://blyg.example.com/blyg.json", "https://blyg.example.com/", "https://blyg.example.com/blyg/blyg.json"]
        #expect(failure as? Resolver.Failure == .notFound(tried: tried.compactMap(URL.init(string:)), answered: false))
        #expect(fetcher.requested == tried)
        // Then, separately, the parent is resolved as an address of its own, to offer.
        let error = try #require(failure)
        let found = try #require(await resolver.nearby(after: error, for: "blyg.example.com"))
        #expect(found.origin.absoluteString == "https://example.com/blyg/")
        #expect(fetcher.requestCount <= tried.count + Resolver.maxFetches)
    }

    @Test func aPlainFeedOneDomainUpIsNotOfferedAsABlyg() async throws {
        // The parent's root serves a plain feed: resolvable (step 6), but the offer is for a blyg, so none is made.
        let fetcher = FakeFetcher(["https://example.com/": .init(body: Fixtures.plainFeed)])
        fetcher.fail("blyg.example.com", with: .cannotFindHost)
        let resolver = Resolver(fetcher: fetcher)
        var failure: Error?
        do { _ = try await resolver.resolve("blyg.example.com") } catch { failure = error }
        let error = try #require(failure)
        #expect(try await resolver.resolve("example.com").feed != nil)
        #expect(await resolver.nearby(after: error, for: "blyg.example.com") == nil)
    }

    @Test func aHostThatAnswersIsNotSecondGuessed() async throws {
        let fetcher = FakeFetcher(["https://example.com/blyg/blyg.json": .init(body: Fixtures.manifest)])
        let resolver = Resolver(fetcher: fetcher)
        var failure: Error?
        do { _ = try await resolver.resolve("blyg.example.com") } catch { failure = error }
        guard case Resolver.Failure.notFound(_, answered: true, _)? = failure as? Resolver.Failure else {
            Issue.record("expected notFound with an answer, got \(String(describing: failure))")
            return
        }
        let error = try #require(failure)
        #expect(await resolver.nearby(after: error, for: "blyg.example.com") == nil)
        #expect(!fetcher.requested.contains { $0.hasPrefix("https://example.com/") })
    }

    @Test func theParentIsOneLabelUpAtTheRoot() {
        #expect(Resolver.parentAddress(of: "blyg.example.com") == "https://example.com/")
        #expect(Resolver.parentAddress(of: "https://blyg.example.com/f/abc/?x=1") == "https://example.com/")
        #expect(Resolver.parentAddress(of: "http://a.b.example.com:8080/x") == "http://b.example.com:8080/")
        #expect(Resolver.parentAddress(of: "example.com") == nil)
        #expect(Resolver.parentAddress(of: "localhost") == nil)
        #expect(Resolver.parentAddress(of: "10.0.0.1") == nil)
        #expect(Resolver.parentAddress(of: "https://[::1]/") == nil)
    }

    @Test func garbageInputIsNotAURL() async {
        await #expect(throws: Resolver.Failure.notAURL) { try await Resolver(fetcher: FakeFetcher()).resolve("   ") }
    }
}
