import XCTest

/// Photos in the composer, with generated pictures standing in for the system picker (`-seedPhotos`, DEBUG) and for
/// the system camera (`-stubCamera`):
/// the simulator's photo library can't be filled by script. This checks the composer's cap, descriptions and Remove
/// against fixture answers; it does not exercise the real picker or a real publish.
final class PhotoUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testFourPhotosFillTheCapRemoveTheSecondThenPost() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-seedPhotos", "4"]
        app.launch()

        let remove = app.buttons.matching(identifier: "Remove photo")
        XCTAssertTrue(remove.firstMatch.waitForExistence(timeout: 15), "the photos show:\n\(app.debugDescription)")
        XCTAssertEqual(remove.count, 4)
        XCTAssertFalse(app.buttons["addPhotos"].exists, "no more photos can be added at the cap")
        XCTAssertTrue(app.staticTexts["Up to 4 photos in a post."].exists)

        let descriptions = app.textFields.matching(NSPredicate(format: "value BEGINSWITH %@", "Sample photo"))
        XCTAssertEqual(descriptions.count, 4, "each photo has its own description")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "four-photos"
        shot.lifetime = .keepAlways
        add(shot)

        remove.element(boundBy: 1).tap()
        XCTAssertEqual(remove.count, 3)
        XCTAssertEqual(descriptions.allElementsBoundByIndex.map { $0.value as? String }, ["Sample photo 1", "Sample photo 3", "Sample photo 4"],
                       "Remove drops only the second photo; the others keep their order and descriptions")
        XCTAssertTrue(app.buttons["addPhotos"].waitForExistence(timeout: 5), "below the cap, more can be added")

        let post = app.buttons["postButton"]
        XCTAssertTrue(post.isEnabled, "photos alone are enough to post")
        post.tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }

    @MainActor
    func testWithNoCameraThereIsNoTakePhotoButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer"]
        app.launch()
        XCTAssertTrue(app.buttons["addPhotos"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["takePhoto"].exists, "the simulator has no camera")
    }

    /// The composer with `-stubCamera` standing in for the system camera, and iOS about to ask again whether
    /// Blyglet may add to Photos. The save and the permission are the simulator's real ones.
    @MainActor
    private func launchWithStubCamera() -> XCUIApplication {
        let app = XCUIApplication()
        app.resetAuthorizationStatus(for: .photos)
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-stubCamera"]
        app.launch()
        return app
    }

    @MainActor
    private func answerPhotosPrompt(_ label: String) {
        let button = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "iOS asks before the first copy is saved")
        button.tap()
    }

    @MainActor
    func testTakenPhotosFillTheSameFourPlacesAsPickedOnesAndPost() throws {
        let app = launchWithStubCamera()
        let take = app.buttons["takePhoto"]
        XCTAssertTrue(take.waitForExistence(timeout: 15), app.debugDescription)
        take.tap()
        answerPhotosPrompt("Allow")

        let remove = app.buttons.matching(identifier: "Remove photo")
        for count in 2...4 {
            take.tap()
            XCTAssertTrue(remove.element(boundBy: count - 1).waitForExistence(timeout: 10))
        }
        XCTAssertEqual(remove.count, 4)
        XCTAssertFalse(take.exists, "no more photos can be taken at the cap")
        XCTAssertFalse(app.buttons["addPhotos"].exists)
        XCTAssertEqual(app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH %@", "Describe the photo")).count, 4)
        let sizes = app.segmentedControls.matching(identifier: "photoSize")
        XCTAssertTrue(sizes.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(sizes.count, 4, "one Size control per taken photo")
        XCTAssertFalse(app.staticTexts["photoCopyNote"].exists, "every copy was saved")

        remove.element(boundBy: 0).tap()
        XCTAssertTrue(take.waitForExistence(timeout: 5), "below the cap, more can be taken")
        app.buttons["postButton"].tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }

    @MainActor
    func testARefusedCopyToPhotosKeepsThePhotoAndStillPosts() throws {
        let app = launchWithStubCamera()
        let take = app.buttons["takePhoto"]
        XCTAssertTrue(take.waitForExistence(timeout: 15), app.debugDescription)
        take.tap()
        answerPhotosPrompt("Don’t Allow")

        let note = app.staticTexts["photoCopyNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(note.label.hasPrefix("Not saved to Photos, but still in this post."), note.label)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove photo").count, 1)
        let post = app.buttons["postButton"]
        XCTAssertTrue(post.isEnabled)
        post.tap()
        XCTAssertTrue(app.buttons["composeButton"].waitForExistence(timeout: 15), "the composer closes after posting")
    }

    /// Fixture Studios stand in for Studio 0.78.1 (bakes the width) and 0.65.0 (prints the braces).
    @MainActor
    private func launch(bakesWidth: Bool, largestText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-seedPhotos", "2"] + (bakesWidth ? [] : ["-noPhotoWidth"])
            + (largestText ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : [])
        app.launch()
        return app
    }

    @MainActor
    func testSizeControlStartsAtFullAndResizesOnlyItsOwnPreviewFromTheSameLeftEdge() throws {
        let app = launch(bakesWidth: true)
        let previews = app.images.matching(identifier: "photoPreview")
        XCTAssertTrue(previews.firstMatch.waitForExistence(timeout: 15), "the photos show:\n\(app.debugDescription)")
        let sizes = app.segmentedControls.matching(identifier: "photoSize")
        XCTAssertTrue(sizes.firstMatch.waitForExistence(timeout: 15), "the picker shows once the Studio's answer is in")
        XCTAssertEqual(sizes.count, 2, "one Size control per photo")
        XCTAssertTrue(sizes.element(boundBy: 0).buttons["Full"].isSelected, "each photo starts at Full")
        XCTAssertTrue(sizes.element(boundBy: 1).buttons["Full"].isSelected)

        let first = previews.element(boundBy: 0).frame, second = previews.element(boundBy: 1).frame
        sizes.element(boundBy: 0).buttons["Small"].tap()
        XCTAssertTrue(sizes.element(boundBy: 0).buttons["Small"].isSelected)
        let smaller = previews.element(boundBy: 0).frame
        XCTAssertLessThan(smaller.width, first.width * 0.5, "Small shows about a third of the width")
        XCTAssertEqual(smaller.minX, first.minX, accuracy: 1, "the left edge stays put")
        XCTAssertEqual(previews.element(boundBy: 1).frame.width, second.width, accuracy: 1, "the other photo is unchanged")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "photo-size-small"
        shot.lifetime = .keepAlways
        add(shot)

        sizes.element(boundBy: 0).buttons["Medium"].tap()
        let medium = previews.element(boundBy: 0).frame
        XCTAssertGreaterThan(medium.width, smaller.width)
        XCTAssertLessThan(medium.width, first.width)
        XCTAssertEqual(medium.minX, first.minX, accuracy: 1)
    }

    /// At the accessibility text sizes the segments become a menu; reopening it must still mark the chosen size.
    @MainActor
    func testLargestTextMenuMarksTheChosenSizeAndLeavesTheOtherPhotoAtFull() throws {
        let app = launch(bakesWidth: true, largestText: true)
        let menus = app.buttons.matching(identifier: "photoSize")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 15), "the menu shows once the Studio's answer is in:\n\(app.debugDescription)")
        XCTAssertEqual(menus.element(boundBy: 0).value as? String, "Full")
        menus.element(boundBy: 0).tap()
        app.buttons["Small"].tap()
        XCTAssertEqual(menus.element(boundBy: 0).value as? String, "Small")
        XCTAssertEqual(menus.element(boundBy: 1).value as? String, "Full", "the other photo is unchanged")
        menus.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Small"].isSelected, "reopened, the menu marks Small:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["Full"].isSelected)
    }

    @MainActor
    func testSizeControlIsHiddenWhenTheStudioPrintsTheBraces() throws {
        let app = launch(bakesWidth: false)
        XCTAssertTrue(app.images.matching(identifier: "photoPreview").firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Remove photo"].firstMatch.exists)
        let checked = NSPredicate(format: "value == %@", "checked")
        expectation(for: checked, evaluatedWith: app.images.matching(identifier: "photoPreview").firstMatch)
        waitForExpectations(timeout: 15) // the Studio's answer is in, so a control would be showing by now
        XCTAssertEqual(app.segmentedControls.matching(identifier: "photoSize").count, 0)
        XCTAssertFalse(app.buttons["Small"].exists)
    }
}
