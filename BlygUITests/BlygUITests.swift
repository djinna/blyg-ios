import XCTest

/// The main loop, offline: add a blyg, see its posts, open one.
/// The app serves the fictional blyg at sample.example from its DEBUG fixtures.
final class BlygUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testAddABlygAndOpenAPost() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary"]
        app.launch()

        let emptyAdd = app.buttons["emptyAddBlygButton"]
        XCTAssertTrue(emptyAdd.appears(within: 5), "empty state should offer to add a blyg")
        emptyAdd.tap()

        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.appears(within: 5))
        field.typeText("sample.example")
        app.buttons["confirmAddButton"].tap()

        let rows = app.buttons.matching(identifier: "timelineRow")
        XCTAssertTrue(rows.firstMatch.appears(within: 10), "posts should appear after adding")
        XCTAssertEqual(rows.count, 3, "two fragments and a thread; the withdrawn and unknown-kind items stay hidden")
        let end = app.descendants(matching: .any)["feedEnd"]
        XCTAssertTrue(end.scrollIntoView(in: app), "the feed has an end")
        XCTAssertTrue(end.label.contains("You're up to date") && end.label.contains("14 days"), "it says how far back it goes: \(end.label)")
        for _ in 1...3 where !rows.firstMatch.isHittable { app.swipeDown() }

        rows.firstMatch.tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.appears(within: 10), "the post page should open")
        // Web content reaches the accessibility tree a moment after the view appears, slowly on a busy simulator.
        let text = page.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "about pace")).firstMatch
        XCTAssertTrue(text.appears(within: 20), "the thread's own words should show:\n\(app.debugDescription)")

        // Connect the blyg with a token, then write and publish a post.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertFalse(app.buttons["composeButton"].exists, "no composer before connecting")
        app.buttons["blygsButton"].tap()
        // A blyg opens on its posts; connecting is in its details, folded away (most blygs you follow aren't yours).
        app.buttons["blygRow"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "blygPostRow").firstMatch.appears(within: 5), "a blyg opens on its posts")
        app.buttons["blygInfoButton"].tap()
        let startConnect = app.buttons["startConnectButton"]
        XCTAssertTrue(startConnect.appears(within: 5))
        XCTAssertFalse(app.secureTextFields["tokenField"].exists, "no token field until asked for")
        startConnect.tap()
        app.useToken()
        let tokenField = app.secureTextFields["tokenField"]
        XCTAssertTrue(tokenField.scrollIntoView(in: app), "the token field sits under the explainer")
        tokenField.tap()
        tokenField.typeText("fixture-token")
        app.buttons["connectButton"].tap()
        XCTAssertTrue(app.buttons["disconnectButton"].appears(within: 10), "a good token should connect")
        for _ in 1...3 { app.navigationBars.buttons.element(boundBy: 0).tap() } // details, posts, Your blygs

        let compose = app.buttons["composeButton"]
        XCTAssertTrue(compose.appears(within: 5), "connected: the composer is offered")
        compose.tap()
        let editor = app.textViews["composerText"]
        XCTAssertTrue(editor.appears(within: 5))
        editor.typeText("Hello from the UI test")
        app.buttons["postButton"].tap()
        XCTAssertTrue(compose.appears(within: 10), "the composer closes after posting")
        XCTAssertFalse(app.buttons["postButton"].exists)
    }

    /// A saved library that can't be read, nor its backup, used to look like a phone that had never followed anything.
    @MainActor
    func testAnUnreadableLibrarySaysSoInsteadOfLookingNew() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-unreadableLibrary"]
        app.launch()
        XCTAssertTrue(app.buttons["emptyAddBlygButton"].appears(within: 10), "adding a blyg is still at hand")
        XCTAssertTrue(app.staticTexts["Your saved blygs couldn't be read"].exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts["No blygs yet"].exists)
    }

    /// The main feed is a 14-day window. When nothing is that recent it says so, posting is still at hand,
    /// and the blyg's own page still lists every saved post. (`-feedNow` moves the app's "now" for the window.)
    @MainActor
    func testAQuietFeedSaysSoAndTheBlygsOwnPageStillHasEveryPost() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-feedNow", "2026-12-25T00:00:00Z"]
        app.launch()

        let end = app.descendants(matching: .any)["feedEnd"]
        XCTAssertTrue(end.appears(within: 10), "the feed shows, with its end line")
        XCTAssertTrue(end.label.contains("No posts in the last 14 days"), "an empty window says so: \(end.label)")
        XCTAssertEqual(app.buttons.matching(identifier: "timelineRow").count, 0)
        // The blyg is connected a moment after its posts arrive, so wait for it.
        XCTAssertTrue(app.buttons["composeButton"].appears(within: 10), "posting doesn't depend on recent posts")

        app.buttons["blygsButton"].tap()
        let row = app.buttons["blygRow"].firstMatch
        XCTAssertTrue(row.appears(within: 5))
        XCTAssertTrue(row.label.contains("3 posts"), "the count is of every saved post: \(row.label)")
        row.tap()
        let posts = app.buttons.matching(identifier: "blygPostRow")
        XCTAssertTrue(posts.firstMatch.appears(within: 5), "the blyg's own page lists its posts")
        XCTAssertEqual(posts.count, 3)
        let count = app.descendants(matching: .any)["blygPostsEnd"]
        XCTAssertTrue(count.scrollIntoView(in: app), "and ends with how many there are")
        XCTAssertEqual(count.label, "That's all 3 posts saved from this blyg.")
    }

    /// A blyg that publishes a blogroll (§11) offers to follow it, with no token. The fixture blogroll lists the second
    /// fixture blyg (twice), the blyg itself, a plain feed that answers and one nobody answers for.
    @MainActor
    func testFollowingABlygsBlogroll() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-openBlygPosts"]
        app.launch()
        // It's with the blyg's details, behind ⓘ, not above its posts.
        let info = app.buttons["blygInfoButton"]
        XCTAssertTrue(info.appears(within: 10), "the blyg's posts have an ⓘ button")
        XCTAssertFalse(app.buttons["blogrollButton"].exists, "the posts page is for reading")
        info.tap()
        let button = app.buttons["blogrollButton"]
        XCTAssertTrue(button.appears(within: 10), "the blyg's details offer its blogroll")
        button.tap()
        let confirm = app.buttons["Follow up to 3"].firstMatch
        XCTAssertTrue(confirm.appears(within: 5), "it asks first, counting the new ones:\n\(app.debugDescription)")
        confirm.tap()
        let note = app.staticTexts["blogrollNote"]
        let done = NSPredicate(format: "label CONTAINS %@", "Followed 1 blyg and 1 feed.")
        XCTAssertTrue(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: done, object: note)], timeout: 15) == .completed,
                      "it says what it followed: \(note.label)")
        XCTAssertTrue(note.label.contains("Couldn't follow: A plain feed"), "and what it couldn't, by name: \(note.label)")
    }

    /// A plain feed (spec §13.6) is followed like a blyg. Its entries are marked "rss", and one opens in Safari,
    /// outside the app, rather than as a post here.
    @MainActor
    func testAPlainFeedsEntryOpensInSafari() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "https://feeds.example/feed.xml"]
        app.launch()
        let row = app.buttons.matching(identifier: "timelineRow").firstMatch
        XCTAssertTrue(row.appears(within: 10), "the feed's entries are in the feed:\n\(app.debugDescription)")
        XCTAssertTrue(row.label.contains("rss"), "marked as a feed's: \(row.label)")
        XCTAssertTrue(row.label.contains("Notes on pressing flowers"), "newest first: \(row.label)")
        row.tap()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "it opened outside the app")
    }

    /// Before any blyg is connected, the feed offers once to connect your own; "Not now" puts it away for good.
    /// "Connect my blyg" asks for your blyg's address, then opens its connect steps.
    /// Add a blyg by name from blygger.com's directory (a fixture here), and the offer after a near miss.
    @MainActor
    func testFindingABlygByNameAndANearMiss() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary"]
        app.launch()

        let emptyAdd = app.buttons["emptyAddBlygButton"]
        XCTAssertTrue(emptyAdd.appears(within: 5))
        emptyAdd.tap()
        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.appears(within: 5))

        // A near miss: nothing answers at blyg.elsewhere.example, and there's a blyg at elsewhere.example/blyg/.
        field.typeText("blyg.elsewhere.example")
        app.buttons["confirmAddButton"].tap()
        let nearby = app.buttons["addNearbyButton"]
        XCTAssertTrue(nearby.appears(within: 10), "the blyg one domain up is offered:\n\(app.debugDescription)")
        XCTAssertTrue(nearby.label.contains("elsewhere.example/blyg"), nearby.label)

        // A name: "sam" finds Sample Notes by its author, and choosing it adds it.
        field.clearAndType("sam")
        let result = app.buttons.matching(identifier: "directoryResult").firstMatch
        XCTAssertTrue(result.appears(within: 10), "a listing matches:\n\(app.debugDescription)")
        XCTAssertTrue(result.label.contains("Sample Notes"), result.label)
        result.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the sheet closes once it's added")
        XCTAssertTrue(app.buttons.matching(identifier: "timelineRow").firstMatch.appears(within: 10))
    }

    @MainActor
    func testTheFeedOffersToConnectYourOwnBlyg() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-resetConnectNudge"]
        app.launch()
        let connect = app.buttons["nudgeConnectButton"]
        XCTAssertTrue(connect.appears(within: 10), "the feed offers to connect your own blyg")
        connect.tap()
        let field = app.textFields["blygAddressField"]
        XCTAssertTrue(field.appears(within: 5))
        field.typeText("sample.example")
        app.buttons["confirmAddButton"].tap()
        XCTAssertTrue(app.buttons["signInButton"].scrollIntoView(in: app), "it goes straight to the connect steps")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["nudgeDismissButton"].tap()
        XCTAssertFalse(app.buttons["nudgeConnectButton"].waitForExistence(timeout: 2), "Not now puts it away")
    }

    /// A reply quotes a passage picked from the post, with your words above it (the default) or below it.
    /// The post is the replying blyg's own, so its Studio can always quote it (`~own`), with no Studio list to ask.
    @MainActor
    func testQuotingAPassageInAReply() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-connectToken", "fixture-token",
                               "-openPost", "3t3t3t3t3t3t3t3t3t3t3t3t3t", "-openReply"]
        app.launch()
        let quote = app.buttons["quotePassageButton"]
        XCTAssertTrue(quote.appears(within: 15), "a reply to your own blyg's post offers a quote:\n\(app.debugDescription)")
        quote.tap()

        let text = app.textViews["passageText"]
        XCTAssertTrue(text.appears(within: 5), "the post's text opens to select in")
        let use = app.buttons["usePassageButton"]
        XCTAssertFalse(use.isEnabled, "nothing to quote until words are selected")
        // A long press selects a word, the way people select in text they can't edit. The first word, "Two".
        text.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 24, dy: 16)).press(forDuration: 1.0)
        let selected = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: use)],
                                      timeout: 5) == .completed
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "passage-picker"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(selected, "a selected word can be quoted:\n\(app.debugDescription)")
        use.tap()

        let card = app.otherElements["quoteCard"]
        XCTAssertTrue(card.appears(within: 5), "the passage shows as a quote")
        // The choice is remembered across launches, so set each side by tapping (a launch argument would pin it).
        let editor = app.textViews["composerText"]
        func quoteFirst(_ expected: Bool) -> Bool {
            let order = NSPredicate { _, _ in (card.frame.minY < editor.frame.minY) == expected }
            return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: order, object: nil)], timeout: 5) == .completed
        }
        app.buttons["Below the quote"].tap()
        XCTAssertTrue(quoteFirst(true), "words below: the quote comes first")
        let below = XCTAttachment(screenshot: app.screenshot())
        below.name = "quote-words-below"
        below.lifetime = .keepAlways
        add(below)
        app.buttons["Above the quote"].tap()
        XCTAssertTrue(quoteFirst(false), "words above: your words come first")
    }

    /// Settings is a gear in the feed (even before any blyg is followed) and in Your blygs (Jenna, 2026-11-29).
    @MainActor
    func testSettingsIsAGearInTheFeedAndInYourBlygs() throws {
        let empty = XCUIApplication()
        empty.launchArguments = ["-useFixtures", "-inMemoryLibrary"]
        empty.launch()
        XCTAssertTrue(empty.buttons["settingsButton"].appears(within: 10), "the first screen has the gear")
        empty.buttons["settingsButton"].tap()
        XCTAssertTrue(empty.navigationBars["Settings"].appears(within: 5))
        empty.terminate()

        let app = XCUIApplication()
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example"]
        app.launch()
        XCTAssertTrue(app.buttons["settingsButton"].appears(within: 10))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].appears(within: 5), "the feed's gear opens Settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["blygsButton"].tap()
        XCTAssertTrue(app.buttons["blygsSettingsButton"].appears(within: 5))
        app.buttons["blygsSettingsButton"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].appears(within: 5), "Your blygs' gear opens Settings")
    }

    /// Jenna, build 3: one tap switched the look, then further taps did nothing.
    @MainActor
    func testAppearanceSwitchesBackAndForth() throws {
        let app = XCUIApplication()
        // No "-appearance" launch argument: it would override every change the app saves.
        app.launchArguments = ["-useFixtures", "-inMemoryLibrary", "-seedBlyg", "sample.example", "-openSettings"]
        app.launch()
        let studio = app.buttons["appearance-studio"]
        let system = app.buttons["appearance-system"]
        XCTAssertTrue(studio.appears(within: 10))
        if !studio.isSelected { studio.tap() }
        XCTAssertTrue(studio.waitForSelected(), "start from Studio")
        for round in 1...3 {
            system.tap()
            XCTAssertTrue(system.waitForSelected(), "round \(round): System should be selected")
            XCTAssertFalse(studio.isSelected)
            studio.tap()
            XCTAssertTrue(studio.waitForSelected(), "round \(round): Studio should be selected")
            XCTAssertFalse(system.isSelected)
        }
    }
}

