import XCTest

/// The date stamp's controls in the composer, with generated pictures (`-seedPhotos -datedPhotos`): the first has a
/// two have a date and a location, the third neither. Place names are sample answers.
final class StampUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(forgetting: Bool, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-seedPhotos", "3", "-datedPhotos", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (forgetting ? ["-forgetStamp"] : []) + extra
        app.launch()
        XCTAssertTrue(app.switches.matching(identifier: "photoStamp").firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        return app
    }

    /// A SwiftUI switch with a label toggles from its knob, at the trailing end.
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<12 where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
    }

    @MainActor
    func testStampingAPhotoSaysWhatItDrawsAndIsRememberedWithPlaceOff() throws {
        var app = launch(forgetting: true)
        let stamp = app.switches.matching(identifier: "photoStamp").element(boundBy: 0)
        reveal(stamp, in: app)
        XCTAssertEqual(stamp.value as? String, "0")
        XCTAssertTrue(stamp.label.contains("Dec 6, 2026"), stamp.label)
        flip(stamp)
        XCTAssertEqual(stamp.value as? String, "1")
        let sentence = app.staticTexts.matching(identifier: "stampSentence").firstMatch
        XCTAssertTrue(sentence.waitForExistence(timeout: 5))
        XCTAssertFalse(sentence.label.contains("Santa Monica"))

        let corner = app.segmentedControls.matching(identifier: "stampCorner").firstMatch
        reveal(corner, in: app)
        XCTAssertTrue(corner.buttons["Bottom right"].isSelected, app.debugDescription)
        corner.buttons["Top left"].tap()

        let place = app.switches.matching(identifier: "stampPlace").firstMatch
        reveal(place, in: app)
        flip(place)
        XCTAssertTrue(sentence.label.hasSuffix("Santa Monica, CA."), sentence.label)

        app.terminate()
        app = launch(forgetting: false)
        let again = app.switches.matching(identifier: "photoStamp").element(boundBy: 0)
        reveal(again, in: app)
        XCTAssertEqual(again.value as? String, "1", "the switch is remembered")
        let cornerAgain = app.segmentedControls.matching(identifier: "stampCorner").firstMatch
        reveal(cornerAgain, in: app)
        XCTAssertTrue(cornerAgain.buttons["Top left"].isSelected, "the corner is remembered")
        let placeAgain = app.switches.matching(identifier: "stampPlace").firstMatch
        reveal(placeAgain, in: app)
        XCTAssertEqual(placeAgain.value as? String, "0", "Place starts off")
    }

    /// "Each photo gets its own stamp switch, corner and place."
    @MainActor
    func testEachPhotoInAPostKeepsItsOwnStamp() throws {
        let app = launch(forgetting: true)
        let stamps = app.switches.matching(identifier: "photoStamp")
        let corners = app.segmentedControls.matching(identifier: "stampCorner")
        reveal(stamps.element(boundBy: 0), in: app)
        flip(stamps.element(boundBy: 0))
        reveal(corners.element(boundBy: 0), in: app)
        corners.element(boundBy: 0).buttons["Top left"].tap()
        reveal(stamps.element(boundBy: 1), in: app)
        XCTAssertEqual(stamps.element(boundBy: 1).value as? String, "0")
        flip(stamps.element(boundBy: 1))
        reveal(corners.element(boundBy: 1), in: app)
        XCTAssertTrue(corners.element(boundBy: 1).buttons["Bottom right"].isSelected, app.debugDescription)
        XCTAssertTrue(corners.element(boundBy: 0).buttons["Top left"].isSelected, app.debugDescription)

        let places = app.switches.matching(identifier: "stampPlace")
        reveal(places.element(boundBy: 1), in: app)
        flip(places.element(boundBy: 1))
        XCTAssertEqual(places.element(boundBy: 1).value as? String, "1")
        XCTAssertEqual(places.element(boundBy: 0).value as? String, "0")
        let sentences = app.staticTexts.matching(identifier: "stampSentence")
        XCTAssertTrue(sentences.element(boundBy: 1).label.hasSuffix("Santa Monica, CA."), sentences.element(boundBy: 1).label)
        XCTAssertFalse(sentences.element(boundBy: 0).label.contains("Santa Monica"), sentences.element(boundBy: 0).label)
    }

    @MainActor
    func testAPhotoWithNoDateCannotBeStampedAndSaysWhy() throws {
        let app = launch(forgetting: true)
        let third = app.switches.matching(identifier: "photoStamp").element(boundBy: 2)
        reveal(third, in: app)
        XCTAssertTrue(third.label.contains("This photo doesn't say when it was taken"), third.label)
        XCTAssertFalse(third.isEnabled)
    }

    @MainActor
    func testLargestTextGivesTheCornerAsAMenu() throws {
        let app = launch(forgetting: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let stamp = app.switches.matching(identifier: "photoStamp").element(boundBy: 0)
        reveal(stamp, in: app)
        flip(stamp)
        let corner = app.buttons.matching(identifier: "stampCorner").firstMatch
        reveal(corner, in: app)
        XCTAssertEqual(corner.value as? String, "Bottom right")
        corner.tap()
        app.buttons["Top right"].tap()
        XCTAssertEqual(corner.value as? String, "Top right")
    }

    /// A saved original says so with the stamp off, and that its stamped copy follows with it on.
    @MainActor
    func testATakenPhotoSavedToPhotosSaysSoWithTheStampOffAndOn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-seedTakenPhoto", "-stubPhotoCopy", "saved", "-forgetStamp",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let note = app.staticTexts["photoSavedNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(note.label, "Saved to Photos.")
        let stamp = app.switches.matching(identifier: "photoStamp").firstMatch
        reveal(stamp, in: app)
        flip(stamp)
        XCTAssertTrue(app.staticTexts["Saved to Photos. The stamped copy goes beside it when you post."].waitForExistence(timeout: 5))
    }
}
