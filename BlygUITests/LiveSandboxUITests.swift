import XCTest

/// Posts several photos to the throwaway sandbox blyg, to see what its Studio does with them. Skipped unless
/// BLYG_SANDBOX_TOKEN is in the environment (pass it to xcodebuild as TEST_RUNNER_BLYG_SANDBOX_TOKEN). The posts it makes
/// are removed afterwards by hand; the generated photos stand in for the system picker.
final class LiveSandboxUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipIf(token.isEmpty, "needs BLYG_SANDBOX_TOKEN")
    }

    private var token: String { ProcessInfo.processInfo.environment["BLYG_SANDBOX_TOKEN"] ?? "" }

    private func launch(extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-inMemoryLibrary", "-seedBlyg", "https://blyg-sandbox.exe.xyz/", "-connectToken", token,
                               "-openComposer", "-seedPhotos", "3"] + extra
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Photos only, no words: drop the second of three, post, and the feed shows the post.
    @MainActor
    func testPhotosOnlyPostPublishesAndShowsInTheFeed() throws {
        let app = launch(extra: [])
        let remove = app.buttons.matching(identifier: "Remove photo")
        XCTAssertTrue(remove.firstMatch.waitForExistence(timeout: 30))
        XCTAssertEqual(remove.count, 3)
        remove.element(boundBy: 1).tap()
        XCTAssertEqual(remove.count, 2)
        app.buttons["postButton"].tap()
        XCTAssertTrue(app.buttons["postButton"].waitForNonExistence(timeout: 90), "the composer closes after posting")
        let rows = app.buttons.matching(identifier: "timelineRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "the feed lists the new post:\n\(app.debugDescription)")
        keep(app, "feed-after-photos-only")
    }

    /// The second of three photos is over Studio's size limit: the post is not made, and the draft is said to be saved.
    @MainActor
    func testARefusedSecondPhotoSaysADraftWasSaved() throws {
        let app = launch(extra: ["-oversizePhoto", "2"])
        XCTAssertTrue(app.buttons["postButton"].waitForExistence(timeout: 30))
        app.buttons["postButton"].tap()
        let saved = app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "draft")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 90), "a refused photo after the draft exists keeps the draft message:\n\(app.debugDescription)")
        keep(app, "draft-saved-after-refused-photo")
    }
}
