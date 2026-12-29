import Foundation
import Testing
@testable import Blyg

/// Intent, for every test here: "While Studio looks for new posts, scrolling and pulling go on as ever: nothing goes missing
/// or shows twice, nothing is called an error that isn't one, and once Studio is done the feed is exactly Studio's."
@MainActor @Suite("Reading while Studio looks for new posts")
struct StudioRestartTests {
    /// Studio changes between pages (new posts, late ones, edits, withdrawals, blygs followed and unfollowed on another
    /// device) while the person scrolls, pulls and unfollows, in an order that differs with each seed.
    @Test(arguments: [1, 20, 200], 1...6 as ClosedRange<UInt64>)
    func whateverChangesMeanwhileTheFeedEndsAsStudiosAndNothingIsLostOnTheWay(follows: Int, seed: UInt64) async {
        var random = SplitMix(state: seed)
        func pick(_ range: Range<Int>) -> Int { Int.random(in: range, using: &random) }
        let studio = BusyStudio(follows: follows, posts: 400, roundTrip: .milliseconds([20, 100, 400][pick(0..<3)]),
                                handling: .milliseconds([0, 20, 75][pick(0..<3)]), seed: seed)
        studio.changesPosts = true
        studio.sendsETags = false
        let app = await BusyReading(studio)
        await app.scroll(to: pick(0..<400))
        studio.look()
        var steps = 0
        while studio.isLooking || steps < 5 {
            steps += 1
            let before = Set(app.feed.rows.map(\.document.id))
            switch pick(0..<8) {
            case 0: studio.pass(.milliseconds(pick(0..<800)))
            case 1: await app.feed.read()
            case 2:
                async let more: Void = app.feed.loadMore()
                async let again: Void = app.feed.read()
                _ = await (more, again)
            case 3 where studio.follows.count > 1:
                let sub = studio.follows[pick(0..<studio.follows.count)]
                studio.unfollow(sub)
                await app.reader.noteUnfollowed(id: "s\(sub)", by: app.reader.source()!)
            default: await app.feed.loadMore()
            }
            let ids = app.feed.rows.map(\.document.id)
            #expect(Set(ids).count == ids.count, "shown twice, step \(steps)")
            #expect(before.intersection(studio.feedIDs).subtracting(ids).isEmpty, "lost, step \(steps)")
            #expect(app.says == nil, "step \(steps)")
        }
        await app.readToTheEnd()
        await app.feed.read()
        await app.readToTheEnd()
        #expect(app.shown == studio.feed)
    }

    /// Few blygs are looked in within three seconds: nothing waits, however often the cursor expires.
    @Test(arguments: [1, 20], 1...5 as ClosedRange<UInt64>)
    func aShortLookIsNeverWaitedFor(follows: Int, seed: UInt64) async {
        let (app, waits) = await atTheEnd(of: 300, BusyStudio(follows: follows, posts: 1000, seed: seed))
        let more = await app.waitForMore()
        #expect(app.feed.rows.count > 300 && app.says == nil)
        #expect(waits.all.isEmpty, "\(more)")
    }

    /// With 200 blygs the feed was read again so often that it used up the 600 requests a minute Studio answers, and the
    /// next posts never came. A pause is at most a second, and a tenth of the time it has taken so far.
    @Test(arguments: [50, 100], 1...3 as ClosedRange<UInt64>)
    func aLongLookIsAskedAboutLessAndLessAndTheNextPostsCome(roundTrip: Int, seed: UInt64) async {
        let (app, waits) = await atTheEnd(of: 500, BusyStudio(follows: 200, posts: 1000, roundTrip: .milliseconds(roundTrip), seed: seed))
        let began = app.studio.time
        let more = await app.waitForMore()
        #expect(app.feed.rows.count > 500 && app.says == nil)
        #expect(more.requests < 300)
        #expect(!waits.all.isEmpty)
        for wait in waits.all { #expect(wait.length <= .seconds(1) && wait.length <= (wait.at - began) / 10 && wait.at - began > .seconds(3)) }
    }

    /// A pull during a pause isn't held up by it, and the pause ends without a read of its own.
    @Test func aPullDuringAPauseReadsAtOnce() async {
        let studio = BusyStudio(follows: 200, posts: 1000)
        let (app, _) = await atTheEnd(of: 300, studio)
        var pulls = 0, asked = 0
        app.reader.wait = { [feed = app.feed] _ in
            guard pulls == 0 else { return studio.pass(.seconds(1)) }
            pulls += 1
            await feed.read()
            asked = studio.calls.count
        }
        for _ in 0..<200 where pulls == 0 { await app.feed.loadMore() }
        #expect(pulls == 1 && studio.calls.count == asked && app.says == nil && !app.feed.loading)
    }

    /// A connection dropped, or Studio failing, in the middle of all this is said, and trying again carries on.
    @Test(arguments: [-1, 401, 429, 500], [0, 1, 2, 3, 5, 8, 13, 40])
    func aRealFailureMeanwhileIsShownAndTryingAgainCarriesOn(status: Int, after: Int) async {
        let studio = BusyStudio(follows: 200, posts: 700)
        studio.changesPosts = true
        studio.sendsETags = false
        let (app, _) = await atTheEnd(of: 300, studio)
        let before = Set(app.feed.rows.map(\.document.id))
        studio.fail(status, after: after)
        for _ in 0..<200 where app.says == nil { await app.feed.loadMore() }
        let words = switch status {
        case -1: "Couldn't reach your Studio."
        case 401: "Your Studio didn't accept this token."
        default: "Studio broke"
        }
        #expect(app.says?.hasPrefix(words) == true && !app.feed.loading)
        #expect(before.intersection(studio.feedIDs).subtracting(app.feed.rows.map(\.document.id)).isEmpty)
        studio.fail(nil)
        studio.pass(.seconds(120))
        await app.readToTheEnd()
        #expect(app.shown == studio.feed && app.says == nil)
    }

    final class Waits { var all: [(at: Duration, length: Duration)] = [] }

    /// The person has scrolled to `count` posts and stays there, and Studio has just begun to look.
    private func atTheEnd(of count: Int, _ studio: BusyStudio) async -> (BusyReading, Waits) {
        let app = await BusyReading(studio), waits = Waits()
        await app.scroll(to: count)
        app.reader.wait = { waits.all.append((studio.time, $0)); studio.pass($0) }
        studio.pass(.seconds(120))
        studio.look()
        studio.pass(.milliseconds(700))
        return (app, waits)
    }
}
