import XCTest

/// The ways out of a post page, tapped. Offline, on the app's DEBUG fixtures.
final class LinkUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// A TestFlight report (2026-12-01): "Open in Safari" and the post's own address under it stayed in the app,
    /// which opened the same post again.
    @MainActor
    func testOpenInSafariAndThePostsOwnAddressLeaveTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example",
                               "-openPost", "3t3t3t3t3t3t3t3t3t3t3t3t3t"]
        app.launch()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")

        let more = app.buttons["postMoreMenu"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), "the post should open")
        more.tap()
        let open = app.buttons["Open in Safari"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "Open in Safari should open Safari")

        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        let address = app.webViews.links.matching(NSPredicate(format: "label CONTAINS %@", "sample.example/t/")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 20), "the post's address is under it:\n\(app.debugDescription)")
        for _ in 1...5 where !address.isHittable { app.webViews.firstMatch.swipeUp() }
        address.tap()
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "the post's own address should open Safari")
    }

    /// A TestFlight report (2026-12-01): "Replying to" opened the answered post's data as raw text. It goes to the
    /// post's page, so a post on a blyg you follow opens here, as other links to followed posts do.
    @MainActor
    func testReplyingToAFollowedPostOpensItInTheApp() throws {
        let app = XCUIApplication()
        // -seedFeed follows any second address, a blyg too.
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://elsewhere.example/blyg/",
                               "-seedFeed", "https://replies.example/", "-openPost", "8r8r8r8r8r8r8r8r8r8r8r8r8r"]
        app.launch()

        let target = app.webViews.links["Elsewhere Journal"]
        XCTAssertTrue(target.waitForExistence(timeout: 30), "the reply says what it answers:\n\(app.debugDescription)")
        target.tap()
        XCTAssertTrue(app.navigationBars["Elsewhere Journal"].waitForExistence(timeout: 10),
                      "the answered post opens here:\n\(app.debugDescription)")
        let text = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "a feed you can trust")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), "with its own words:\n\(app.debugDescription)")
    }

    /// A reply listed under a post opens in the app, by its own row, as a post page of its own blyg. (BLI-18's
    /// reply-threads: "open any reply with Reply".) Offline, on the DEBUG fixtures.
    @MainActor
    func testAResponsesRowOpensTheReplyInTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://elsewhere.example/blyg/",
                               "-seedFeed", "https://replies.example/", "-openPost", "7e7e7e7e7e7e7e7e7e7e7e7e7e"]
        app.launch()

        let row = app.webViews.links.matching(NSPredicate(format: "label CONTAINS %@", "And you can see where it ends.")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the reply is listed under the post:\n\(app.debugDescription)")
        row.tap()
        XCTAssertTrue(app.navigationBars["Reply Notes"].waitForExistence(timeout: 10), "the reply opens here:\n\(app.debugDescription)")
        let text = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Replying to")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), "as a reply, saying what it answers:\n\(app.debugDescription)")
    }
}
