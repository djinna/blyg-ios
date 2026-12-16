import XCTest

/// A main-feed row keeps a post's italics, bold, strikethrough, inline code and quoted passages. How they look is
/// only visible, so these keep pictures of the fixture blyg's styled posts. Offline, on the app's DEBUG fixtures.
/// Intent: the task's "Blyglet's main feed rows keep a post's inline markdown styling".
final class FeedStyleUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://styles.example/",
                               "-feedNow", "2026-11-20T12:00:00Z"] + extra
        // The default look unless a test picks one: another test on the same simulator may have saved its own.
        if !extra.contains("-appearance") { app.launchArguments += ["-appearance", "system", "-colorTheme", "pencilBlue"] }
        app.launch()
        return app
    }

    private func row(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func keep(_ app: XCUIApplication, as name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testStyledRowsKeepTheirWordsAndOpenThePost() throws {
        let app = launch()
        XCTAssertTrue(row(app, containing: "Cross-posted from the sandbox").waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertTrue(row(app, containing: "insects").label.contains("Quotes a post"))
        XCTAssertFalse(row(app, containing: "insects").label.contains("Someone else"))
        keep(app, as: "styled-feed")
        // A row with a quoted passage is still one tap that opens the post, wherever the tap lands.
        row(app, containing: "simple open standard").tap()
        let words = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "On harnesses")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), app.debugDescription)
    }

    /// The blocks of a quoted row share the row's one line limit: a long quoted post's row is no taller than a long
    /// plain one's, give or take the gaps between blocks and the closing ellipsis.
    @MainActor
    func testALongQuotedRowKeepsTheRowsLineLimit() throws {
        let app = launch()
        let quoted = row(app, containing: "A long quoted one")
        let plain = row(app, containing: "A long plain one")
        XCTAssertTrue(row(app, containing: "Cross-posted").waitForExistence(timeout: 30), app.debugDescription)
        for _ in 1...4 where !(plain.exists && plain.isHittable) { app.swipeUp() }
        XCTAssertTrue(quoted.exists && plain.exists, app.debugDescription)
        keep(app, as: "long-rows")
        XCTAssertLessThan(quoted.frame.height, plain.frame.height + 50)
    }

    @MainActor
    func testStyledRowsInOtherLooks() throws {
        for (look, palette) in [("studio", "moss"), ("plexSans", "pigletPink"), ("geist", "ink")] {
            let app = launch(["-appearance", look, "-colorTheme", palette])
            XCTAssertTrue(row(app, containing: "simple open standard").waitForExistence(timeout: 30), app.debugDescription)
            keep(app, as: "styled-feed-\(look)-\(palette)")
            app.terminate()
        }
    }

    @MainActor
    func testStyledRowsAtTheLargestTextSize() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(row(app, containing: "Cross-posted").waitForExistence(timeout: 30), app.debugDescription)
        for page in 1...4 {
            keep(app, as: "styled-feed-largest-\(page)")
            app.swipeUp()
            sleep(1)
        }
    }
}
