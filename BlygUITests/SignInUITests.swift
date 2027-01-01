import XCTest

/// Intent: a blyg's owner connects it by signing in to its Studio, without making or pasting a token, and can still paste one.
/// The system's sign-in sheet is out of a UI test's reach, so `-signIn` answers for the fixture Studio's page.
final class SignInUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func open(_ more: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-openBlyg"] + more
        app.launch()
        let start = app.buttons["startConnectButton"]
        XCTAssertTrue(start.scrollIntoView(in: app), app.debugDescription)
        start.tap()
        let signIn = app.buttons["signInButton"]
        XCTAssertTrue(signIn.scrollIntoView(in: app), app.debugDescription)
        signIn.tap()
        return app
    }

    @MainActor func testSigningInConnectsTheBlyg() throws {
        let app = open(["-signIn", "allow"])
        XCTAssertTrue(app.buttons["disconnectButton"].appears(within: 10), app.debugDescription)
        XCTAssertEqual(app.buttons["connectAgainButton"].label, "Sign in again")
        XCTAssertTrue(app.staticTexts["signedInLine"].scrollIntoView(in: app), app.debugDescription)
    }

    @MainActor func testNotAllowingItConnectsNothingAndSaysSo() throws {
        let app = open(["-signIn", "deny"])
        let said = app.staticTexts["connectError"]
        XCTAssertTrue(said.appears(within: 10), app.debugDescription)
        XCTAssertTrue(said.label.contains("You chose not to allow Blyglet"), said.label)
        XCTAssertFalse(app.buttons["disconnectButton"].exists)
    }

    @MainActor func testABlygWithoutSignInPointsToAToken() throws {
        let app = open([])
        let said = app.staticTexts["connectError"]
        XCTAssertTrue(said.appears(within: 10), app.debugDescription)
        XCTAssertTrue(said.label.contains("Connect with a token instead"), said.label)
        let token = app.buttons["useTokenButton"]
        XCTAssertTrue(token.scrollIntoView(in: app), app.debugDescription)
        token.tap()
        XCTAssertTrue(app.descendants(matching: .any)["tokenField"].scrollIntoView(in: app), app.debugDescription)
    }
}

extension XCUIApplication {
    /// Opens the steps for a pasted token, which sit under signing in.
    @MainActor func useToken(file: StaticString = #filePath, line: UInt = #line) {
        let button = buttons["useTokenButton"]
        XCTAssertTrue(button.scrollIntoView(in: self), debugDescription, file: file, line: line)
        button.tap()
    }
}
