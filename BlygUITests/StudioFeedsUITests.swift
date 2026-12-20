import XCTest

/// A connected Studio's feeds, with the fictional Studio at sample.example answering from the app's DEBUG fixtures
/// (`-studioFeeds manage` lets the token follow and unfollow; `read` only read).
final class StudioFeedsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ studio: String, extra: [String] = [], token: String = "fixture-token") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", token,
                               "-studioFeeds", studio] + extra
        app.launch()
        return app
    }

    /// A token as Studio mints one: a JWT that carries its own end date. Only the fixture Studio ever sees it.
    private func token(endingIn days: Double) -> String {
        func part(_ json: String) -> String {
            Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        return "fixture.\(part(#"{"exp":\#(Int(Date().timeIntervalSince1970 + days * 86_400))}"#)).sig"
    }

    @MainActor
    func testAConnectedStudiosFeedsReplaceTheDevicesOwnList() throws {
        let app = launch("manage")
        let picker = app.buttons["feedPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15), "the feed picker names Studio's feed:\n\(app.debugDescription)")
        XCTAssertTrue(app.buttons.matching(identifier: "timelineRow").firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "timelineRow").count, 3, "the three entries Studio's feed holds")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Radio two")).firstMatch.exists)

        picker.tap()
        for name in ["Feed", "Mentions", "Saved", "Background", "Raw", "Picks"] {
            XCTAssertTrue(app.buttons[name].waitForExistence(timeout: 5), "\(name) is in the picker, in Studio's order")
        }
        app.buttons["Mentions"].tap()
        XCTAssertTrue(app.staticTexts["Nothing in Mentions yet."].waitForExistence(timeout: 10))

        // A hopper can hold a draft of the owner's own: its row says nobody else sees it.
        picker.tap()
        app.buttons["Picks"].tap()
        let draft = app.buttons.matching(NSPredicate(format: "identifier == 'timelineRow' AND label CONTAINS 'Not published yet'")).firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 10), "the hopper's posts show:\n\(app.debugDescription)")
        XCTAssertTrue(draft.label.contains("DRAFT"), draft.label)
    }

    /// Studio's feed carries a post's text and version, not its versions' notes: the post page asks Studio for the rest.
    @MainActor
    func testAPostFromStudiosFeedOpensWithItsAuthorAndVersionNote() throws {
        let app = launch("manage")
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'timelineRow' AND label CONTAINS 'A post Studio holds'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        let page = app.webViews.firstMatch
        for words in ["A post Studio holds from Elsewhere", "Eli Elsewhere", "a clearer ending"] {
            let text = page.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            // Web content reaches the accessibility tree a moment after the view appears, slowly on a busy simulator.
            XCTAssertTrue(text.waitForExistence(timeout: 20), "\(words) should show:\n\(app.debugDescription)")
        }
    }

    @MainActor
    func testFollowingAsksStudioFirstAndThenConfirms() throws {
        let app = launch("manage", extra: ["-openAdd", "-addAddress", "oaknotes.example"])
        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        app.buttons["confirmAddButton"].tap()
        let found = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Your Studio found")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "it shows what Studio found before following:\n\(app.debugDescription)")
        XCTAssertTrue(found.label.contains("Oak Notes"))
        app.buttons["studioFollowButton"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "confirming follows it and closes the sheet")
    }

    @MainActor
    func testWithoutTheManageBoxFollowingNamesItAndOpensSourcesPage() throws {
        let app = launch("read", extra: ["-openAdd", "-addAddress", "oaknotes.example"])
        XCTAssertTrue(app.textFields["blygAddressField"].waitForExistence(timeout: 10))
        app.buttons["confirmAddButton"].tap()
        let missing = app.descendants(matching: .any)["manageMissing"]
        XCTAssertTrue(missing.waitForExistence(timeout: 10), "the missing box is named:\n\(app.debugDescription)")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "needs the box")).firstMatch.exists)
        XCTAssertTrue(app.links["Open Studio's Sources page"].exists || app.buttons["Open Studio's Sources page"].exists)
    }

    @MainActor
    func testUnfollowingInStudioWarnsItLeavesEveryDevice() throws {
        let app = launch("manage", extra: ["-openBlygs"])
        let row = app.buttons["blygRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.swipeLeft()
        app.buttons["Unfollow"].firstMatch.tap()
        let warning = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Studio keeps it in its trash for 30 days")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5), "it says what Studio does:\n\(app.debugDescription)")
    }

    @MainActor
    func testTheTokenExplainerListsStudiosBoxesInOrderAndTheConnectedScreenSaysWhatIsOff() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-openBlyg"]
        app.launch()
        let start = app.buttons["startConnectButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let scopes = ["owner:read", "owner:private", "owner:draft", "owner:publish", "owner:manage", "reading:state", "owner:editorial"]
        var last: CGFloat = -1
        for scope in scopes {
            let box = app.descendants(matching: .any)["box-\(scope)"]
            XCTAssertTrue(box.waitForExistence(timeout: 5), "\(scope) is explained")
            XCTAssertGreaterThan(box.frame.minY, last, "\(scope) comes after the one before it: Studio's order")
            last = box.frame.minY
        }
        XCTAssertTrue(app.descendants(matching: .any)["openAccessPage"].exists, "a button opens Studio's access page")
        app.terminate()

        // Connected with a token that can't follow: its page says until when it works, and what is on and off.
        let connected = launch("read", token: token(endingIn: 30))
        connected.buttons["blygsButton"].tap()
        let mine = connected.buttons["connectedBlyg"]
        XCTAssertTrue(mine.waitForExistence(timeout: 15), connected.debugDescription)
        mine.tap()
        let until = connected.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "This token works until")).firstMatch
        XCTAssertTrue(until.scrollIntoView(in: connected), connected.debugDescription)
        for (part, state) in [("feeds", "On"), ("posting", "On"), ("following", "Off"), ("private", "Off")] {
            let row = connected.descendants(matching: .any)["connected-\(part)"]
            XCTAssertTrue(row.scrollIntoView(in: connected), "\(part) is listed")
            XCTAssertTrue(row.label.hasSuffix(", \(state)"), "\(part): \(row.label)")
        }
    }

    @MainActor
    func testDisconnectingOffersToKeepFollowingTheSameBlygsOnThisPhone() throws {
        let app = launch("manage")
        XCTAssertTrue(app.buttons["feedPicker"].waitForExistence(timeout: 15))
        app.buttons["blygsButton"].tap()
        app.buttons["connectedBlyg"].tap()
        let disconnect = app.buttons["disconnectButton"]
        XCTAssertTrue(disconnect.scrollIntoView(in: app), app.debugDescription)
        disconnect.tap()
        let keep = app.buttons["disconnectKeep"].firstMatch // iOS 27 shows the dialog's button twice in the tree
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "it asks first:\n\(app.debugDescription)")
        keep.tap()
        // Studio's list holds a blyg the phone can reach and a feed that no longer answers, which is named.
        let note = app.descendants(matching: .any)["keptNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(note.label.contains("Small Radio"), note.label)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let following = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Following 2 blygs")).firstMatch
        XCTAssertTrue(following.waitForExistence(timeout: 10), "the phone reads on its own again:\n\(app.debugDescription)")
        XCTAssertFalse(app.buttons["feedPicker"].exists)
    }

    @MainActor
    func testATokenThatEndsSoonIsWarnedAboutInTheFeed() throws {
        let app = launch("manage", token: token(endingIn: 3))
        let warning = app.descendants(matching: .any)["tokenEndsSoon"]
        XCTAssertTrue(warning.waitForExistence(timeout: 15), "within five days of its end, the feed says so:\n\(app.debugDescription)")
        app.terminate()

        let far = launch("manage", token: token(endingIn: 20))
        XCTAssertTrue(far.buttons["feedPicker"].waitForExistence(timeout: 15))
        XCTAssertFalse(far.descendants(matching: .any)["tokenEndsSoon"].exists, "twenty days out, nothing is said")
        far.terminate()

        let ended = launch("manage", token: token(endingIn: -1))
        XCTAssertTrue(ended.descendants(matching: .any)["tokenEnded"].waitForExistence(timeout: 15), "an ended token offers to connect again")
        XCTAssertTrue(ended.buttons.matching(identifier: "timelineRow").firstMatch.waitForExistence(timeout: 10), "saved posts stay readable")
    }

    @MainActor
    func testTheDevicesOwnFollowsMoveToStudioBeforeTheOldListGoes() throws {
        let app = launch("manage", extra: ["-seedFeed", "https://feeds.example/feed.xml"])
        let banner = app.buttons["migrationBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "the phone's own follow is offered to Studio:\n\(app.debugDescription)")
        banner.tap()
        XCTAssertTrue(app.buttons["migrationSave"].waitForExistence(timeout: 5), "a file is the other way out")
        XCTAssertTrue(app.buttons["migrationLater"].exists)
        app.buttons["migrationMove"].tap()
        XCTAssertTrue(app.buttons["migrationDone"].waitForExistence(timeout: 15), "it says what moved:\n\(app.debugDescription)")
        app.buttons["migrationDone"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "once moved, nothing is left to offer")
    }

    @MainActor
    func testSettingsExportsTheListInUse() throws {
        let app = launch("manage", extra: ["-openSettings"])
        let export = app.buttons["exportFollowsButton"]
        for _ in 0..<6 where !export.isHittable { app.swipeUp() }
        XCTAssertTrue(export.waitForExistence(timeout: 15) && export.isHittable, "Export follows is in Settings:\n\(app.debugDescription)")
    }
}
