import XCTest

/// Feed rows get a light wash of the blyg's own color (Blygger Studio's theme from its public style.css): about 8% in
/// light and 14% in dark over the page, behind the whole row, and a switch in Settings, Appearance turns it off.
/// Offline, on the app's DEBUG fixtures: Elsewhere Journal is a Studio with a pink theme (light #c71585, dark #f06bb8),
/// Reply Notes one with Solarized blue (#268bd2), and Sample Notes isn't a Studio, so its rows stay plain.
/// Intent: the task's "light wash of the blyg's own color ... on by default ... a switch under Settings, Appearance".
final class TintUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.appearance = .light
    }

    override func tearDownWithError() throws {
        XCUIDevice.shared.appearance = .light
    }

    // A row is named by the words of its own post: "Elsewhere Journal" is also in the reply that cites it.
    private static let posts = ["Elsewhere Journal": "A feed can end", "Reply Notes": "Mine ends at noon", "Sample Notes": "Two notes, one thought"]

    /// `savedSetting`: the switch starts as on a first launch, and is the saved setting from there (the one test that uses it); any other test
    /// pins it on for its own run, so a test that ended with it off can't change theirs.
    private func launch(_ extra: [String] = [], allRows: Bool = true, savedSetting: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://sample.example/",
                               "-alsoConnect", "https://elsewhere.example/blyg/,https://replies.example/", "-studioColors",
                               "-feedNow", "2026-11-20T12:00:00Z",
                               "-appearance", "system", "-colorTheme", "pencilBlue"] + (savedSetting ? ["-resetTintSetting"] : ["-tintPosts", "YES"]) + extra
        app.launch()
        // The newest post is Reply Notes'; at the largest text size it's the one row in view.
        XCTAssertTrue(row(app, "Reply Notes").waitForExistence(timeout: 30), app.debugDescription)
        if allRows {
            XCTAssertTrue(row(app, "Elsewhere Journal").exists, app.debugDescription)
            XCTAssertTrue(row(app, "Reply Notes").exists, app.debugDescription)
            XCTAssertTrue(row(app, "Sample Notes").exists, app.debugDescription)
        }
        return app
    }

    private func row(_ app: XCUIApplication, _ blyg: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'timelineRow' AND label CONTAINS %@", Self.posts[blyg]!)).firstMatch
    }

    /// The color of the screen at the row's left edge, where the page or its wash shows and no words are.
    private func background(of row: XCUIElement, in app: XCUIApplication) throws -> (r: Int, g: Int, b: Int) {
        let image = try XCTUnwrap(UIImage(data: app.screenshot().pngRepresentation)?.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        let shown = row.frame.intersection(app.frame) // a tall row can run off the screen
        let (x, y) = (Int(6 * scale), Int(shown.midY * scale))
        let crop = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func assertColor(_ found: (r: Int, g: Int, b: Int), _ expected: (Int, Int, Int), _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        let close = abs(found.r - expected.0) <= 3 && abs(found.g - expected.1) <= 3 && abs(found.b - expected.2) <= 3
        XCTAssertTrue(close, "\(message): \(found) is not near \(expected)", file: file, line: line)
    }

    /// The wash is read from the blyg's stylesheet after its rows show, so it arrives a moment later: wait, up to a
    /// bound, for the row to take its expected color before checking it (and before any picture of it is kept).
    private func settle(_ app: XCUIApplication, _ blyg: String, _ expected: (Int, Int, Int), _ message: String,
                        file: StaticString = #filePath, line: UInt = #line) throws {
        let deadline = Date().addingTimeInterval(20)
        var found = try background(of: row(app, blyg), in: app)
        while Date() < deadline {
            if abs(found.r - expected.0) <= 3, abs(found.g - expected.1) <= 3, abs(found.b - expected.2) <= 3 { break }
            Thread.sleep(forTimeInterval: 0.25)
            found = try background(of: row(app, blyg), in: app)
        }
        assertColor(found, expected, message, file: file, line: line)
    }

    private func keep(_ app: XCUIApplication, as name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // 8% of #c71585 and of #268bd2 over the system white page, worked out by hand: 0.08 * tint + 0.92 * 255.
    @MainActor
    func testEachBlygsRowsAreWashedWithItsOwnColorInLight() throws {
        let app = launch()
        try settle(app, "Elsewhere Journal", (250, 236, 245), "pink row")
        try settle(app, "Reply Notes", (238, 246, 251), "blue row")
        try settle(app, "Sample Notes", (255, 255, 255), "a blyg with no color of its own")
        keep(app, as: "tint-light")
    }

    // 14% of #f06bb8 and of #268bd2 over the system black page: 0.14 * tint.
    @MainActor
    func testTheWashIsStrongerInDark() throws {
        XCUIDevice.shared.appearance = .dark
        let app = launch()
        try settle(app, "Elsewhere Journal", (34, 15, 26), "pink row")
        try settle(app, "Reply Notes", (5, 20, 29), "blue row")
        try settle(app, "Sample Notes", (0, 0, 0), "a blyg with no color of its own")
        keep(app, as: "tint-dark")
    }

    @MainActor
    func testTheWashAtTheLargestTextSizeKeepsItsRowsApart() throws {
        let app = launch(["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], allRows: false)
        try settle(app, "Reply Notes", (238, 246, 251), "blue row")
        keep(app, as: "tint-largest")
    }

    @MainActor
    func testTheSwitchInSettingsTurnsTheWashOffAndOn() throws {
        let app = launch(savedSetting: true)
        try settle(app, "Elsewhere Journal", (250, 236, 245), "starts on")
        app.buttons["settingsButton"].tap()
        let toggle = app.switches["tintPostsToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "1", "on by default")
        XCTAssertEqual(toggle.label, "Tint posts with each blyg's color")
        keep(app, as: "tint-setting-on")
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "0")
        app.navigationBars.buttons.firstMatch.tap()
        try settle(app, "Elsewhere Journal", (255, 255, 255), "turned off")
        keep(app, as: "tint-off")
        // Leave the saved setting as it was found, on, for the next run.
        app.buttons["settingsButton"].tap()
        toggle.switches.firstMatch.tap()
        XCTAssertEqual(toggle.value as? String, "1")
        app.navigationBars.buttons.firstMatch.tap()
        try settle(app, "Elsewhere Journal", (250, 236, 245), "turned back on")
    }
}
