import Foundation
import Testing
@testable import Blyg

/// Intent, for every test here: "Following, unfollowing or renaming one blyg makes only the rows that show it, and the
/// feed is always the one that making every row from nothing would give."
@Suite("A Studio's rows when its follow list changes") @MainActor
struct StudioRowReuseTests {
    static let studio = SavedBlyg(origin: URL(string: "https://studio.example/")!, manifest: Manifest(blyg: "0.4", title: "My Studio"), addedAt: feedNow)

    static func subscription(_ id: String, _ title: String?, at host: String) -> StudioSubscription {
        StudioSubscription(id: id, kind: "blyg", origin: "https://\(host).example/", title: title, feedUrl: nil, hopperFeedUrl: nil)
    }

    static func reply(to subscription: String?) -> ReadingEntry.Answered {
        .init(label: "a fragment", url: "https://answered.example/f/z/", origin: "https://answered.example/", id: "z", version: 1, excerpt: "hm", sub: subscription)
    }

    /// `title` is the one Studio sends with the post. Without it, the row takes the list's.
    static func imported(_ key: String, from subscription: String, title: String = "", page: String? = nil, answering: ReadingEntry.Answered? = nil,
                         words: String = "Some words") -> ReadingEntry {
        ReadingEntry(key: key, source: "imported", contentHtml: "<p>\(words) <em>and</em> <a href=\"https://example.com/\">more</a></p>", displayAt: "2026-12-16T10:00:00Z",
                     imported: .init(subscriptionId: subscription, subscriptionTitle: title, remoteId: key, sourceUrl: page, version: 1), inResponseTo: answering)
    }

    static func own(_ key: String, answering: ReadingEntry.Answered? = nil) -> ReadingEntry {
        ReadingEntry(key: key, source: "own", contentHtml: "<p>Mine</p>", displayAt: "2026-12-16T10:00:00Z", own: .init(id: key, private: false), inResponseTo: answering)
    }

    /// Makes the rows again after a change. `made` are the entries whose row was made and not kept: the rows handed over
    /// each carry a mark that no new row has. `rows` are kept and new ones together, without it.
    static func remake(_ entries: [ReadingEntry], names: StudioRows.Names, tints: [URL: BlygTint] = [:],
                       reusing built: StudioRows.Built) async -> (rows: [TimelineEntry], made: [String], built: StudioRows.Built) {
        var marked = built
        for key in built.rows.keys { marked.rows[key]?.row?.quoteCount = -1 }
        let again = await StudioRows.make(entries, names: names, tints: tints, reusing: marked, showing: []).built
        let made = entries.map(\.key).filter { again.rows[$0]?.row.map { $0.quoteCount != -1 } ?? false }
        let result = await StudioRows.make(entries, names: names, tints: tints, reusing: built, showing: [])
        return (result.rows ?? [], made, result.built)
    }

    /// The rows that differ from those made from nothing. The styled text is compared by itself, in case `==` leaves it out.
    static func differences(_ rows: [TimelineEntry], _ entries: [ReadingEntry], names: StudioRows.Names, tints: [URL: BlygTint] = [:]) async -> [String] {
        let fresh = await StudioRows.make(entries, names: names, tints: tints, reusing: .init(), showing: []).rows ?? []
        guard rows.map(\.id) == fresh.map(\.id) else { return ["posts \(rows.map(\.id)) / \(fresh.map(\.id))"] }
        return zip(rows, fresh).filter { $0 != $1 || $0.styledExcerpt != $1.styledExcerpt }.map(\.0.id)
    }

    @Test func aChangeToTheListMakesOnlyTheRowsThatShowIt() async {
        let entries = [
            Self.imported("oak", from: "a"), Self.imported("elmAnswersOak", from: "b", answering: Self.reply(to: "a")),
            Self.own("mine"), Self.own("mineAnswersElm", answering: Self.reply(to: "b")),
            Self.imported("elmAnswersMine", from: "b", answering: Self.reply(to: ReplyQuote.ownSubscription)),
            Self.imported("unlisted", from: "u", page: "https://unlisted.example/f/unlisted/"),
        ]
        let list = [Self.subscription("a", "Oak", at: "oak"), Self.subscription("b", "Elm", at: "elm")]
        let all = entries.map(\.key)

        func check(_ change: String, makes expected: [String], studio: SavedBlyg = Self.studio, _ after: [StudioSubscription]) async {
            let before = await StudioRows.make(entries, names: .init(studio: Self.studio, subscriptions: list), tints: [:], reusing: .init(), showing: [])
            let names = StudioRows.Names(studio: studio, subscriptions: after)
            let again = await Self.remake(entries, names: names, reusing: before.built)
            #expect(again.made == expected, "\(change)")
            #expect(await Self.differences(again.rows, entries, names: names) == [], "\(change)")
        }
        await check("nothing", makes: [], list)
        await check("another order", makes: [], list.reversed())
        await check("one more followed", makes: [], list + [Self.subscription("c", "Ash", at: "ash")])
        await check("one unfollowed", makes: ["oak", "elmAnswersOak"], [list[1]])
        await check("one renamed", makes: ["oak", "elmAnswersOak"], [Self.subscription("a", "Old Oak", at: "oak"), list[1]])
        await check("one at a new address", makes: ["oak"], [Self.subscription("a", "Oak", at: "oak2"), list[1]])
        await check("an id used again for another blyg", makes: ["oak", "elmAnswersOak"], [Self.subscription("a", "Yew", at: "yew"), list[1]])
        await check("a blyg that wasn't on the list", makes: ["unlisted"], list + [Self.subscription("u", "Found", at: "found")])
        var renamed = Self.studio
        renamed.manifest.title = "My Other Name"
        await check("the owner's own renamed", makes: all, studio: renamed, list)
        let moved = SavedBlyg(origin: URL(string: "https://moved.example/")!, manifest: Self.studio.manifest, addedAt: feedNow)
        await check("the owner's own at a new address", makes: all, studio: moved, list)
    }

