import XCTest

/// Typing @ in the composer offers the posting blyg's address book, against the fixture Studio (`-useFixtures`).
/// Intent: typing @ and a few letters suggests people, handle and name, in a bar above the keyboard; picking one
/// inserts @handle and a space. New posts and replies both get it.
final class MentionUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private static let connected = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token"]

    @MainActor
    private func type(_ words: String, in app: XCUIApplication) -> XCUIElement {
        let editor = app.textViews["composerText"]
        XCTAssertTrue(editor.waitForExistence(timeout: 15), "the composer shows:\n\(app.debugDescription)")
        editor.typeText(words)
        return editor
    }

    @MainActor
    private func keep(_ app: XCUIApplication, as name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testTypingAtSuggestsContactsAboveTheKeyboardAndPickingWritesTheHandle() throws {
        let app = XCUIApplication()
        app.launchArguments = Self.connected + ["-openComposer"]
        app.launch()

        let editor = type("Lunch with @a", in: app)
        let suggestion = app.buttons.matching(identifier: "mentionSuggestion").firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "someone is suggested:\n\(app.debugDescription)")
        XCTAssertEqual(suggestion.label, "Mention Ada Example, @ada")
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertLessThanOrEqual(suggestion.frame.maxY, app.keyboards.firstMatch.frame.minY, "the bar sits above the keyboard")
        keep(app, as: "mention-bar")

        suggestion.tap()
        XCTAssertEqual(editor.value as? String, "Lunch with @ada ")
        XCTAssertTrue(app.buttons["mentionSuggestion"].waitForNonExistence(timeout: 5), "the bar goes once picked")
        editor.typeText("today")
        XCTAssertEqual(editor.value as? String, "Lunch with @ada today", "typing goes on after the space")
    }

    @MainActor
    func testAReplyGetsTheSuggestionsToo() throws {
        let app = XCUIApplication()
        app.launchArguments = Self.connected + ["-openPost", "2f2f2f2f2f2f2f2f2f2f2f2f2f", "-openReply"]
        app.launch()

        let editor = type("Agreed, @gr", in: app)
        let suggestion = app.buttons.matching(identifier: "mentionSuggestion").firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "someone is suggested:\n\(app.debugDescription)")
        keep(app, as: "mention-bar-reply")
        suggestion.tap()
        XCTAssertEqual(editor.value as? String, "Agreed, @grace ")
    }

    @MainActor
    func testAtTheLargestTextSizeASuggestionStillSitsAboveTheKeyboardAndCanBePicked() throws {
        let app = XCUIApplication()
        app.launchArguments = Self.connected + ["-openComposer",
                                                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let editor = type("Hi @a", in: app)
        let suggestion = app.buttons.matching(identifier: "mentionSuggestion").firstMatch
        XCTAssertTrue(suggestion.waitForExistence(timeout: 10), "someone is suggested:\n\(app.debugDescription)")
        XCTAssertLessThanOrEqual(suggestion.frame.maxY, app.keyboards.firstMatch.frame.minY, "the bar sits above the keyboard")
        XCTAssertTrue(suggestion.isHittable)
        let bar = app.descendants(matching: .any)["mentionBar"].firstMatch
        XCTAssertLessThanOrEqual(editor.frame.minY + 70, bar.frame.minY,
                                 "the line being typed stays in view above the bar: editor \(editor.frame), bar \(bar.frame)")
        keep(app, as: "mention-bar-largest")
        suggestion.tap()
        XCTAssertEqual(editor.value as? String, "Hi @ada ")
    }
}
