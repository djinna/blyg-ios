import XCTest

/// Several photos in the composer, with generated pictures standing in for the system picker (`-seedPhotos`, DEBUG):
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

    /// Fixture Studios stand in for Studio 0.78.1 (bakes the width) and 0.65.0 (prints the braces).
    @MainActor
    private func launch(bakesWidth: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openComposer", "-seedPhotos", "2"] + (bakesWidth ? [] : ["-noPhotoWidth"])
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
