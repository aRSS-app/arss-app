import AVFoundation
import XCTest

/// Taps through the real app, with a local feed and a silent file so there's no network.
@MainActor
final class ShowsUITests: XCTestCase {
    /// A folder of feeds named after the end of their address, plus something to play.
    private func fixtures() throws -> (folder: URL, media: URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let media = folder.appending(path: "silence.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000 * 600))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: media, settings: format.settings).write(from: buffer)
        try feed("House Finesse", ["First", "Second"]).write(to: folder.appending(path: "housefinesse"))
        try feed("Another show", ["Other"]).write(to: folder.appending(path: "another"))
        return (folder, media)
    }

    private func feed(_ show: String, _ titles: [String]) -> Data {
        let items = titles.enumerated().map { index, title in
            """
            <item><title>\(title) episode</title><guid>\(title)</guid>
            <pubDate>Thu, 0\(index + 1) Jan 2026 07:00:00 +0000</pubDate>
            <description>&lt;p&gt;About \(title) with a &lt;a href="https://example.com"&gt;link&lt;/a&gt;&lt;/p&gt;&lt;p&gt;05:00 Middle&lt;/p&gt;</description><itunes:duration>600</itunes:duration>
            <enclosure url="https://example.com/\(index).mp3" type="audio/mpeg"/></item>
            """
        }.joined()
        return Data(#"<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>\#(show)</title>\#(items)</channel></rss>"#.utf8)
    }

    private func launch() throws -> XCUIApplication {
        let (folder, media) = try fixtures()
        let app = XCUIApplication()
        // The app keeps its own files in there too.
        addTeardownBlock { @MainActor in
            app.terminate()
            try FileManager.default.removeItem(at: folder)
        }
        app.launchArguments = ["-fixtures", folder.absoluteString, "-media", media.absoluteString]
        app.launch()
        return app
    }

    private func row(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    func testChoosingAndSwitchingEpisodes() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        XCTAssertLessThan(row("Second episode", app).frame.minY, row("First episode", app).frame.minY, "Newest should come first")
        row("First episode", app).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["First episode"].exists)
        XCTAssertGreaterThan(app.staticTexts["First episode"].frame.minY, app.frame.height * 0.45, "The artwork should fill the top half")
        app.buttons["Forward 30 seconds"].tap()

        // The buttons along the bottom, in order and on one row, even with a longer speed.
        app.buttons["Speed, 1×"].tap()
        app.buttons["1.2×"].tap()
        let bottom = [app.buttons["Shows"], app.buttons["Speed, 1.2×"], app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Output, '")).firstMatch, app.buttons["Listening log"]]
        for button in bottom { XCTAssertTrue(button.waitForExistence(timeout: 5), button.debugDescription) }
        for (left, right) in zip(bottom, bottom.dropFirst()) {
            XCTAssertLessThanOrEqual(left.frame.maxX, right.frame.minX)
            XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 2)
        }

        // It opens on the show that's playing.
        app.buttons["Shows"].tap()
        XCTAssertTrue(row("First episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("Playing now"))
        row("Second episode", app).tap()
        XCTAssertTrue(app.staticTexts["Second episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))

        app.buttons["Shows"].tap()
        XCTAssertTrue(row("First episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("left"), row("First episode", app).label)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "It should reopen paused")
        XCTAssertTrue(app.staticTexts["Second episode"].exists)
    }

    func testQueuePlaysTheNextEpisode() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        app.buttons["Add First episode to the queue"].tap()
        XCTAssertTrue(app.buttons["Remove First episode from the queue"].waitForExistence(timeout: 5))
        row("Second episode", app).tap()

        // The queue is still there after reopening.
        XCTAssertTrue(app.buttons["Queue, 1, next: First episode"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["Queue, 1, next: First episode"].tap()
        XCTAssertTrue(row("First episode", app).waitForExistence(timeout: 5))
        app.swipeDown(velocity: .fast)

        app.buttons["Play"].tap()
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(app.staticTexts["First episode"].waitForExistence(timeout: 10), "It should move on to the queued episode")
        XCTAssertTrue(app.buttons["Pause"].exists)
        XCTAssertTrue(app.buttons["Queue, empty"].exists)

        // The finished one is marked as played, and can be queued again from its menu.
        app.buttons["Shows"].tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("Second episode", app).label.contains("Played"), row("Second episode", app).label)
        XCTAssertFalse(app.buttons["Add Second episode to the queue"].exists)
        row("Second episode", app).press(forDuration: 1.2)
        app.buttons["Add to queue"].tap()
        XCTAssertTrue(app.buttons["Remove Second episode from the queue"].waitForExistence(timeout: 5))
    }

    func testAShowQueuesItsOwnEpisodes() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        app.buttons["Show options"].tap()
        app.buttons["Settings"].tap()
        let toggle = app.switches["Queue episodes automatically"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertFalse(row("Priority", app).exists)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(row("Priority", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("Play order", app).label.contains("Newest first"), row("Play order", app).label)
        row("Episodes to keep", app).tap()
        app.buttons["Latest 1"].tap()
        app.buttons["Done"].tap()

        // The older one has expired, but can still be queued by hand, ahead of the automatic one.
        XCTAssertTrue(app.buttons["Remove Second episode from the queue"].waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("Expired"), row("First episode", app).label)
        app.buttons["Add First episode to the queue"].tap()
        XCTAssertTrue(app.buttons["Remove First episode from the queue"].waitForExistence(timeout: 5))
        XCTAssertFalse(row("First episode", app).label.contains("Expired"))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("House Finesse", app).label.contains("Priority 1"), row("House Finesse", app).label)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Queue'")).firstMatch.tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("Placed by you"), row("First episode", app).label)
        XCTAssertFalse(row("Second episode", app).label.contains("Placed by you"))
        XCTAssertLessThan(row("First episode", app).frame.minY, row("Second episode", app).frame.minY)
    }

    func testDownloadsQueuedEpisodesAndClearsThemUp() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        func waitFor(_ title: String, _ condition: String) {
            let found = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND \(condition)", title)).firstMatch
            XCTAssertTrue(found.waitForExistence(timeout: 10), row(title, app).label)
        }

        // By hand.
        row("First episode", app).press(forDuration: 1.2)
        app.buttons["Download"].tap()
        waitFor("First episode", "label CONTAINS 'Downloaded'")
        row("First episode", app).press(forDuration: 1.2)
        app.buttons["Remove download"].tap()
        waitFor("First episode", "NOT label CONTAINS 'Downloaded'")

        // By itself, once queued.
        app.buttons["Show options"].tap()
        app.buttons["Settings"].tap()
        let toggle = app.switches["Download queued episodes"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.switches.firstMatch.tap()
        app.buttons["Done"].tap()
        app.buttons["Add First episode to the queue"].tap()
        waitFor("First episode", "label CONTAINS 'Downloaded'")
        XCTAssertFalse(row("Second episode", app).label.contains("Downloaded"))

        // It's still there while it plays, and gone once it's over and something else is playing.
        row("First episode", app).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        app.buttons["Shows"].tap()
        waitFor("First episode", "label CONTAINS 'Downloaded'")
        app.buttons["Add Second episode to the queue"].tap()
        waitFor("Second episode", "label CONTAINS 'Downloaded'")
        // On a show's page, pulling down refreshes instead of closing the sheet.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Add shows"].waitForExistence(timeout: 5))
        app.swipeDown(velocity: .fast)
        app.sliders.firstMatch.adjust(toNormalizedSliderPosition: 1)
        XCTAssertTrue(app.staticTexts["Second episode"].waitForExistence(timeout: 10))
        app.buttons["Shows"].tap()
        waitFor("First episode", "NOT label CONTAINS 'Downloaded'")
        waitFor("Second episode", "label CONTAINS 'Downloaded'")
    }

    func testDoubleTappingTheCover() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        app.buttons["Add First episode to the queue"].tap()
        row("Second episode", app).tap()
        XCTAssertTrue(app.buttons["Queue, 1, next: First episode"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["Show notes"].frame.midX, app.frame.midX, accuracy: 1)
        XCTAssertGreaterThan(app.buttons["Queue, 1, next: First episode"].frame.minX, app.buttons["Show notes"].frame.maxX)
        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)), right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.25))

        left.doubleTap()
        XCTAssertTrue(app.staticTexts["Nothing played before this"].waitForExistence(timeout: 2))
        right.doubleTap()
        XCTAssertTrue(app.staticTexts["First episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Queue, empty"].exists)
        right.doubleTap()
        XCTAssertTrue(app.staticTexts["Nothing in the queue"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["First episode"].exists)

        // Going back lines this one up to return to.
        left.doubleTap()
        XCTAssertTrue(app.staticTexts["Second episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Queue, 1, next: First episode"].exists)
        XCTAssertTrue(app.buttons["Pause"].exists)
    }

    func testTurningTheCoverOver() throws {
        let app = try launch()
        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 10))
        row("House Finesse", app).tap()
        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        let notes = app.textViews["Show notes text"]

        // Reading before playing.
        row("First episode", app).press(forDuration: 1.2)
        app.buttons["Show notes"].tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertTrue((notes.value as? String ?? "").contains("About First with a link"), notes.debugDescription)
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(notes.waitForNonExistence(timeout: 5))

        row("Second episode", app).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertFalse(notes.exists)
        app.buttons["Show notes"].tap()
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        XCTAssertTrue((notes.value as? String ?? "").contains("About Second"), notes.debugDescription)
        XCTAssertFalse(app.buttons["Show notes"].exists)

        // A time jumps there, and a sideways swipe turns it over and back.
        notes.links["05:00"].tap()
        XCTAssertTrue(app.sliders.matching(NSPredicate(format: "value BEGINSWITH '30'")).firstMatch.waitForExistence(timeout: 5), app.sliders.firstMatch.debugDescription)
        notes.swipeRight()
        XCTAssertTrue(app.buttons["Show notes"].waitForExistence(timeout: 5))
        XCTAssertFalse(notes.exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.25)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25)))
        XCTAssertTrue(notes.waitForExistence(timeout: 5))
        app.buttons["Show cover"].tap()
        XCTAssertTrue(app.buttons["Show notes"].waitForExistence(timeout: 5))
    }

    func testAddingAndUnfollowingShows() throws {
        let app = try launch()
        XCTAssertTrue(app.buttons["Add shows"].waitForExistence(timeout: 10))

        app.buttons["Add shows"].tap()
        app.buttons["Add by address"].tap()
        let field = app.textFields["Feed or website address"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("nonsense\n")
        XCTAssertTrue(app.staticTexts["That isn't a web address."].waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "example.com/another\n")

        // Adding a show opens it, and playing from it closes the list.
        XCTAssertTrue(row("Other episode", app).waitForExistence(timeout: 10))
        row("Other episode", app).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        app.buttons["Shows"].tap()
        XCTAssertTrue(app.buttons["Show options"].waitForExistence(timeout: 5))
        app.buttons["Show options"].tap()
        app.buttons["Unfollow"].tap()

        XCTAssertTrue(row("House Finesse", app).waitForExistence(timeout: 5))
        XCTAssertFalse(row("Another show", app).exists)
        row("House Finesse", app).swipeLeft()
        app.buttons["Unfollow"].tap()
        XCTAssertTrue(app.staticTexts["You don't follow any shows yet. Tap + to add one."].waitForExistence(timeout: 5))

        // Unfollowing doesn't stop what's playing.
        app.swipeDown(velocity: .fast)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
    }
}
