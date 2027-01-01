import Foundation
import Testing
@testable import aRSSPlayer

private let address = URL(string: "https://example.com/feed")!

private func rss(_ items: String) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <rss xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" version="2.0"><channel>
    <title>Tea &amp; Biscuits</title>
    <itunes:image href="https://example.com/show.jpg"/>
    <image><title>Not the show title</title><url>https://example.com/other.jpg</url></image>
    \(items)
    </channel></rss>
    """.utf8)
}

struct FeedTests {
    @Test func readsAnEpisode() throws {
        let feed = try Feed(data: rss("""
        <item><title><![CDATA[One & only]]></title><guid isPermaLink="false">abc</guid>
        <pubDate>Thu, 31 Dec 2026 07:00:00 -0000</pubDate><itunes:duration>01:34:41</itunes:duration>
        <itunes:image href="https://example.com/one.jpg"/>
        <enclosure url="https://example.com/one.mp3?a=1&amp;b=2" type="audio/mpeg"/></item>
        """), url: address)
        #expect(feed.title == "Tea & Biscuits")
        #expect(feed.artwork?.absoluteString == "https://example.com/show.jpg")
        #expect(feed.episodes == [Episode(
            show: .init(title: "Tea & Biscuits", feed: address), title: "One & only", guid: "abc",
            url: URL(string: "https://example.com/one.mp3?a=1&b=2")!,
            published: Date(timeIntervalSince1970: 1_798_700_400), duration: 5681,
            artwork: URL(string: "https://example.com/one.jpg")
        )])
    }

    @Test func fillsGapsAndSkipsWhatCannotPlay() throws {
        let feed = try Feed(data: rss("""
        <item><title>Old</title><pubDate>Mon, 5 Jan 2026 07:00:00 GMT</pubDate><enclosure url="https://example.com/old.mp3" type="audio/mpeg"/></item>
        <item><title>New</title><guid>new</guid><pubDate>Tue, 06 Jan 2026 07:00:00 +0000</pubDate><enclosure url="https://example.com/new.mp3" type="audio/mpeg"/></item>
        <item><title>Repeat</title><guid>new</guid><enclosure url="https://example.com/repeat.mp3" type="audio/mpeg"/></item>
        <item><title>No audio</title><guid>text</guid></item>
        <item><title>Video</title><guid>video</guid><enclosure url="https://example.com/a.mp4" type="video/mp4"/></item>
        <item><title>Local file</title><guid>file</guid><enclosure url="file:///etc/passwd" type="audio/mpeg"/></item>
        """), url: address)
        #expect(feed.episodes.map(\.title) == ["New", "Old"])
        #expect(feed.episodes.last?.guid == "https://example.com/old.mp3")
        #expect(feed.episodes.last?.artwork?.lastPathComponent == "show.jpg")
        #expect(feed.episodes.last?.duration == 0)
    }

    @Test func usesThePlainImageWithoutACover() throws {
        let feed = try Feed(data: Data("""
        <rss><channel><title>Show</title><image><url>http://example.com/small.png?a=1&#038;b=2</url></image></channel></rss>
        """.utf8), url: address)
        #expect(feed.artwork?.absoluteString == "https://example.com/small.png?a=1&b=2")
    }

    @Test(arguments: [("95", 95.0), ("02:05", 125), ("1:00:01", 3601), ("", 0), ("soon", 0), ("1:-2", 0), ("nan", 0), ("1:2:3:4", 0)])
    func readsDurations(text: String, seconds: Double) {
        #expect(Feed.seconds(text) == seconds)
    }

    @Test func refusesAWebPage() {
        #expect(throws: Feed.NotAPodcast.self) { try Feed(data: Data("<html><body>Hello</body></html>".utf8), url: address) }
        #expect(throws: Feed.NotAPodcast.self) { try Feed(data: Data("nope".utf8), url: address) }
    }

    @MainActor @Test func keepsTheLastCopyWhenTheFeedCannotBeReached() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = rss(#"<item><title>Kept</title><enclosure url="https://example.com/a.mp3" type="audio/mpeg"/></item>"#)
        let first = Subscription(title: "Show", url: address, folder: folder) { _ in data }
        await first.open()
        #expect(first.problem == nil)

        let offline: Library.Fetch = { _ in throw URLError(.notConnectedToInternet) }
        let second = Subscription(title: "Show", url: address, folder: folder, fetch: offline)
        await second.open()
        #expect(second.title == "Tea & Biscuits")
        #expect(second.episodes.map(\.title) == ["Kept"])
        #expect(second.episodes.first?.show.feed == address)
        #expect(second.problem != nil)

        second.forget()
        let third = Subscription(title: "Show", url: address, folder: folder, fetch: offline)
        await third.open()
        #expect(third.episodes.isEmpty)
    }
}
