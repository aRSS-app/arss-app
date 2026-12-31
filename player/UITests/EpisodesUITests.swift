import AVFoundation
import XCTest

/// Taps through the real app, with a local feed and a silent file so there's no network.
@MainActor
final class EpisodesUITests: XCTestCase {
    private func files() throws -> (feed: URL, media: URL) {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let media = folder.appending(path: "silence.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000 * 600))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: media, settings: format.settings).write(from: buffer)

        let items = ["First", "Second"].enumerated().map { index, title in
            """
            <item><title>\(title) episode</title><guid>\(UUID().uuidString)</guid>
            <pubDate>Thu, 0\(index + 1) Jan 2026 07:00:00 +0000</pubDate><itunes:duration>600</itunes:duration>
            <enclosure url="https://example.com/\(index).mp3" type="audio/mpeg"/></item>
            """
        }.joined()
        let feed = folder.appending(path: "feed.xml")
        try Data(#"<rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"><channel><title>Test show</title>\#(items)</channel></rss>"#.utf8).write(to: feed)
        return (feed, media)
    }

    private func row(_ title: String, _ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    func testChoosingAndSwitchingEpisodes() throws {
        let (feed, media) = try files()
        let app = XCUIApplication()
        let local = ["-feed", feed.absoluteString, "-media", media.absoluteString]
        // Hiding the remembered episode makes this look like a first launch.
        app.launchArguments = local + ["-episode", "none"]
        app.launch()

        XCTAssertTrue(row("Second episode", app).waitForExistence(timeout: 10))
        XCTAssertLessThan(row("Second episode", app).frame.minY, row("First episode", app).frame.minY, "Newest should come first")
        row("First episode", app).tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["First episode"].exists)
        app.buttons["Forward 30 seconds"].tap()

        app.buttons["Episodes"].tap()
        XCTAssertTrue(row("First episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("Playing now"))
        row("Second episode", app).tap()
        XCTAssertTrue(app.staticTexts["Second episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 5))

        app.buttons["Episodes"].tap()
        XCTAssertTrue(row("First episode", app).waitForExistence(timeout: 5))
        XCTAssertTrue(row("First episode", app).label.contains("left"), row("First episode", app).label)

        app.terminate()
        app.launchArguments = local
        app.launch()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "It should reopen paused")
        XCTAssertTrue(app.staticTexts["Second episode"].exists)
    }
}
