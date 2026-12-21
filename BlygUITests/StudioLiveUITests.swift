import XCTest

/// The app against a real Studio over https: connecting, its feeds, and follows that cross from one device to another.
/// Opt-in, because each of the first two tests follows and unfollows one public feed there and has the Studio fetch
/// everything it follows: the test process needs BLYG_LIVE_CHECK=feeds and BLYG_SANDBOX_TOKEN, a token made by that
/// Studio with owner:manage (xcodebuild passes TEST_RUNNER_-prefixed variables through). BLYG_LIVE_STUDIO names a Studio
/// other than the sandbox, for a rehearsal on one run locally.
/// Every launch keeps its library and token in memory, so each is a device that has never run the app before.
final class StudioLiveUITests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private var studio: URL { URL(string: env["BLYG_LIVE_STUDIO"] ?? "https://blyg-sandbox.exe.xyz/")! }
    /// A feed the Studio doesn't follow: the test fails before touching anything if it does.
    private let feed = "https://www.nasa.gov/feed/"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(env["BLYG_LIVE_CHECK"] == "feeds" && env["BLYG_SANDBOX_TOKEN"]?.isEmpty == false, "opt-in: follows a feed on a real Studio")
        XCTAssertTrue(studio.scheme == "https" && ["blyg-sandbox.exe.xyz", "studio.localtest.me"].contains(studio.host()), "only the sandbox or a local Studio")
    }

    // MARK: The other device, as the Studio sees one: the same calls, made from the test

    private struct Subscription: Decodable { let id, status: String; let origin, feedUrl, lastPollAt: String? }
    private struct Hopper: Decodable { let id, name: String }
    private struct Items<Item: Decodable>: Decodable { let items: [Item] }

    private func call(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil, token: String? = nil) async throws -> (Int, Data) {
        let url = studio.appending(path: "api/\(path)").appending(queryItems: query.map { URLQueryItem(name: $0.key, value: $0.value) })
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer \(token ?? env["BLYG_SANDBOX_TOKEN"] ?? "")", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private func items<Item: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> [Item] {
        let (status, data) = try await call("GET", path, query: query)
        XCTAssertEqual(status, 200, path)
        return try JSONDecoder().decode(Items<Item>.self, from: data).items
    }

    private func scopes(of token: String?) async throws -> Set<String> {
        struct Capabilities: Decodable { let scopes: Set<String> }
        let (status, data) = try await call("GET", "capabilities", token: token)
        XCTAssertEqual(status, 200, "the Studio at \(studio.host() ?? "") takes this token")
        return try JSONDecoder().decode(Capabilities.self, from: data).scopes
    }

    /// The Studio's own answer to whether it follows the test's feed.
    private func followed() async throws -> Subscription? {
        let all: [Subscription] = try await items("subscriptions")
        return all.first { $0.feedUrl == feed || $0.origin == feed }
    }

    /// The first words of the newest posts of one of the Studio's feeds, in the order the Studio itself answers; empty
    /// for a post without text.
    private func newest(_ lens: [String: String] = [:]) async throws -> [String] {
        struct Entry: Decodable { let contentHtml: String }
        let entries: [Entry] = try await items("reading", query: lens)
        return entries.prefix(6).map { entry in
            let runs = entry.contentHtml.replacing(/<[^>]*>/, with: "\n").split(whereSeparator: \.isNewline)
            let first = runs.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
            return String(first.prefix { $0 != "&" }.prefix(40))
        }
    }

    /// Asks again until the answer is there, for `seconds` at most.
    @MainActor
    private func eventually<Answer>(_ what: String, within seconds: TimeInterval = 60, _ answer: () async throws -> Answer?) async throws -> Answer {
        let end = Date.now.addingTimeInterval(seconds)
        repeat {
            if let found = try await answer() { return found }
            try await Task.sleep(for: .milliseconds(500))
        } while Date.now < end
        return try XCTUnwrap(nil as Answer?, what)
    }

    // MARK: Leaving the Studio as it was found

    /// What the Studio followed before the test did anything.
    private var before: Set<String>?
    /// The follows this test is known to have made. Nothing else is ever deleted.
    private var mine: Set<String> = []

    /// Checks whose token it is and what it may do, and that the test's feed is free to use.
    private func begin() async throws {
        let can = try await scopes(of: nil)
        XCTAssertTrue(can.isSuperset(of: ["owner:read", "owner:draft", "owner:publish", "owner:manage"]), "\(can)")
        let there: [Subscription] = try await items("subscriptions")
        XCTAssertFalse(there.contains { $0.feedUrl == feed || $0.origin == feed }, "the Studio already follows the test's feed")
        before = Set(there.map(\.id))
    }

    /// The follow that the tap just made, claimed at once so that it is removed however the test goes on.
    @MainActor
    private func claimFollow() async throws {
        let made = try await eventually("the Studio follows it") { try await followed() }
        XCTAssertFalse(before?.contains(made.id) ?? true)
        mine.insert(made.id)
    }

    override func tearDown() async throws {
        guard let before else { return }
        let left: [Subscription] = try await items("subscriptions")
        for id in left.map(\.id) where mine.contains(id) { _ = try await call("DELETE", "subscriptions/\(id)") }
        let after = Set(try await (items("subscriptions") as [Subscription]).map(\.id))
        XCTAssertTrue(after.isDisjoint(with: mine), "the test's follows are gone from the Studio")
        XCTAssertEqual(after, before, "the Studio follows what it did before; a follow this test didn't make is left alone")
    }

    // MARK: The app

    /// A device that has never run the app, on the Studio's own page with the token form open and filled in.
    @MainActor
    private func newDevice(_ extra: [String] = [], token: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemoryLibrary", "-seedBlyg", studio.absoluteString, "-openBlyg"] + extra
        app.launchEnvironment = ["BLYG_SANDBOX_TOKEN": token ?? env["BLYG_SANDBOX_TOKEN"] ?? ""]
        app.launch()
        return app
    }

    @MainActor
    private func connect(_ app: XCUIApplication, keeping name: String? = nil, following: String = "On") {
        let start = app.buttons["startConnectButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), app.debugDescription)
        start.tap()
        if let name { keep(app, "\(name)-explainer") }
        let button = app.buttons["connectButton"]
        XCTAssertTrue(button.scrollIntoView(in: app), app.debugDescription)
        button.tap()
        let until = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "This token works until")).firstMatch
        XCTAssertTrue(until.waitForExistence(timeout: 30), "connected:\n\(app.debugDescription)")
        for (part, state) in [("feeds", "On"), ("posting", "On"), ("following", following), ("private", "Off")] {
            let row = app.descendants(matching: .any)["connected-\(part)"]
            XCTAssertTrue(row.scrollIntoView(in: app), "\(part) is listed")
            XCTAssertTrue(row.label.hasSuffix(", \(state)"), "\(part): \(row.label)")
        }
        if let name { keep(app, "\(name)-connected") }
    }

    /// From the Studio's page back to the feed, past the blyg's posts and Your blygs.
    @MainActor
    private func openFeed(_ app: XCUIApplication) {
        for _ in 0..<3 where !app.buttons["feedPicker"].exists { app.navigationBars.buttons.element(boundBy: 0).tap() }
        XCTAssertTrue(app.buttons["feedPicker"].waitForExistence(timeout: 15), app.debugDescription)
    }

    @MainActor
    private func rows(_ app: XCUIApplication) -> [String] {
        app.buttons.matching(identifier: "timelineRow").allElementsBoundByIndex.prefix(6).map(\.label)
    }

    /// Waits until the feed on screen shows what the Studio answers for it: its newest posts in the Studio's order, or
    /// that there are none. The Studio is asked each time, because it can fetch posts nobody had before while this waits.
    @MainActor
    private func showsStudios(_ name: String, _ lens: [String: String] = [:], on app: XCUIApplication) async throws {
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'feedPicker' AND label == %@", "Feed: \(name)")).firstMatch.waitForExistence(timeout: 10),
                      app.debugDescription)
        let compared = try await eventually("\(name) as the Studio has it, and not:\n\(rows(app))", within: 40) { () -> String? in
            let newest = try await newest(lens)
            if newest.isEmpty { return app.staticTexts["Nothing in \(name) yet."].exists ? "no posts, as the Studio says" : nil }
            let pairs = zip(rows(app), newest).filter { !$1.isEmpty }
            return !pairs.isEmpty && pairs.allSatisfy { $0.contains($1) } ? "the same \(pairs.count) newest posts as the Studio" : nil
        }
        XCTContext.runActivity(named: "\(name): \(compared)") { _ in }
        XCTAssertFalse(app.descendants(matching: .any)["studioFailure"].exists)
    }

    @MainActor
    private func pick(_ name: String, _ app: XCUIApplication) {
        app.buttons["feedPicker"].tap()
        XCTAssertTrue(app.collectionViews.buttons[name].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.collectionViews.buttons[name].firstMatch.tap()
    }

    /// Whether Your blygs lists the test's feed, waiting for the answer to become `expected`.
    @MainActor
    private func lists(_ app: XCUIApplication, _ expected: Bool) -> Bool {
        expected ? feedRow(app).waitForExistence(timeout: 20) : feedRow(app).waitForNonExistence(timeout: 20)
    }

    @MainActor
    private func feedRow(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'blygRow' AND label CONTAINS %@", "nasa.gov")).firstMatch
    }

    @MainActor
    private func pull(_ app: XCUIApplication) {
        let list = app.collectionViews.firstMatch
        list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).press(forDuration: 0.1, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Pulls down, and waits until the Studio has looked at everything it follows because of it.
    @MainActor
    private func pullAndStudioLooks(_ app: XCUIApplication) async throws {
        let earlier: [Subscription] = try await items("subscriptions")
        pull(app)
        let waiting = Dictionary(uniqueKeysWithValues: earlier.filter { $0.status != "paused" }.map { ($0.id, $0.lastPollAt) })
        XCTAssertFalse(waiting.isEmpty, "the Studio follows something to look at")
        _ = try await eventually("the pull had the Studio look for new posts") { () -> Bool? in
            let now: [Subscription] = try await items("subscriptions")
            return now.allSatisfy { sub in waiting[sub.id].map { $0 != sub.lastPollAt } ?? true } ? true : nil
        }
    }

    // MARK: The checks

    /// Two devices show the same feeds. One follows through the Studio, and the other has the follow and its posts, and
    /// unfollows it. Then what another device did arrives by pulling to refresh, posts and all.
    @MainActor
    func testTwoDevicesShowTheSameFeedAndAFollowAndAnUnfollowCross() async throws {
        try await begin()
        let first = newDevice()
        connect(first, keeping: "first-device")
        openFeed(first)
        try await showsStudios("Feed", on: first)
        let onFirst = rows(first)
        keep(first, "first-device-feed")
        first.terminate()

        let second = newDevice()
        connect(second)
        openFeed(second)
        try await showsStudios("Feed", on: second)
        XCTAssertEqual(rows(second), onFirst, "the same posts in the same order")
        keep(second, "second-device-feed")
        try await pullAndStudioLooks(second)
        try await showsStudios("Feed", on: second)
        for (name, lens) in [("Mentions", "mentions"), ("Saved", "shelf"), ("Background", "background"), ("Raw", "raw")] {
            pick(name, second)
            try await showsStudios(name, [lens: "true"], on: second)
        }
        let hoppers: [Hopper] = try await items("hoppers")
        if let hopper = hoppers.first {
            pick(hopper.name, second)
            try await showsStudios(hopper.name, ["hopper": hopper.id], on: second)
            keep(second, "second-device-hopper")
        } else {
            XCTContext.runActivity(named: "The Studio has no hopper to open") { _ in }
        }
        pick("Feed", second)
        try await showsStudios("Feed", on: second)

        second.buttons["blygsButton"].tap()
        second.buttons["blygsAddButton"].tap()
        let field = second.textFields["blygAddressField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(feed)
        second.buttons["confirmAddButton"].tap()
        XCTAssertTrue(second.staticTexts["studioFound"].waitForExistence(timeout: 60), "it shows what the Studio found:\n\(second.debugDescription)")
        keep(second, "second-device-found")
        let onlyAsked = try await followed()
        XCTAssertNil(onlyAsked, "asking what's there follows nothing")
        second.buttons["studioFollowButton"].tap()
        try await claimFollow()
        XCTAssertTrue(field.waitForNonExistence(timeout: 60), second.debugDescription)
        XCTAssertTrue(lists(second, true), second.debugDescription)
        second.terminate()

        let again = newDevice()
        connect(again)
        openFeed(again)
        again.buttons["blygsButton"].tap()
        XCTAssertTrue(lists(again, true), "the follow made on the other device:\n\(again.debugDescription)")
        keep(again, "first-device-has-the-follow")
        feedRow(again).tap()
        XCTAssertTrue(again.buttons.matching(identifier: "blygPostRow").firstMatch.waitForExistence(timeout: 30), "with its posts:\n\(again.debugDescription)")
        again.buttons["unfollowButton"].tap()
        again.sheets.buttons["Unfollow"].firstMatch.tap()
        XCTAssertTrue(lists(again, false), again.debugDescription)
        let dropped = try await followed()
        XCTAssertNil(dropped, "the Studio stopped following it")

        try await followAndUnfollowElsewhere(seenOn: again)
    }

    /// Another device, played by the test's own calls, follows the feed and later unfollows it. `app` is on Your blygs.
    @MainActor
    private func followAndUnfollowElsewhere(seenOn app: XCUIApplication) async throws {
        struct Made: Decodable { let id: String }
        let (status, answer) = try await call("POST", "subscriptions", body: ["url": feed, "confirm": true, "backfill": true])
        XCTAssertTrue((200...201).contains(status), "another device follows it: \(status)")
        let made = try JSONDecoder().decode(Made.self, from: answer).id
        mine.insert(made)
        let posts = try await eventually("the Studio has its posts") { () -> [String]? in
            let words = try await newest(["sub": made]).filter { !$0.isEmpty }
            return words.isEmpty ? nil : words
        }
        XCTAssertFalse(feedRow(app).exists, "the app hasn't asked yet")
        pull(app)
        XCTAssertTrue(lists(app, true), "what another device followed arrives:\n\(app.debugDescription)")
        feedRow(app).tap()
        let onItsPage = app.buttons.matching(NSPredicate(format: "identifier == 'blygPostRow' AND label CONTAINS %@", posts[0])).firstMatch
        XCTAssertTrue(onItsPage.waitForExistence(timeout: 30), "its page has \(posts[0]):\n\(app.debugDescription)")
        openFeed(app)
        try await pullAndStudioLooks(app)
        try await showsStudios("Feed", on: app)
        let inTheFeed = app.buttons.matching(NSPredicate(format: "identifier == 'timelineRow' AND label CONTAINS %@", posts[0])).firstMatch
        XCTAssertTrue(inTheFeed.scrollIntoView(in: app), "the feed has \(posts[0]):\n\(app.debugDescription)")
        keep(app, "followed-elsewhere")

        app.buttons["blygsButton"].tap()
        let (gone, _) = try await call("DELETE", "subscriptions/\(made)")
        XCTAssertTrue((200...204).contains(gone), "another device unfollows it: \(gone)")
        XCTAssertTrue(feedRow(app).exists, "the app hasn't asked yet")
        pull(app)
        XCTAssertTrue(lists(app, false), "what another device unfollowed goes:\n\(app.debugDescription)")
        openFeed(app)
        XCTAssertTrue(inTheFeed.waitForNonExistence(timeout: 10), "and its posts with it:\n\(app.debugDescription)")
        keep(app, "unfollowed-elsewhere")
    }

    /// A device that followed a feed by itself: once its Studio is connected, the follow is offered, moved, and only then
    /// dropped from the device.
    @MainActor
    func testADevicesOwnFollowMovesToTheStudio() async throws {
        try await begin()
        let app = newDevice(["-seedFeed", feed])
        connect(app)
        openFeed(app)
        let banner = app.buttons["migrationBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30), app.debugDescription)
        let offered = try await followed()
        XCTAssertNil(offered, "offering moves nothing")
        banner.tap()
        XCTAssertTrue(app.buttons["migrationMove"].waitForExistence(timeout: 10), app.debugDescription)
        keep(app, "own-follow-offered")
        app.buttons["migrationMove"].tap()
        try await claimFollow()
        XCTAssertTrue(app.buttons["migrationDone"].waitForExistence(timeout: 60), app.debugDescription)
        keep(app, "own-follow-moved")
        app.buttons["migrationDone"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10))
    }

    /// With a token that lacks owner:manage the feed reads as before, and following names the missing box. Needs one,
    /// in BLYG_SANDBOX_TOKEN_NOMANAGE.
    @MainActor
    func testATokenWithoutManageReadsTheFeedAndNamesTheMissingBox() async throws {
        let weaker = env["BLYG_SANDBOX_TOKEN_NOMANAGE"] ?? ""
        try XCTSkipIf(weaker.isEmpty, "needs a second token, without owner:manage")
        try await begin()
        let can = try await scopes(of: weaker)
        XCTAssertTrue(can.contains("owner:read") && !can.contains("owner:manage"), "\(can)")
        let app = newDevice(token: weaker)
        connect(app, following: "Off")
        openFeed(app)
        try await showsStudios("Feed", on: app)
        app.buttons["blygsButton"].tap()
        app.buttons["blygsAddButton"].tap()
        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(feed)
        app.buttons["confirmAddButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["manageMissing"].waitForExistence(timeout: 30), app.debugDescription)
        keep(app, "follow-without-the-manage-box")
        let after = try await followed()
        XCTAssertNil(after)
    }
}
