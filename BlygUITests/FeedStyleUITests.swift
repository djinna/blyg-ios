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
        XCTAssertTrue(row(app, containing: "margins essay").exists)
        XCTAssertTrue(row(app, containing: "Nothing here but").exists)
        XCTAssertTrue(row(app, containing: "insects").label.contains("Quotes a post"))
        XCTAssertFalse(row(app, containing: "insects").label.contains("Someone else"))
        keep(app, as: "styled-feed")
        // A row with a quoted passage is still one tap that opens the post, wherever the tap lands.
        row(app, containing: "simple open standard").tap()
        let words = app.webViews.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "On harnesses")).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 20), app.debugDescription)
    }

    private static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    /// Swipes down the feed until the row with `words` is there, and gives its height.
    @MainActor
    private func height(_ app: XCUIApplication, ofRow words: String) -> CGFloat {
        let found = row(app, containing: words)
        for _ in 1...12 where !(found.exists && found.isHittable) { app.swipeUp() }
        XCTAssertTrue(found.exists, app.debugDescription)
        return found.frame.height
    }

    /// While its photo loaded (or offline, as here, for good), a row's words were cut to a line or two.
    @MainActor
    func testAPhotoDoesNotCutTheWordsAboveIt() throws {
        for (name, extra) in [("photo-row", []), ("photo-row-largest", Self.largestText)] {
            let app = launch(extra)
            XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 30), app.debugDescription)
            let withPhoto = height(app, ofRow: "With a photo.")
            keep(app, as: name)
            let wordsOnly = height(app, ofRow: "Only words, no.")
            XCTAssertGreaterThan(withPhoto, wordsOnly + 150, name)
        }
    }

    /// Swipes on until the end of the row with `words` is on screen, and keeps a picture of how it ends.
    @MainActor
    private func keepEnd(_ app: XCUIApplication, ofRow words: String, as name: String) {
        _ = height(app, ofRow: words)
        let found = row(app, containing: words)
        for _ in 1...8 where found.frame.maxY > app.frame.maxY { app.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(found.frame.maxY, app.frame.maxY, app.debugDescription)
        keep(app, as: name)
    }

    /// The blocks of a quoted row, and the ellipsis that closes it, share the row's one line limit: a long quoted
    /// post's row is no taller than a long plain one's, whether its last block is cut short or blocks are left out.
    @MainActor
    private func checkTheLineLimit(_ extra: [String], keepingAs name: String) {
        let app = launch(extra)
        XCTAssertTrue(row(app, containing: "Cross-posted").waitForExistence(timeout: 30), app.debugDescription)
        let quoted = height(app, ofRow: "A long quoted one")
        keep(app, as: "\(name)-quoted")
        keepEnd(app, ofRow: "A long quoted one", as: "\(name)-quoted-end")
        let plain = height(app, ofRow: "A long plain one")
        keep(app, as: "\(name)-plain")
        let short = height(app, ofRow: "Many short ones")
        keep(app, as: "\(name)-short-blocks")
        keepEnd(app, ofRow: "Many short ones", as: "\(name)-short-blocks-end")
        XCTAssertLessThanOrEqual(quoted, plain + 1)
        XCTAssertLessThanOrEqual(short, plain + 1)
    }

    /// Tester's report: "formatting missing in main feed". Lists keep their bullets and numbers, and a clip says it's one.
    @MainActor
    func testListsKeepTheirMarkersAndAClipIsNamed() throws {
        for (name, extra) in [("light", []), ("largest", Self.largestText)] {
            let app = launch(extra)
            XCTAssertTrue(row(app, containing: "Cross-posted").waitForExistence(timeout: 30), app.debugDescription)
            keepEnd(app, ofRow: "For the walk", as: "lists-\(name)")
            let list = row(app, containing: "For the walk").label
            for line in ["• Ferns, pressed", "• A lens", "◦ and its cloth", "6. Up the lane", "7. Past the lock"] {
                XCTAssertTrue(list.contains(line), list)
            }
            keepEnd(app, ofRow: "Herons at the lock", as: "clip-\(name)")
            let clip = row(app, containing: "Herons at the lock").label
            XCTAssertTrue(clip.contains("Video"), clip)
            XCTAssertFalse(clip.contains("video"), clip)
            app.terminate()
        }
    }

    @MainActor
    func testALongQuotedRowKeepsTheRowsLineLimit() throws {
        checkTheLineLimit([], keepingAs: "long-rows")
    }

    @MainActor
    func testALongQuotedRowKeepsTheRowsLineLimitAtTheLargestTextSize() throws {
        checkTheLineLimit(Self.largestText, keepingAs: "long-rows-largest")
    }

    @MainActor
    func testStyledRowsInOtherLooks() throws {
        for (look, palette) in [("studio", "moss"), ("plexSans", "pigletPink"), ("geist", "ink")] {
            let app = launch(["-appearance", look, "-colorTheme", palette])
            XCTAssertTrue(row(app, containing: "simple open standard").waitForExistence(timeout: 30), app.debugDescription)
            keep(app, as: "styled-feed-\(look)-\(palette)")
            keepEnd(app, ofRow: "A long quoted one", as: "long-end-\(look)-\(palette)")
            keepEnd(app, ofRow: "Many short ones", as: "short-blocks-end-\(look)-\(palette)")
            app.terminate()
        }
    }

    @MainActor
    func testStyledRowsAtTheLargestTextSize() throws {
        let app = launch(Self.largestText)
        XCTAssertTrue(row(app, containing: "Cross-posted").waitForExistence(timeout: 30), app.debugDescription)
        // Each kind of row in turn, down to the styled link and the quote-only post.
        for (page, words) in ["Cross-posted", "insects", "margins essay", "simple open standard",
                              "Nothing here but", "make release"].enumerated() {
            _ = height(app, ofRow: words)
            keep(app, as: "styled-feed-largest-\(page + 1)")
        }
    }
}
