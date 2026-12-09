import XCTest

/// Links in a feed row's text are styled, but the row is still one tap that opens the post, wherever the tap lands.
/// Offline, on the app's DEBUG fixtures.
final class FeedLinkUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = [], seed: String = "sample.example") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", seed, "-feedNow", "2026-11-20T12:00:00Z"] + extra
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, as name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Tapping the words of a link inside a row opens that post in the app, not Safari. The sample blyg's second
    /// post, "Reading about print on demand again", has the link as its first line.
    @MainActor
    func testTappingALinkInAFeedRowOpensThatPost() throws {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Reading about print on demand")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the row is in the feed:\n\(app.debugDescription)")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        let words = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Margins matter more than fonts")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), "that post's page should open:\n\(app.debugDescription)")
        XCTAssertNotEqual(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").state, .runningForeground,
                          "a link in a row should not leave the app")
    }

    /// The thread's links at the largest text size, kept as a picture.
    @MainActor
    func testLinksAtTheLargestTextSize() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Elsewhere someone")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 30), "the thread row is in the feed:\n\(app.debugDescription)")
        app.swipeUp()
        sleep(1)
        keep(app, as: "largest-text-thread-links")
        // The row is taller than the screen at this size: scroll on to its last line, where the third link is.
        app.swipeUp()
        sleep(1)
        keep(app, as: "largest-text-thread-links-end")
    }

    /// Other looks and color themes, kept as pictures: each takes its own link color. System with Pencil blue takes
    /// iOS's link color, a different code path from the themed ones.
    @MainActor
    func testLinksInOtherLooksAndPalettes() throws {
        for (look, palette) in [("system", "pencilBlue"), ("studio", "moss"), ("plexSans", "pigletPink"), ("geist", "ink")] {
            let app = launch(["-appearance", look, "-colorTheme", palette])
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Elsewhere someone")).firstMatch
                .waitForExistence(timeout: 30), "the thread row is in the feed:\n\(app.debugDescription)")
            keep(app, as: "links-\(look)-\(palette)")
            app.terminate()
        }
    }

    /// A plain feed's rows stay as they were: no styling, and a tap leaves the app for the entry's page.
    @MainActor
    func testAPlainFeedRowIsUnchanged() throws {
        let app = launch(seed: "https://feeds.example/feed.xml")
        let row = app.buttons.matching(identifier: "timelineRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "newest first")
        XCTAssertTrue(row.label.contains("Notes on pressing flowers"), row.label)
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the feed entry is in the feed:\n\(app.debugDescription)")
        keep(app, as: "plain-feed-row")
        row.tap()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "a plain feed's entry opens outside the app")
    }
}