    /// Many changes one after another, each on top of the rows kept from the last: a row kept wrongly stays wrong and is seen.
    @Test(arguments: [1, 2, 3, 4] as [UInt64])
    func afterAnyRunOfChangesTheRowsAreTheOnesMadeFromNothing(seed: UInt64) async {
        var random = Seeded(state: seed)
        func pick(_ count: Int) -> Int { Int.random(in: 0..<count, using: &random) }
        func blyg(_ id: String) -> StudioSubscription {
            Self.subscription(id, pick(6) == 0 ? nil : "Name \(pick(5))", at: "host\(pick(8))")
        }
        // Eight ids and only some on the list, so many a post is from, or answers, a blyg the list doesn't name.
        func entry(_ key: String) -> ReadingEntry {
            let answering: ReadingEntry.Answered? = switch pick(4) {
            case 0: Self.reply(to: "s\(pick(8))")
            case 1: Self.reply(to: pick(2) == 0 ? ReplyQuote.ownSubscription : nil)
            default: nil
            }
            guard pick(5) > 0 else { return Self.own(key, answering: answering) }
            return Self.imported(key, from: "s\(pick(8))", title: pick(3) == 0 ? "Studio's name" : "", page: pick(2) == 0 ? nil : "https://page\(pick(3)).example/f/\(key)/",
                                 answering: answering, words: "Words \(pick(100))")
        }
        var entries = (0..<40).map { entry("e\($0)") }
        var list = (0..<4).map { blyg("s\($0)") }
        var studio = Self.studio
        var names = StudioRows.Names(studio: studio, subscriptions: list)
        var built = await StudioRows.make(entries, names: names, tints: [:], reusing: .init(), showing: []).built
        var kept = 0

        for step in 0..<150 {
            let before = (list: list, entries: entries, own: names.own)
            for _ in 0...pick(3) {
                switch pick(8) {
                case 0, 1: // follow, or a new name, address or both for one followed already
                    let id = "s\(pick(8))"
                    list.removeAll { $0.id == id }
                    list.append(blyg(id))
                case 2: if !list.isEmpty { list.remove(at: pick(list.count)) }
                case 3: if !list.isEmpty { list[pick(list.count)].title = "Name \(pick(5))" }
                case 4: if !list.isEmpty { list[pick(list.count)].origin = "https://host\(pick(8)).example/" }
                case 5: if pick(4) == 0 { studio.manifest.title = "Mine \(pick(3))" }
                case 6: let at = pick(40); entries[at] = entry(entries[at].key)
                default: list.shuffle(using: &random)
                }
            }
            names = .init(studio: studio, subscriptions: list)
            let tints = pick(2) == 0 ? [:] : [URL(string: "https://host3.example/")!: BlygTint(light: 0xC71585, dark: nil)]
            let again = await Self.remake(entries, names: names, tints: tints, reusing: built)
            built = again.built
            #expect(await Self.differences(again.rows, entries, names: names, tints: tints) == [], "step \(step)")

            // Only what names a subscription that changed, or changed itself, may be made.
            let ids = Set((before.list + list).compactMap(\.id))
            let changed = ids.filter { id in before.list.first { $0.id == id } != list.first { $0.id == id } }
            let may = zip(before.entries, entries).filter { old, new in
                old != new || before.own != names.own || changed.contains(new.imported?.subscriptionId ?? "") || changed.contains(new.inResponseTo?.sub ?? "")
            }.map(\.1.key)
            #expect(Set(again.made).subtracting(may) == [], "step \(step)")
            kept += entries.count - again.made.count
        }
        #expect(kept > 150 * 40 / 2) // the changes left most rows alone, so keeping them was put to the test
    }

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}
