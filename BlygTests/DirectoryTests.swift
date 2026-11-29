import Foundation
import Testing
@testable import Blyg

@Suite("Finding a blyg by name in blygger.com's directory")
struct DirectoryTests {
    let listings = Directory.decode(Data(Fixtures.directory.utf8)) ?? []

    func listing(_ origin: String, _ title: String, author: String? = nil, lastPost: String? = nil) -> Directory.Listing {
        Directory.Listing(origin: URL(string: origin)!, title: title, author: author, lastPost: BlygDate.parse(lastPost))
    }

    @Test func theDirectoryIsReadLeniently() throws {
        #expect(listings.map(\.title) == ["Elsewhere Journal", "Sample Notes", "Quiet Field"])
        #expect(listings[0].author == "Eli Elsewhere")
        #expect(listings[0].lastPost == BlygDate.parse("2026-11-17T14:00:00Z"))
        #expect(listings[2].author == nil, "a null author")
        #expect(listings[2].lastPost == nil)

        // A listing that won't read is skipped, not the whole file; a file that isn't a directory is nil.
        let mixed = #"{"blygs":[{"title":"No origin"},{"origin":"ftp://x.example/"},{"origin":" https://ok.example/ ","title":""},7]}"#
        let read = try #require(Directory.decode(Data(mixed.utf8)))
        #expect(read.map(\.origin.absoluteString) == ["https://ok.example/"])
        #expect(read.first?.title == "ok.example", "no title: its address stands in")
        #expect(Directory.decode(Data(#"{"items":[]}"#.utf8)) == nil)
        #expect(Directory.decode(Data("<html>".utf8)) == nil)
    }

    @Test func aNameFindsItsBlygByTitleAuthorOrAddress() {
        #expect(Directory.search("elsew", in: listings).map(\.title) == ["Elsewhere Journal"])
        #expect(Directory.search("ELI", in: listings).map(\.title) == ["Elsewhere Journal"], "the author, any case")
        #expect(Directory.search("sam sample", in: listings).map(\.title) == ["Sample Notes"], "every word must match")
        #expect(Directory.search("eli sample", in: listings).isEmpty)
        #expect(Directory.search("quiet.example", in: listings).map(\.title) == ["Quiet Field"])
        #expect(Directory.search("nobody", in: listings).isEmpty)
        #expect(Directory.search("e", in: listings).isEmpty, "one letter isn't searched")
        #expect(Directory.search("cafe", in: [listing("https://c.example/", "Café Notes")]).count == 1, "accents ignored")
    }

    @Test func anAddressOrANearMissFindsTheBlygItPointsAt() {
        #expect(Directory.search("https://elsewhere.example/", in: listings).map(\.title) == ["Elsewhere Journal"])
        #expect(Directory.search("blyg.elsewhere.example", in: listings).map(\.title) == ["Elsewhere Journal"],
                "a subdomain that doesn't exist finds the blyg one domain up")
        #expect(Directory.search("https://elsewhere.example/f/abc/", in: listings).map(\.title) == ["Elsewhere Journal"])
        #expect(Directory.search("other.example", in: listings).isEmpty)
    }

    @Test func theBestMatchesComeFirst() {
        let found = Directory.search("note", in: [
            listing("https://a.example/", "Footnotes", lastPost: "2026-11-28T00:00:00Z"),
            listing("https://b.example/", "Notebook", lastPost: "2026-11-01T00:00:00Z"),
            listing("https://c.example/", "Notes Daily", lastPost: "2026-11-20T00:00:00Z"),
        ])
        #expect(found.map(\.title) == ["Notes Daily", "Notebook", "Footnotes"],
                "a word that begins a title first, then the latest post; a match inside a word last")
        let many = (0..<20).map { listing("https://n\($0).example/", "Note \($0)") }
        #expect(Directory.search("note", in: many).count == 8)
    }

    @Test func aBareWordIsANameNotAnAddress() {
        #expect(Directory.isName("sam"))
        #expect(Directory.isName(" two words "))
        #expect(!Directory.isName("example.com"))
        #expect(!Directory.isName("localhost:8787"))
        #expect(!Directory.isName("https://x"))
        #expect(!Directory.isName("   "))
    }

    @MainActor @Test func theDirectoryIsFetchedOnceAndAFailureIsNotKept() async throws {
        let fetcher = FakeFetcher.sample()
        let model = LibraryModel(inMemoryWith: fetcher)
        #expect(try await model.directory().count == 3)
        #expect(try await model.directory().count == 3)
        #expect(fetcher.requested.filter { $0 == Directory.url.absoluteString }.count == 1)

        let offline = FakeFetcher()
        offline.fail("blygger.com", with: .notConnectedToInternet)
        let other = LibraryModel(inMemoryWith: offline)
        await #expect(throws: Directory.Failure.unavailable) { try await other.directory() }
        offline.fail("blygger.com", with: nil)
        offline.set(Directory.url.absoluteString, .init(body: Fixtures.directory))
        #expect(try await other.directory().count == 3, "asked again after a failure")
    }

    @MainActor @Test func followedBlygsAreSearchableToo() async throws {
        let model = LibraryModel(inMemoryWith: FakeFetcher.sample())
        try await model.add("sample.example")
        #expect(Directory.search("sam", in: model.followedListings).map(\.origin) == [Fixtures.origin])
    }
}
