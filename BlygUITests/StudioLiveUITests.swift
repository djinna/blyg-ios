import XCTest

/// The app against a real Studio over https: connecting, its feed, and follows that cross from one device to another.
/// Opt-in, because it follows and unfollows one public feed there: the test process needs BLYG_LIVE_CHECK=feeds and
/// BLYG_SANDBOX_TOKEN, a token made by that Studio with owner:manage (xcodebuild passes TEST_RUNNER_-prefixed variables
/// through). BLYG_LIVE_STUDIO names a Studio other than the sandbox, for a rehearsal on one run locally.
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

    private struct Subscription: Decodable { let id: String; let kind: String; let origin: String?; let feedUrl: String?; let title: String? }
    private struct Capabilities: Decodable { let scopes: [String]; let operations: [String] }

    private func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> (Int, Data) {
        var request = URLRequest(url: studio.appending(path: "api/\(path)"), timeoutInterval: 60)
        request.httpMethod = method
        request.setValue("Bearer \(env["BLYG_SANDBOX_TOKEN"] ?? "")", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// The Studio's own answer to whether it follows the test's feed.
    private func followed() async throws -> Subscription? {
        struct List: Decodable { let items: [Subscription] }
        let (status, data) = try await call("GET", "subscriptions")
        XCTAssertEqual(status, 200)
        return try JSONDecoder().decode(List.self, from: data).items.first { $0.feedUrl == feed || $0.origin == feed }
    }

    /// Set once the Studio is known not to follow the test's feed, so any follow found afterwards is this test's own.
    private var began = false

    /// Leaves the Studio as it was found, however the test ended.
    override func tearDown() async throws {
        guard began else { return }
        if let left = try await followed() { _ = try await call("DELETE", "subscriptions/\(left.id)") }
        let after = try await followed()
        XCTAssertNil(after, "the test's follow is gone from the Studio")
    }

    /// Checks whose token it is, what it may do, and that the test's feed is free to use.
    private func begin() async throws {
        let (status, data) = try await call("GET", "capabilities")
        XCTAssertEqual(status, 200, "the Studio at \(studio.host() ?? "") takes this token")
        let scopes = try JSONDecoder().decode(Capabilities.self, from: data).scopes
        XCTAssertTrue(Set(["owner:read", "owner:draft", "owner:publish", "owner:manage"]).isSubset(of: scopes), "\(scopes)")
        let before = try await followed()
        XCTAssertNil(before, "the Studio already follows the test's feed")
        began = true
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
        let row = app.buttons.matching(identifier: "timelineRow")
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 30), "the Studio's feed has posts:\n\(app.debugDescription)")
        return row.allElementsBoundByIndex.prefix(6).map(\.label)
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

    // MARK: The checks

    /// Two devices show the same feed. One follows through Studio, and the other has the follow and its posts, and
    /// unfollows it. Then what another device did arrives by pulling to refresh.
    @MainActor
    func testTwoDevicesShowTheSameFeedAndAFollowAndAnUnfollowCross() async throws {
        try await begin()
        let first = newDevice()
        connect(first, keeping: "first-device")
        openFeed(first)
        let onFirst = rows(first)
        keep(first, "first-device-feed")
        first.terminate()

        let second = newDevice()
        connect(second)
        openFeed(second)
        XCTAssertEqual(rows(second), onFirst, "the same posts in the same order")
        keep(second, "second-device-feed")
        pull(second)
        XCTAssertEqual(rows(second), onFirst, "and after asking the Studio to look for new ones")
        XCTAssertFalse(second.descendants(matching: .any)["studioFailure"].exists)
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
        XCTAssertTrue(lists(second, true), second.debugDescription)
        let confirmed = try await followed()
        XCTAssertNotNil(confirmed, "the Studio follows it")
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

        let (status, _) = try await call("POST", "subscriptions", body: ["url": feed, "confirm": true, "backfill": false])
        XCTAssertTrue((200...201).contains(status), "another device follows it: \(status)")
        pull(again)
        XCTAssertTrue(lists(again, true), "what another device followed arrives:\n\(again.debugDescription)")
        let there = try await followed()
        _ = try await call("DELETE", "subscriptions/\(try XCTUnwrap(there).id)")
        pull(again)
        XCTAssertTrue(lists(again, false), "and what it unfollowed goes:\n\(again.debugDescription)")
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
        XCTAssertTrue(app.buttons["migrationDone"].waitForExistence(timeout: 60), app.debugDescription)
        let moved = try await followed()
        XCTAssertNotNil(moved, "the Studio follows it now")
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
        let app = newDevice(token: weaker)
        connect(app, following: "Off")
        openFeed(app)
        XCTAssertFalse(rows(app).isEmpty)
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
