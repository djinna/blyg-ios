import XCTest

/// Links in a feed row's text: styled, but the row is still one tap that opens the post (the captain's link_taps
/// answer, "row"). Offline, on the app's DEBUG fixtures.
final class FeedLinkUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example",
                               "-feedNow", "2026-11-20T12:00:00Z"] + extra
        app.launch()
        return app
    }

    /// Tapping the words of a link inside a row opens the post in the app, not Safari.
    @MainActor
    func testTappingALinkInAFeedRowOpensThePost() throws {
        let app = launch()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Reading about print on demand")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "the row is in the feed:\n\(app.debugDescription)")
        // "print on demand" is the row's first line, after "Reading about ".
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        XCTAssertTrue(app.buttons["postMoreMenu"].waitForExistence(timeout: 15), "the post should open:\n\(app.debugDescription)")
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.mobilesafari").state == .runningForeground,
                       "a link in a row should not leave the app")
    }

    /// The row's links at the largest text size, scrolled to the thread's last lines, kept as a picture.
    @MainActor
    func testLinksAtTheLargestTextSize() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example",
                               "-feedNow", "2026-11-20T12:00:00Z",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Blyglet"].waitForExistence(timeout: 30))
        for _ in 1...2 { app.swipeUp() }
        sleep(1)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "largest-text-links"
        shot.lifetime = .keepAlways
        add(shot)
    }
}
