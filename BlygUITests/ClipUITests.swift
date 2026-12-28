import XCTest

/// Video clips in the composer, with a generated video standing in for the system's picker (`-seedClip`, DEBUG) and the
/// fixture Studio for a blyg: Jenna's decisions of 2026-12-27 (fit the blyg's limit, trim in Photos, "Remove sound").
/// The real picker, share sheet and playback are checked on a phone.
final class ClipUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ more: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-noCamera"] + more
        app.launch()
        return app
    }

    @MainActor
    private func status(_ app: XCUIApplication, says words: String, timeout: TimeInterval = 60) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'clipStatus' AND label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "no status says \(words):\n\(app.debugDescription)")
    }

    @MainActor
    func testAClipShowsItsSizeLosesItsSoundAndPosts() throws {
        let app = launch(["-seedClip", "3"])
        status(app, says: "0:03 · 720p")
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "label BEGINSWITH %@", "Describe the video")).firstMatch.exists)
        XCTAssertTrue(app.buttons["addVideo"].exists && app.buttons["addPhotos"].exists, "there's room for more")

        let sound = app.switches["removeSound"]
        XCTAssertEqual(sound.value as? String, "0", "the sound stays unless it's removed")
        sound.switches.firstMatch.tap()
        XCTAssertEqual(sound.value as? String, "1")
        status(app, says: "0:03 · 720p")

        let post = app.buttons["postButton"]
        XCTAssertTrue(post.isEnabled, "a clip alone is enough to post")
        post.tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }

    @MainActor
    func testPostWaitsWhileAClipConvertsAndRemoveLeavesNothing() throws {
        let app = launch(["-seedClip", "2", "-holdClip"])
        status(app, says: "Converting the video…")
        app.textViews["composerText"].tap()
        app.typeText("Hello")
        XCTAssertFalse(app.buttons["postButton"].isEnabled, "the words must not go without their clip")
        app.swipeUp()
        app.buttons["Remove video"].tap()
        XCTAssertFalse(app.buttons["Remove video"].exists)
        XCTAssertTrue(app.buttons["postButton"].isEnabled)
    }

    @MainActor
    func testAClipThatCantGoSaysWhyAndHoldsUpPost() throws {
        for (flags, says) in [(["-seedClip", "12", "-clipLimit", "1"], "too long for Sample Notes: about 8 seconds fit. Trim it in Photos"),
                              (["-seedClip", "2", "-clipLimit", "off"], "Video clips are turned off in Sample Notes's Studio settings."),
                              (["-seedClip", "2", "-clipLimit", "none"], "needs Studio 0.81.0 or later")] {
            let app = launch(flags)
            status(app, says: says)
            XCTAssertFalse(app.buttons["postButton"].isEnabled)
            app.terminate()
        }
    }

    @MainActor
    func testPhotosAndAClipShareTheFourPlaces() throws {
        let app = launch(["-seedPhotos", "3", "-seedClip", "2"])
        XCTAssertTrue(app.buttons["Remove video"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove photo").count, 3)
        XCTAssertTrue(app.staticTexts["Up to 4 photos and videos in a post."].exists)
        XCTAssertFalse(app.buttons["addVideo"].exists)
        app.buttons["Remove video"].tap()
        XCTAssertTrue(app.buttons["addVideo"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Remove photo").count, 3)
    }

    /// A SwiftUI switch with a label toggles from its knob, at the trailing end.
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
    }

    /// Jenna, 2026-12-27: "the photostamp that we have for our photos" on videos, with the "same affordance".
    @MainActor
    func testAClipIsStampedWithThePhotosControlsAndPosts() throws {
        let app = launch(["-seedClip", "3", "-forgetStamp", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"])
        status(app, says: "0:03 · 720p")
        let stamp = app.switches["clipStamp"]
        reveal(stamp, in: app)
        XCTAssertEqual(stamp.value as? String, "0")
        XCTAssertTrue(stamp.label.hasPrefix("Date stamp") && stamp.label.contains("Dec 6, 2026"), stamp.label)
        flip(stamp)
        let sentence = app.staticTexts["stampSentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 5))
        let corner = app.segmentedControls["stampCorner"]
        reveal(corner, in: app)
        XCTAssertTrue(corner.buttons["Bottom right"].isSelected, app.debugDescription)
        corner.buttons["Top left"].tap()
        let place = app.switches["stampPlace"]
        reveal(place, in: app)
        XCTAssertEqual(place.value as? String, "0")
        flip(place)
        XCTAssertTrue(sentence.label.hasSuffix("Santa Monica, CA."), sentence.label)
        status(app, says: "0:03 · 720p")
        let post = app.buttons["postButton"]
        XCTAssertTrue(post.isEnabled)
        post.tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }

    @MainActor
    func testAClipWithNoDateCannotBeStampedAndSaysWhy() throws {
        let app = launch(["-seedClip", "2", "-undatedClip", "-forgetStamp"])
        let stamp = app.switches["clipStamp"]
        XCTAssertTrue(stamp.waitForExistence(timeout: 60), app.debugDescription)
        XCTAssertTrue(stamp.label.contains("This video doesn't say when it was filmed"), stamp.label)
        XCTAssertFalse(stamp.isEnabled)
    }

    /// The hint was cut to one line ("Describe the video for people w…"): the whole of it shows, its second line takes the
    /// tap, and the words typed take its place.
    @MainActor
    func testTheDescriptionHintWrapsAndGivesWayToTheWords() throws {
        let app = launch(["-seedClip", "2", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let field = app.textFields.matching(NSPredicate(format: "label BEGINSWITH %@", "Describe the video")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), app.debugDescription)
        reveal(app.switches["removeSound"], in: app)
        let line = field.frame.height
        XCTAssertGreaterThan(app.switches["removeSound"].frame.minY - field.frame.minY, line * 2, "the hint has more than one line of room")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 1.5)).tap()
        app.typeText("A pier")
        XCTAssertEqual(field.value as? String, "A pier")
    }
}
