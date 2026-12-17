import XCTest

/// A thread and the five posts published with it are one row in the main feed, whose line says so (spec §13.7).
/// Offline, on the app's DEBUG fixtures: a burst Studio 0.80.0 published on the sandbox blyg.
/// Intent: the task's "Blyglet's main feed shows one publication as one row".
final class BurstUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://burst.example/",
                               "-feedNow", "2026-12-17T19:00:00Z", "-appearance", "system"] + extra
        // The first value of a flag wins, so a test's own theme goes before the default.
        app.launchArguments += extra.contains("-colorTheme") ? [] : ["-colorTheme", "pencilBlue"]
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, as name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    private func check(_ extra: [String], keepingAs name: String) {
        let app = launch(extra)
        let thread = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Burst fixture thread")).firstMatch
        XCTAssertTrue(thread.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(thread.label.contains("Quotes 5 posts · 5 published with it"), thread.label)
        // The five spans are folded into it: none has a row of its own.
        for span in ["First span", "Second span", "Third span", "Fourth span", "Fifth span"] {
            XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", span)).firstMatch.exists, span)
        }
        // At the largest text the row is taller than the screen: keep the picture where its last line is in view.
        for _ in 1...4 where thread.frame.maxY > app.frame.maxY { app.swipeUp(velocity: .slow) }
        keep(app, as: name)
    }

    @MainActor func testABurstIsOneRow() { check([], keepingAs: "burst-light") }
    @MainActor func testABurstIsOneRowInTheDarkTheme() { check(["-colorTheme", "ink"], keepingAs: "burst-dark") }
    @MainActor func testABurstIsOneRowAtTheLargestText() {
        check(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], keepingAs: "burst-largest-text")
    }

    private static let spans = ["First span of the burst.", "Second span of the burst.", "Third span of the burst.",
                                "Fourth span of the burst.", "Fifth span of the burst."]

    /// Folding hides nothing: the thread's own page still reads all five posts it quotes.
    @MainActor func testTheFoldedPostsAreReadableInsideTheThread() {
        let app = launch(["-openPost", "7t1h6x2y4xeqtsnyqz90cv4de6"])
        let page = app.descendants(matching: .any).matching(identifier: "postWebView").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30), "the thread's page opened:\n\(app.debugDescription)")
        for span in Self.spans {
            let words = page.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", span)).firstMatch
            XCTAssertTrue(words.waitForExistence(timeout: 30), "\(span) is on the thread's page:\n\(app.debugDescription)")
        }
        keep(app, as: "burst-thread-page")
    }

    /// ...and the blyg's own page still lists every post, the thread and all five folded ones.
    @MainActor func testTheFoldedPostsHaveTheirOwnRowsOnTheBlygPage() {
        let app = launch(["-openBlygPosts"])
        let rows = app.buttons.matching(identifier: "blygPostRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the blyg's posts opened:\n\(app.debugDescription)")
        XCTAssertEqual(app.buttons.matching(identifier: "timelineRow").count, 0, "this is the blyg's page, not the feed")
        for span in Self.spans {
            let row = rows.matching(NSPredicate(format: "label CONTAINS %@", span)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 30), "\(span) has a row on the blyg's page:\n\(app.debugDescription)")
        }
        XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS %@", "Burst fixture thread")).firstMatch.exists)
        keep(app, as: "burst-blyg-page")
    }
}
