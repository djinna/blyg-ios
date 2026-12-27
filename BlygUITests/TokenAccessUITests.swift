import XCTest

/// Intent: before posting, Blyglet says when the chosen blyg's token can't make drafts or publish, instead of only
/// after a failed post's 403. `-readOnlyToken` makes the fixture Studio at sample.example answer as for a token with
/// only the read permission; Reply Notes keeps a token that can post.
final class TokenAccessUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private static let warning = "The token for Sample Notes can't make drafts or publish, so posting to it will fail."

    @MainActor
    func testTheComposerWarnsOnlyWhileTheChosenBlygsTokenCantPost() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-alsoConnect", "replies.example", "-readOnlyToken", "https://sample.example/", "-openComposer"]
        app.launch()

        let picker = app.buttons["postToPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15), "a choice of blygs:\n\(app.debugDescription)")
        func post(to title: String) {
            picker.tap()
            let choice = app.buttons[title]
            XCTAssertTrue(choice.waitForExistence(timeout: 5), "\(title) is offered:\n\(app.debugDescription)")
            choice.tap()
        }
        let warning = app.descendants(matching: .any)["tokenWarning"]
        post(to: "Sample Notes")
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "the read-only token is called out:\n\(app.debugDescription)")
        XCTAssertTrue(warning.label.hasPrefix(Self.warning), warning.label)
        XCTAssertTrue(warning.label.hasSuffix("To fix it, open it in Your blygs and tap ⓘ."), warning.label)

        post(to: "Reply Notes")
        XCTAssertTrue(warning.waitForNonExistence(timeout: 10), "a token that can post gets no warning")
        post(to: "Sample Notes")
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "back on the read-only token, the warning is back")
    }

    /// At the accessibility sizes iOS keeps the focused text above the keyboard, which pushed the warning's opening
    /// words off the top: there the keyboard waits for a tap on the text, and then comes as usual.
    @MainActor
    func testAtTheLargestTextSizeTheWarningIsReadBeforeTheKeyboardComes() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-readOnlyToken", "https://sample.example/", "-openComposer",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let warning = app.descendants(matching: .any)["tokenWarning"]
        XCTAssertTrue(warning.waitForExistence(timeout: 15), app.debugDescription)
        let keyboard = app.keyboards.firstMatch
        XCTAssertFalse(keyboard.waitForExistence(timeout: 3), "the keyboard waits while the warning is read")
        XCTAssertGreaterThanOrEqual(warning.frame.minY, app.navigationBars.firstMatch.frame.maxY, "the warning's opening words show")

        app.textViews["composerText"].tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "a tap on the text brings the keyboard")
        XCTAssertFalse(keyboard.waitForNonExistence(timeout: 3), "and it stays")
    }

    /// The page stays open while the token is replaced, and the blyg stays connected throughout.
    @MainActor
    func testConnectingAgainWithATokenThatCanPostClearsTheWarning() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-readOnlyToken", "https://sample.example/", "-openBlyg"]
        app.launch()
        let warning = app.descendants(matching: .any).matching(identifier: "tokenWarning").firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 15), app.debugDescription)
        app.buttons["connectAgainButton"].tap()
        let field = app.descendants(matching: .any)["tokenField"]
        XCTAssertTrue(field.scrollIntoView(in: app), app.debugDescription)
        field.tap()
        field.typeText("fixture.e30.sig")
        let connect = app.buttons["connectButton"]
        XCTAssertTrue(connect.scrollIntoView(in: app), app.debugDescription)
        connect.tap()
        XCTAssertTrue(connect.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["disconnectButton"].waitForExistence(timeout: 5), "still connected:\n\(app.debugDescription)")
        XCTAssertFalse(warning.waitForExistence(timeout: 2), "the new token can post:\n\(app.debugDescription)")
    }

    /// A token Studio rejects: the blyg's page says so in words, not as an error code, and nothing is connected.
    @MainActor
    func testARejectedTokenIsSaidInWords() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-openBlyg"]
        app.launch()
        let start = app.buttons["startConnectButton"]
        XCTAssertTrue(start.scrollIntoView(in: app), app.debugDescription)
        start.tap()
        let field = app.descendants(matching: .any)["tokenField"]
        XCTAssertTrue(field.scrollIntoView(in: app), app.debugDescription)
        field.tap()
        field.typeText("not-a-studio-token")
        let connect = app.buttons["connectButton"]
        XCTAssertTrue(connect.scrollIntoView(in: app), app.debugDescription)
        connect.tap()
        let said = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "didn't accept that token")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 15), "the rejection is said in words:\n\(app.debugDescription)")
        XCTAssertTrue(connect.exists, "the token form stays")
        XCTAssertFalse(app.buttons["disconnectButton"].exists, "nothing was connected")
    }

    @MainActor
    func testTheBlygsPageSaysItsTokenCantPostUntilDisconnected() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-readOnlyToken", "https://sample.example/", "-openBlyg"]
        app.launch()

        // In a List the row and its text both carry the identifier.
        let warning = app.descendants(matching: .any).matching(identifier: "tokenWarning").firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 15), "the read-only token is called out:\n\(app.debugDescription)")
        XCTAssertTrue(warning.label.hasPrefix(Self.warning), warning.label)
        XCTAssertFalse(app.staticTexts["This phone can post here."].exists)

        app.buttons["disconnectButton"].tap()
        XCTAssertTrue(app.buttons["startConnectButton"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(warning.exists, "with no token there's nothing to warn about")
    }
}