extension XCUIElement {
    /// `waitForExistence(timeout:)`, but it looks straight away. XCTest's own first look comes a second after the
    /// call, even when the element is already there, which added up to about a fifth of the suite's time.
    /// To check that something stays away, keep `XCTAssertFalse(….waitForExistence(timeout:))`.
    func appears(within timeout: TimeInterval) -> Bool {
        let deadline = Date.now + timeout
        while !exists {
            guard Date.now < deadline else { return false }
            RunLoop.current.run(until: .now + 0.1)
        }
        return true
    }

    /// Waits until the element is there and has stopped moving. For a button on one of iOS's own sheets, such as the one that
    /// asks where to save: while the sheet arrives, for about 1.2 s, it ignores taps, though its buttons are there already.
    /// XCTest waits for the app to be idle before a tap, but such a sheet belongs to another process.
    func settles(within timeout: TimeInterval) -> Bool {
        let deadline = Date.now + timeout
        var place = CGRect.null, since = Date.now
        while Date.now < deadline {
            let now = exists ? frame : .null
            if now.isNull || now != place {
                (place, since) = (now, .now)
            } else if Date.now.timeIntervalSince(since) >= 0.5 {
                return true
            }
            RunLoop.current.run(until: .now + 0.1)
        }
        return false
    }

    func waitForSelected(timeout: TimeInterval = 3) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: self)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }
}

extension XCUIElement {
    /// Empties a text field and types `text` into it.
    func clearAndType(_ text: String) {
        let current = value as? String ?? ""
        coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap() // the cursor at the end
        typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + text)
    }
}

extension XCUIElement {
    /// The token field sits under the long token explainer, and a list builds only the rows near the screen.
    func scrollIntoView(in app: XCUIApplication) -> Bool {
        _ = appears(within: 1) // often not there until the list scrolls, so don't wait long
        for _ in 0..<8 where !isHittable { app.swipeUp() }
        return exists && isHittable
    }
}
