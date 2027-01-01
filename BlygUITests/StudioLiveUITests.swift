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
    /// The local Studio has a post in each of its feeds, and a hopper. The sandbox may have empty ones, which this run then
    /// can't compare by their posts.
    private var isRehearsal: Bool { studio.host() == "studio.localtest.me" }
    /// NASA's public feed at an address no one else would follow: a Studio keeps feeds apart by their whole address.
    private let feed = "https://www.nasa.gov/feed/?blyglet=\(UUID().uuidString.prefix(8).lowercased())"

    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(env["BLYG_LIVE_CHECK"] == "feeds" && env["BLYG_SANDBOX_TOKEN"]?.isEmpty == false, "opt-in: follows a feed on a real Studio")
        XCTAssertTrue(studio.scheme == "https" && ["blyg-sandbox.exe.xyz", "studio.localtest.me"].contains(studio.host()), "only the sandbox or a local Studio")
    }

    // MARK: The other device, as the Studio sees one: the same calls, made from the test

    private struct Subscription: Decodable { let id, status: String; let origin, feedUrl, lastPollAt: String? }
    private struct Hopper: Decodable { let id, name: String }
    private struct Page<Item: Decodable>: Decodable {
        struct Next: Decodable { let nextCursor: String? }
        let items: [Item]
        let page: Next?
    }
    private struct Refused: Error { let path: String, status: Int }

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

    private func page<Item: Decodable>(_ path: String, query: [String: String]) async throws -> Page<Item> {
        let (status, data) = try await call("GET", path, query: query)
        guard status == 200 else { throw Refused(path: path, status: status) }
        return try JSONDecoder().decode(Page<Item>.self, from: data)
    }

    /// A whole list, through all its pages.
    private func all<Item: Decodable>(_ path: String) async throws -> [Item] {
        var found: [Item] = [], cursor: String?
        repeat {
            let next: Page<Item> = try await page(path, query: cursor.map { ["cursor": $0] } ?? [:])
            found += next.items
            cursor = next.page?.nextCursor
        } while cursor != nil
        return found
    }

    private func scopes(of token: String?) async throws -> Set<String> {
        struct Capabilities: Decodable { let scopes: Set<String> }
        let (status, data) = try await call("GET", "capabilities", token: token)
        XCTAssertEqual(status, 200, "the Studio at \(studio.host() ?? "") takes this token")
        return try JSONDecoder().decode(Capabilities.self, from: data).scopes
    }

    /// The Studio's own answer to whether it follows the test's feed.
    private func followed() async throws -> Subscription? {
        let list: [Subscription] = try await all("subscriptions")
        return list.first { $0.feedUrl == feed || $0.origin == feed }
    }

    /// The newest posts of one of the Studio's feeds, in the order the Studio itself answers, named as `-namedRows` has the
    /// app name its rows.
    private func newest(_ count: Int, _ lens: [String: String] = [:]) async throws -> [String] {
        struct Entry: Decodable {
            struct Imported: Decodable { let subscriptionId, remoteId: String }
            struct Own: Decodable { let id: String }
            let imported: Imported?, own: Own?
        }
        let first: Page<Entry> = try await page("reading", query: lens)
        return first.items.prefix(count).map { entry in
            entry.imported.map { "\($0.subscriptionId)/\($0.remoteId)" } ?? "~own/\(entry.own?.id ?? "")"
        }
    }

    /// Asks again until the answer is there, for `seconds` at most.
    @MainActor
    private func eventually<Answer>(_ what: @autoclosure () -> String, within seconds: TimeInterval = 60, _ answer: () async throws -> Answer?) async throws -> Answer {
        let end = Date.now.addingTimeInterval(seconds)
        repeat {
            if let found = try await answer() { return found }
            try await Task.sleep(for: .milliseconds(500))
        } while Date.now < end
        return try XCTUnwrap(nil as Answer?, what())
    }

    // MARK: Leaving the Studio as it was found

    /// What the Studio followed before the test did anything.
    private var before: Set<String>?
    /// The follows the Studio answered this test's own calls that it made.
    private var madeHere: Set<String> = []
    /// Where the app writes the same for its own (`-followReceipts`).
    private let receipts = FileManager.default.temporaryDirectory.appending(path: "follows-\(UUID().uuidString)")

    private func madeByTheApp() -> [String] {
        ((try? String(contentsOf: receipts, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Whether this test made the follow, by the Studio's answer to it. No other is ever deleted, whatever its address.
    private func isOurs(_ id: String) -> Bool { before?.contains(id) == false && (madeHere.contains(id) || madeByTheApp().contains(id)) }

    /// Checks whose token it is and what it may do, and that Your blygs can only show NASA for the test's own follow.
    private func begin() async throws {
        let can = try await scopes(of: nil)
        XCTAssertTrue(can.isSuperset(of: ["owner:read", "owner:draft", "owner:publish", "owner:manage"]), "\(can)")
        let there: [Subscription] = try await all("subscriptions")
        XCTAssertFalse(there.contains { $0.feedUrl?.contains("nasa.gov") == true }, "the Studio already follows a feed of NASA's")
        before = Set(there.map(\.id))
        try Data().write(to: receipts)
    }

    private struct NotOurs: Error { let id: String }

    private func remove(_ id: String) async throws {
        guard isOurs(id) else { throw NotOurs(id: id) }
        let (status, _) = try await call("DELETE", "subscriptions/\(id)")
        guard (200...204).contains(status) || status == 404 else { throw Refused(path: "DELETE subscriptions/\(id)", status: status) }
    }

    override func tearDown() async throws {
        guard let before else { return }
        var after: Set<String>?, problem: any Error = Refused(path: "", status: 0)
        for attempt in 0..<5 where after == nil {
            do {
                if attempt > 0 { try await Task.sleep(for: .seconds(2)) }
                for id in try await list() where isOurs(id) { try await remove(id) }
                after = try await list()
            } catch { problem = error }
        }
        guard let after else { return uncleaned("the test's own follow may still be there, at \(feed): \(problem)") }
        let unknown = after.subtracting(before).sorted(), gone = before.subtracting(after).sorted()
        if !unknown.isEmpty { uncleaned("left alone, since no answer said this test made them: \(unknown) (it followed \(feed))") }
        if !gone.isEmpty { uncleaned("followed before the test and gone now: \(gone)") }
    }

    private func list() async throws -> Set<String> { Set(try await (all("subscriptions") as [Subscription]).map(\.id)) }

    /// Printed as well as failed: XCTest drops a failure that comes after a test's first, and a hop to the main actor for an
    /// activity never returns by then.
    private func uncleaned(_ problem: String) {
        print("The Studio isn't as it was found: \(problem)")
        XCTFail(problem)
    }

    // MARK: The app

    /// A device that has never run the app, on the Studio's own page with the token form open and filled in.
    @MainActor
    private func newDevice(_ extra: [String] = [], token: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemoryLibrary", "-seedBlyg", studio.absoluteString, "-openBlyg", "-namedRows", "-followReceipts", receipts.path(percentEncoded: false)] + extra
        app.launchEnvironment = ["BLYG_SANDBOX_TOKEN": token ?? env["BLYG_SANDBOX_TOKEN"] ?? ""]
        app.launch()
        return app
    }

    @MainActor
    private func connect(_ app: XCUIApplication, keeping name: String? = nil, following: String = "On") {
        let start = app.buttons["startConnectButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), app.debugDescription)
        start.tap()
        app.useToken()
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

    /// The first `count` posts of the feed on screen from its top down, or all of them when it ends before that, by the names
    /// `-namedRows` gives them. Leaves the feed at its top.
    @MainActor
    private func top(_ count: Int, _ app: XCUIApplication) throws -> [String] {
        let list = app.collectionViews.firstMatch
        var posts: [String] = []
        for drags in 0..<10 {
            for row in try rows(in: list) where !posts.contains(row.name) { posts.append(row.name) }
            let ended = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "That's everything your Studio has in")).firstMatch.exists
            if posts.isEmpty || posts.count >= count || ended {
                if drags > 0 { try backToTop(list, first: posts[0]) }
                return Array(posts.prefix(count))
            }
            // Slow, and held at the end, so that the list doesn't run on past a post.
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        return posts
    }

    /// A tap on the status bar, which never pulls to refresh as a drag down can. The list has to stop before it's tapped again.
    @MainActor
    private func backToTop(_ list: XCUIElement, first: String) throws {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").statusBars.firstMatch.tap()
        var last: CGFloat?
        for _ in 0..<40 {
            let now = try rows(in: list).first { $0.name == first }?.top
            if now != nil && now == last { return }
            last = now
            RunLoop.current.run(until: .now + 0.2)
        }
        XCTFail("the feed didn't go back to its top")
    }

    @MainActor
    private func rows(in list: XCUIElement) throws -> [(name: String, top: CGFloat)] {
        var rows: [(name: String, top: CGFloat)] = [], left: [any XCUIElementSnapshot] = [try list.snapshot()]
        while let next = left.popLast() {
            if next.identifier.hasPrefix("timelineRow ") { rows.append((String(next.identifier.dropFirst("timelineRow ".count)), next.frame.minY)) }
            left += next.children
        }
        return rows.sorted { $0.top < $1.top }
    }

    /// Waits until the feed on screen shows what the Studio answers for it: its six newest posts in the Studio's order, or
    /// every post when it has fewer. The Studio is asked each time, because it can fetch posts nobody had before meanwhile.
    @MainActor @discardableResult
    private func showsStudios(_ name: String, _ lens: [String: String] = [:], on app: XCUIApplication) async throws -> [String] {
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'feedPicker' AND label == %@", "Feed: \(name)")).firstMatch.waitForExistence(timeout: 10),
                      app.debugDescription)
        var shown: [String] = [], studios: [String] = []
        let posts = try await eventually("\(name) is \(studios) on the Studio, and here \(shown):\n\(app.debugDescription)", within: 40) { () -> [String]? in
            studios = try await newest(6, lens)
            shown = try top(6, app)
            return shown == studios && (!studios.isEmpty || app.staticTexts["Nothing in \(name) yet."].exists) ? shown : nil
        }
        XCTAssertFalse(posts.isEmpty && isRehearsal, "the local Studio has a post in \(name) to compare")
        XCTContext.runActivity(named: "\(name): \(posts.isEmpty ? "no posts, as the Studio says" : "the same \(posts.count) newest posts as the Studio")") { _ in }
        XCTAssertFalse(app.descendants(matching: .any)["studioFailure"].exists)
        return posts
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

    /// Pulls down, and waits until the Studio has looked again at everything it follows because of it.
    @MainActor
    private func pullAndStudioLooks(_ app: XCUIApplication) async throws {
        let earlier: [Subscription] = try await all("subscriptions").filter { $0.status != "paused" }
        XCTAssertFalse(earlier.isEmpty, "the Studio follows something to look at")
        pull(app)
        var waiting = earlier.map(\.id)
        _ = try await eventually("the pull had the Studio look again at all \(earlier.count) of its follows, and not at \(waiting)") { () -> Bool? in
            let now = Dictionary(uniqueKeysWithValues: try await (all("subscriptions") as [Subscription]).map { ($0.id, $0.lastPollAt ?? "") })
            waiting = earlier.filter { now[$0.id, default: ""] <= $0.lastPollAt ?? "" }.map(\.id)
            return waiting.isEmpty ? true : nil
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
        let onFirst = try await showsStudios("Feed", on: first)
        keep(first, "first-device-feed")
        first.terminate()

        let second = newDevice()
        connect(second)
        openFeed(second)
        let onSecond = try await showsStudios("Feed", on: second)
        XCTAssertEqual(onSecond, onFirst, "the same posts in the same order")
        keep(second, "second-device-feed")
        try await pullAndStudioLooks(second)
        try await showsStudios("Feed", on: second)
        for (name, lens) in [("Mentions", "mentions"), ("Saved", "shelf"), ("Background", "background"), ("Raw", "raw")] {
            pick(name, second)
            try await showsStudios(name, [lens: "true"], on: second)
        }
        let hoppers: [Hopper] = try await all("hoppers")
        if let hopper = hoppers.first {
            pick(hopper.name, second)
            try await showsStudios(hopper.name, ["hopper": hopper.id], on: second)
            keep(second, "second-device-hopper")
        } else {
            XCTAssertFalse(isRehearsal, "the local Studio has a hopper to open")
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
        XCTAssertTrue(field.waitForNonExistence(timeout: 60), second.debugDescription)
        let made = try await madeAndFollowed()
        XCTAssertTrue(lists(second, true), second.debugDescription)
        second.terminate()

        let again = newDevice()
        connect(again)
        openFeed(again)
        again.buttons["blygsButton"].tap()
        XCTAssertTrue(lists(again, true), "the follow made on the other device:\n\(again.debugDescription)")
        keep(again, "first-device-has-the-follow")
        feedRow(again).tap()
        XCTAssertTrue(again.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "blygPostRow \(made)/")).firstMatch.waitForExistence(timeout: 30),
                      "with its posts:\n\(again.debugDescription)")
        XCTAssertTrue(isOurs(made), "the follow whose page this is")
        again.buttons["unfollowButton"].tap()
        again.sheets.buttons["Unfollow"].firstMatch.tap()
        XCTAssertTrue(lists(again, false), again.debugDescription)
        let dropped = try await followed()
        XCTAssertNil(dropped, "the Studio stopped following it")

        try await followAndUnfollowElsewhere(seenOn: again)
    }

    /// The follow the app has just been told was made, once the Studio is seen to have it at the test's address.
    private func madeAndFollowed() async throws -> String {
        let made = try XCTUnwrap(madeByTheApp().last, "the Studio told the app it made the follow")
        let there = try await followed()
        XCTAssertEqual(there?.id, made, "the Studio follows what was added")
        return made
    }

    /// Another device, played by the test's own calls, follows the feed and later unfollows it. `app` is on Your blygs.
    @MainActor
    private func followAndUnfollowElsewhere(seenOn app: XCUIApplication) async throws {
        struct Made: Decodable { let id: String }
        let (status, answer) = try await call("POST", "subscriptions", body: ["url": feed, "confirm": true, "backfill": true])
        XCTAssertEqual(status, 201, "another device follows it")
        let made = try JSONDecoder().decode(Made.self, from: answer).id
        madeHere.insert(made)
        let post = try await eventually("the Studio has its posts") { try await newest(1, ["sub": made]).first }
        XCTAssertFalse(feedRow(app).exists, "the app hasn't asked yet")
        pull(app)
        XCTAssertTrue(lists(app, true), "what another device followed arrives:\n\(app.debugDescription)")
        feedRow(app).tap()
        XCTAssertTrue(app.buttons["blygPostRow \(post)"].waitForExistence(timeout: 30), "its page has \(post):\n\(app.debugDescription)")
        openFeed(app)
        try await pullAndStudioLooks(app)
        try await showsStudios("Feed", on: app)
        let inTheFeed = app.buttons["timelineRow \(post)"]
        XCTAssertTrue(inTheFeed.scrollIntoView(in: app), "the feed has \(post):\n\(app.debugDescription)")
        keep(app, "followed-elsewhere")

        app.buttons["blygsButton"].tap()
        try await remove(made) // another device unfollows it
        XCTAssertTrue(feedRow(app).exists, "the app hasn't asked yet")
        pull(app)
        XCTAssertTrue(lists(app, false), "what another device unfollowed goes:\n\(app.debugDescription)")
        openFeed(app)
        XCTAssertTrue(inTheFeed.waitForNonExistence(timeout: 10), "and its posts with it:\n\(app.debugDescription)")
        keep(app, "unfollowed-elsewhere")
    }

    /// A device that followed a feed by itself: once its Studio is connected, the follow is offered and added there. The device
    /// keeps its own list, and is back to it when the Studio is disconnected.
    @MainActor
    func testADevicesOwnFollowIsAddedToTheStudioAndStaysOnTheDevice() async throws {
        try await begin()
        let app = newDevice(["-seedFeed", feed])
        connect(app)
        openFeed(app)
        let banner = app.buttons["offerBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 30), app.debugDescription)
        let offered = try await followed()
        XCTAssertNil(offered, "offering adds nothing")
        banner.tap()
        XCTAssertTrue(app.buttons["offerAdd"].waitForExistence(timeout: 10), app.debugDescription)
        keep(app, "own-follow-offered")
        app.buttons["offerAdd"].tap()
        XCTAssertTrue(app.buttons["offerDone"].waitForExistence(timeout: 60), app.debugDescription)
        let made = try await madeAndFollowed()
        keep(app, "own-follow-added")
        app.buttons["offerDone"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10))

        try await remove(made) // unfollowed on another device, it's on no list but the phone's own
        app.buttons["blygsButton"].tap()
        pull(app)
        XCTAssertTrue(lists(app, false), "the Studio's list is the one in use:\n\(app.debugDescription)")
        app.buttons["connectedBlyg"].firstMatch.tap()
        let disconnect = app.buttons["disconnectButton"]
        XCTAssertTrue(disconnect.scrollIntoView(in: app), app.debugDescription)
        disconnect.tap()
        app.buttons["disconnectPlain"].firstMatch.tap()
        XCTAssertTrue(app.buttons["startConnectButton"].waitForExistence(timeout: 10), app.debugDescription)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(lists(app, true), "disconnected, the phone is back to its own list:\n\(app.debugDescription)")
        keep(app, "own-follow-back")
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
