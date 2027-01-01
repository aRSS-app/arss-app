import Foundation
import Testing
@testable import aRSSPlayer

struct ShowNotesTests {
    private func texts(_ source: String) -> [String] { ShowNotes(source).lines.map(\.text) }

    @Test func readsParagraphsAndEmphasis() {
        let notes = ShowNotes("<p>Tea &amp; <strong>biscuits</strong>&nbsp;&#8230;</p>\n<p> </p><p>Two<br/>lines</p>")
        #expect(notes.lines.map(\.text) == ["Tea & biscuits …", "Two", "lines"])
        #expect(notes.lines.map(\.startsParagraph) == [true, true, false])
        #expect(notes.lines[0].spans.map(\.isBold) == [false, true, false])
    }

    @Test func readsLists() {
        let notes = ShowNotes("<h2>Links</h2><ul><li><p>One</p></li><li>Two<ol><li>Inner</li><li>Next</li></ol></li><li>Three</li></ul><p>After</p>")
        #expect(notes.lines.map(\.kind) == [.heading, .item(1, "•"), .item(1, "•"), .item(2, "1."), .item(2, "2."), .item(1, "•"), .text])
        #expect(notes.lines.map(\.text) == ["Links", "One", "Two", "Inner", "Next", "Three", "After"])
        #expect(notes.lines.last?.startsParagraph == true)
    }

    @Test func keepsOnlyWebLinks() {
        let notes = ShowNotes(#"<p><a href="https://example.com/?a=1&amp;b=2">Good</a> <a href='javascript:alert(1)'>Bad</a> <a href="arss-time:5">Fake</a> <a href="/x">Part</a></p>"#)
        let spans = notes.lines[0].spans.filter { $0.target != nil }
        #expect(spans == [.init(text: "Good", target: .web(URL(string: "https://example.com/?a=1&b=2")!))])
        #expect(notes.lines[0].text == "Good Bad Fake Part")
    }

    @Test func readsListsOfLinks() {
        let notes = ShowNotes(#"<p>Links:</p><p>One - <a href="https://www.example.com/one/">https://www.example.com/one/</a>\nTwo - <a href="https://example.com/2">Site</a> and\nmore</p>"#.replacingOccurrences(of: "\\n", with: "\n"))
        #expect(notes.lines.map(\.text) == ["Links:", "One - example.com/one", "Two - Site and more"])
        #expect(texts("<p>One - https://example.com/1\nTwo - https://example.com/2</p>") == ["One - example.com/1", "Two - example.com/2"])
        #expect(notes.lines[1].spans.last?.target == .web(URL(string: "https://www.example.com/one/")!))
    }

    @Test func leavesOutWhatIsNotText() {
        #expect(texts("<p>A<script>alert('<b>x</b>')</script><img src='https://example.com/pixel.gif'><!-- <p>hidden</p> --></p><style>p{}</style>") == ["A"])
        #expect(texts("") == [])
        #expect(texts("<p>Unfinished <a href=\"https://example.com\">link") == ["Unfinished link"])
    }

    @Test func plainTextKeepsItsLines() {
        let notes = ShowNotes("Hello\n\nSee https://example.com/a.\nBye")
        #expect(notes.lines.map(\.text) == ["Hello", "See example.com/a.", "Bye"])
        #expect(notes.lines.map(\.startsParagraph) == [true, true, false])
        #expect(notes.lines[1].spans[1] == .init(text: "example.com/a", target: .web(URL(string: "https://example.com/a")!)))
    }

    @Test func findsTimesInTheEpisode() {
        let notes = ShowNotes("<p>00:00 - Welcome\n07:16 - Numbers\n1:02:03 End</p><p>Quiz (12:30) and [99:59:59]</p><p>7:30pm start, or 8:15</p>", duration: 4000)
        #expect(notes.lines.map(\.text).prefix(3) == ["00:00 - Welcome", "07:16 - Numbers", "1:02:03 End"])
        let times = notes.lines.flatMap(\.spans).compactMap { if case .time(let time) = $0.target { time } else { nil } }
        #expect(times == [0, 436, 3723, 750])
        #expect(notes.lines[3].text == "Quiz (12:30) and [99:59:59]")
    }

    @Test func feedsGiveTheFullestNotes() throws {
        let feed = try Feed(data: Data("""
        <rss xmlns:content="http://purl.org/rss/1.0/modules/content/"><channel><title>Show</title><description>Not this</description>
        <item><title>A</title><guid>a</guid><content:encoded><![CDATA[<p>The whole thing</p>]]></content:encoded><description>Teaser</description><enclosure url="https://example.com/a.mp3"/></item>
        <item><title>B</title><guid>b</guid><enclosure url="https://example.com/b.mp3"/></item></channel></rss>
        """.utf8), url: URL(string: "https://example.com/feed")!)
        #expect(feed.notes == ["a": "<p>The whole thing</p>"])
    }
}
