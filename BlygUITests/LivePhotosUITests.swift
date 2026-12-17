import XCTest

/// The real copy to Photos, with `-stubCamera` standing in for the camera alone. Opt-in, because it leaves a photo
/// in the simulator's library and answers iOS's permission question: run with `TEST_RUNNER_BLYG_LIVE_PHOTOS=1`.
final class LivePhotosUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BLYG_LIVE_PHOTOS"] == "1", "opt-in: writes to Photos")
    }

    /// Takes one shot and answers the permission question with `answer`.
    @MainActor
    private func takeOne(answering answer: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-stubCamera"]
        app.launch()
        let take = app.buttons["takePhoto"]
        XCTAssertTrue(take.waitForExistence(timeout: 15), app.debugDescription)
        take.tap()
        let button = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[answer].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "iOS asks before the first copy is saved")
        button.tap()
        XCTAssertTrue(app.buttons["Remove photo"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func keepScreenshot(of app: XCUIApplication, _ name: String) {
        app.swipeUp() // the shot's row, under the text and the link
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// No warning is all the app shows. That a copy was saved, and what is in it, is checked by looking for a new
    /// asset in the simulator's library after the run.
    @MainActor
    func testAllowedTheShotShowsNoWarning() throws {
        let app = takeOne(answering: "Allow")
        XCTAssertFalse(app.staticTexts["photoCopyNote"].waitForExistence(timeout: 5))
        keepScreenshot(of: app, "taken-no-warning")
    }

    @MainActor
    func testRefusedTheShotStaysInThePostAndStillPosts() throws {
        let app = takeOne(answering: "Don’t Allow")
        let note = app.staticTexts["photoCopyNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(note.label.hasPrefix("Not saved to Photos, but still in this post."), note.label)
        keepScreenshot(of: app, "taken-and-refused")
        app.buttons["postButton"].tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }
}
