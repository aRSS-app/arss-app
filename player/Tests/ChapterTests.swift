import AVFoundation
import Foundation
import Testing
@testable import aRSSPlayer

struct ChapterTests {
    @Test func readsAChaptersFile() throws {
        let chapters = try #require(Chapter.read(Data("""
        {"version": "1.2.0", "chapters": [
          {"startTime": 60.5, "title": " Middle ", "img": "http://example.com/a.jpg", "url": "https://example.com/more"},
          {"startTime": 0, "title": "Start", "url": "javascript:alert(1)"},
          {"startTime": 30, "title": "Only a picture", "toc": false},
          {"startTime": 60.5, "title": "Repeat"},
          {"startTime": -5, "title": "Before"}, {"title": "No time"}, {"startTime": "02:00"}
        ]}
        """.utf8)))
        #expect(chapters == [
            Chapter(start: 0, title: "Start"),
            Chapter(start: 60.5, title: "Middle", image: URL(string: "https://example.com/a.jpg"), link: URL(string: "https://example.com/more")),
            Chapter(start: 120, title: "Chapter 3"),
        ])
        // Some shows publish a file with only one, covering the whole episode.
        #expect(Chapter.read(Data(#"{"chapters":[{"startTime":0,"title":"All of it"}]}"#.utf8)) == [])
        #expect(Chapter.read(Data("<html>".utf8)) == nil)
        #expect(Chapter.read(Data("[]".utf8)) == nil)
    }

    @Test func readsChaptersInAFeed() throws {
        let feed = try Feed(data: Data("""
        <rss xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:psc="http://podlove.org/simple-chapters"><channel><title>Show</title>
        <item><title>A</title><guid>a</guid><enclosure url="https://example.com/a.mp3"/>
        <podcast:chapters url="https://example.com/a.json" type="application/json+chapters"/></item>
        <item><title>B</title><guid>b</guid><enclosure url="https://example.com/b.mp3"/>
        <psc:chapters version="1.2"><psc:chapter start="00:01:00.500" title="Two" href="https://example.com/two"/><psc:chapter start="0" title="One"/></psc:chapters></item>
        <item><title>C</title><guid>c</guid><enclosure url="https://example.com/c.mp3"/></item>
        </channel></rss>
        """.utf8), url: URL(string: "https://example.com/feed")!)
        #expect(feed.episodes.count == 3)
        #expect(feed.chapters == [
            "a": FeedChapters(file: URL(string: "https://example.com/a.json")),
            "b": FeedChapters(list: [Chapter(start: 0, title: "One"), Chapter(start: 60.5, title: "Two", link: URL(string: "https://example.com/two"))]),
        ])
    }

    @Test func findsAListInTheNotes() {
        let notes = ShowNotes("<p>Hello</p><p>00:00 - Welcome<br>(07:16) Numbers and <b>more</b><br>[1:02:03]: End</p><p>See you at 7:30pm</p>", duration: 4000)
        #expect(Chapter.list(in: notes) == [
            Chapter(start: 0, title: "Welcome"), Chapter(start: 436, title: "Numbers and more"), Chapter(start: 3723, title: "End"),
        ])
        // Too few, or out of order, is probably something else.
        #expect(Chapter.list(in: ShowNotes("01:00 One\n02:00 Two")).isEmpty)
        #expect(Chapter.list(in: ShowNotes("01:00 One\n03:00 Two\n02:00 Three")).isEmpty)
        #expect(Chapter.list(in: ShowNotes("See 1 (01:00)\nSee 2 (02:00)\nSee 3 (03:00)")).isEmpty)
    }

    @Test func readsMarksInTheAudio() async throws {
        let file = try #require(Bundle(for: Marker.self).url(forResource: "chapters", withExtension: "mp3"))
        #expect(await Chapter.read(AVURLAsset(url: file)) == [
            Chapter(start: 0, title: "Opening"), Chapter(start: 4, title: "Middle"), Chapter(start: 8, title: "Close"),
        ])
    }

    @MainActor @Test func keepsACopyForOffline() async {
        let temporary = TemporaryFolder(), url = URL(string: "https://example.com/a.json")!
        let online = ChapterFiles(folder: temporary.url) { _ in Data(#"{"chapters":[{"startTime":0,"title":"One"},{"startTime":60,"title":"Two"}]}"#.utf8) }
        #expect(online.saved(url) == nil)
        await online.keep(url)
        let offline = ChapterFiles(folder: temporary.url) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await offline.latest(url) == nil)
        #expect(offline.saved(url)?.map(\.title) == ["One", "Two"])
    }
}

private final class Marker {}
