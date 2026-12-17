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
}
