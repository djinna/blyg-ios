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

    /// The owner's own post, whose version only the whole post carries, and Studio's first answer for it whole fails:
    /// Reply says why it's off and offers to try again, and turns on only once the version is read.
    @MainActor
    func testReplyToTheOwnersOwnPostSaysWhyItWaitsAndTriesAgain() throws {
        let app = launch("manage")
        let picker = app.buttons["feedPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 15), app.debugDescription)
        picker.tap()
        app.buttons["Picks"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'timelineRow' AND label CONTAINS 'My own post in Picks'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let why = app.descendants(matching: .any)["replyNeedsWholePost"]
        XCTAssertTrue(why.waitForExistence(timeout: 15), "it says why Reply is off:\n\(app.debugDescription)")
        let reply = app.buttons["replyButton"]
        XCTAssertFalse(reply.isEnabled, "no reply without the post's version")
        app.buttons["retryWholePost"].tap()
        XCTAssertTrue(why.waitForNonExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(reply.isEnabled, "the version is read, so Reply is on:\n\(app.debugDescription)")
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
        app.buttons["confirmAddButton"].tap() // looks it up again: only the button beside what was found follows it
        XCTAssertTrue(found.waitForExistence(timeout: 10))
        XCTAssertFalse(field.waitForNonExistence(timeout: 2), "nothing was followed:\n\(app.debugDescription)")
        app.buttons["studioFollowButton"].tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "confirming follows it and closes the sheet")
    }

    /// The address changed while Studio was still looking up the one before: its answer isn't offered beside the new address.
    @MainActor
    func testAnAnswerForAnAddressNoLongerInTheFieldIsNotOffered() throws {
        let app = launch("manage", extra: ["-openAdd", "-addAddress", "slow.example"])
        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let add = app.buttons["confirmAddButton"]
        add.tap()
        field.typeText("x")
        XCTAssertFalse(add.exists, "Studio is still looking")
        let found = app.staticTexts["studioFound"]
        XCTAssertTrue(add.waitForExistence(timeout: 15), "Studio has answered:\n\(app.debugDescription)")
        XCTAssertFalse(found.waitForExistence(timeout: 2), "the answer was for another address:\n\(app.debugDescription)")
        add.tap()
        XCTAssertTrue(found.waitForExistence(timeout: 15), "the address in the field is looked up when asked:\n\(app.debugDescription)")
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

    /// Disconnects the Studio from its page, and says whether the phone is back to reading the blyg and the feed it followed.
    @MainActor
    private func phoneHasItsOwnListAfterDisconnecting(_ app: XCUIApplication) -> Bool {
        app.buttons["blygsButton"].tap()
        app.buttons["connectedBlyg"].tap()
        let disconnect = app.buttons["disconnectButton"]
        XCTAssertTrue(disconnect.scrollIntoView(in: app), app.debugDescription)
        disconnect.tap()
        app.buttons["disconnectPlain"].firstMatch.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        return app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Following 2 blygs")).firstMatch.waitForExistence(timeout: 10)
    }

    /// Jenna, 2026-12-21: "The phone uses Studio's list while connected, without deleting its own follows."
    @MainActor
    func testThePhonesOwnFollowsAreAddedToStudioAndStayOnThePhone() throws {
        let app = launch("manage", extra: ["-seedFeed", "https://feeds.example/feed.xml"])
        let banner = app.buttons["offerBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "the phone's own follow is offered to Studio:\n\(app.debugDescription)")
        banner.tap()
        XCTAssertTrue(app.buttons["offerAdd"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["offerAdd"].tap()
        XCTAssertTrue(app.buttons["offerDone"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["1 added to your Studio."].exists, "it says what was added:\n\(app.debugDescription)")
        app.buttons["offerDone"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "once added, nothing is left to offer")
        XCTAssertTrue(phoneHasItsOwnListAfterDisconnecting(app), "the phone's own list is as it was:\n\(app.debugDescription)")
    }

    /// A follow the Studio makes at another address than the one asked for leaves the Studio's list without the phone's follow:
    /// the sheet says so, and the follow is still offered. The fixture Studio follows Oak Notes when asked for Reply Notes.
    @MainActor
    func testAFollowStudioMakesAtAnotherAddressStaysOffered() throws {
        let app = launch("manage", extra: ["-seedFeed", "https://replies.example/"])
        let banner = app.buttons["offerBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 15), app.debugDescription)
        banner.tap()
        XCTAssertTrue(app.buttons["offerAdd"].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["offerAdd"].tap()
        XCTAssertTrue(app.buttons["offerDone"].waitForExistence(timeout: 15), app.debugDescription)
        let notListed = app.descendants(matching: .any)["offerNotListed"]
        XCTAssertTrue(notListed.exists && notListed.label.contains("Reply Notes"), "it names what stays on offer:\n\(app.debugDescription)")
        app.buttons["offerDone"].tap()
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "still offered once the sheet is closed:\n\(app.debugDescription)")
        XCTAssertTrue(phoneHasItsOwnListAfterDisconnecting(app), "the phone's own list is as it was:\n\(app.debugDescription)")
    }

    /// Saving the follows as a file, or starting to and cancelling, changes nothing else: they're still offered. Leaving them on
    /// the phone ends the offer, and putting it off ends it until the next launch.
    @MainActor
    func testThePhonesOwnFollowsCanBeSavedOrLeftAndStayOnThePhone() throws {
        let saved = try SavedFiles(named: "blyglet-follows")
        saved.remove()
        addTeardownBlock { saved.remove() }
        let app = launch("manage", extra: ["-seedFeed", "https://feeds.example/feed.xml"])
        let banner = app.buttons["offerBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 15), app.debugDescription)
        banner.tap()
        for button in ["Cancel", "Save"] {
            XCTAssertTrue(app.buttons["offerSave"].waitForExistence(timeout: 10), app.debugDescription)
            app.buttons["offerSave"].tap()
            let choice = app.navigationBars.buttons[button].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 15), "iOS asks where to save:\n\(app.debugDescription)")
            choice.tap()
            XCTAssertTrue(choice.waitForNonExistence(timeout: 15), app.debugDescription)
            XCTAssertTrue(app.staticTexts["https://feeds.example/feed.xml"].exists, "\(button) leaves it on offer:\n\(app.debugDescription)")
            XCTAssertEqual(saved.contents.count, button == "Save" ? 1 : 0)
        }
        let file = try XCTUnwrap(saved.contents["blyglet-follows.opml"], "a file with the extension other readers look for: \(saved.contents.keys)")
        XCTAssertTrue(file.contains(#"xmlUrl="https://feeds.example/feed.xml""#), file)
        app.buttons["offerLeave"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(phoneHasItsOwnListAfterDisconnecting(app), "the phone's own list is as it was:\n\(app.debugDescription)")
        app.terminate()

        let later = launch("manage", extra: ["-seedFeed", "https://feeds.example/feed.xml"])
        XCTAssertTrue(banner.waitForExistence(timeout: 15))
        banner.tap()
        later.buttons["offerLater"].tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "put off until the app opens again")
        XCTAssertTrue(phoneHasItsOwnListAfterDisconnecting(later), "the phone's own list is as it was:\n\(later.debugDescription)")
    }

    /// Export follows, saved through iOS's own sheet and read back: the Studio's follows while one is connected, though the
    /// phone still has a list of its own, and the phone's own follows without one.
    @MainActor
    func testSettingsExportsTheListInUse() throws {
        let saved = try SavedFiles(named: "blyglet-follows")
        saved.remove()
        addTeardownBlock { saved.remove() }
        let ownFeed = ["-seedFeed", "https://feeds.example/feed.xml", "-openSettings"]

        XCTAssertEqual(try exportedFeeds(launch("manage", extra: ownFeed), saved),
                       ["https://elsewhere.example/blyg/feed.xml", "https://smallradio.example/feed.xml"], "what the Studio follows")
        saved.remove()

        let alone = XCUIApplication()
        alone.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example"] + ownFeed
        alone.launch()
        XCTAssertEqual(try exportedFeeds(alone, saved), ["https://sample.example/feed.xml", "https://feeds.example/feed.xml"], "what the phone follows")
    }

    /// Exports from the Settings on screen, and answers with the addresses in the file that iOS saved.
    @MainActor
    private func exportedFeeds(_ app: XCUIApplication, _ saved: SavedFiles) throws -> [String] {
        let export = app.buttons["exportFollowsButton"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 15), app.debugDescription)
        for _ in 0..<6 where !export.isHittable { app.swipeUp() }
        export.tap()
        let save = app.navigationBars.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15), "iOS asks where to save:\n\(app.debugDescription)")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 15), app.debugDescription)
        let written = expectation(for: NSPredicate { _, _ in !saved.contents.isEmpty }, evaluatedWith: nil)
        wait(for: [written], timeout: 10)
        let file = try XCTUnwrap(saved.contents["blyglet-follows.opml"], "\(saved.contents.keys)")
        XCTAssertFalse(app.staticTexts["exportNote"].exists, "nothing to warn about")
        return file.matches(of: /xmlUrl="([^"]+)"/).map { String($0.1) }
    }
}

/// Files the test saved to On My iPhone in iOS's own save sheet. The simulator keeps them in a shared folder, which only the
/// test can read back: the app itself has no access to a file once it's saved.
private struct SavedFiles {
    let folder: URL
    let name: String

    init(named name: String) throws {
        self.name = name
        let device = try XCTUnwrap(ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"], "runs on a simulator")
        let groups = URL(filePath: device).appending(path: "Containers/Shared/AppGroup")
        folder = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil).first { group in
            let named = NSDictionary(contentsOf: group.appending(path: ".com.apple.mobile_container_manager.metadata.plist"))
            return named?["MCMMetadataIdentifier"] as? String == "group.com.apple.FileProvider.LocalStorage"
        }, "this simulator has no On My iPhone storage").appending(path: "File Provider Storage")
    }

    private var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix(name) }
    }
    var contents: [String: String] {
        Dictionary(uniqueKeysWithValues: files.compactMap { file in (try? String(contentsOf: file, encoding: .utf8)).map { (file.lastPathComponent, $0) } })
    }
    func remove() { files.forEach { try? FileManager.default.removeItem(at: $0) } }
}
