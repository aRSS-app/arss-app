import Foundation
import Testing
@testable import aRSSPlayer

@MainActor
struct LibraryTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let temporary = TemporaryFolder()
    private var folder: URL { temporary.url }

    /// A tiny web: addresses and what they return.
    private func library(_ web: [String: String] = [:]) -> Library {
        Library(defaults: defaults, folder: folder) {
            guard let page = web[$0.absoluteString] else { throw URLError(.fileDoesNotExist) }
            return Data(page.utf8)
        }
    }

    private func feed(_ title: String, audio: Bool = true) -> String {
        let enclosure = audio ? #"<enclosure url="https://example.com/a.mp3" type="audio/mpeg"/>"# : ""
        return "<rss><channel><title>\(title)</title><item><title>One</title>\(enclosure)</item></channel></rss>"
    }

    @Test func startsWithHouseFinesseButOnlyOnce() {
        let first = library()
        #expect(first.shows.map(\.title) == ["House Finesse"])
        first.unfollow(first.shows[0])
        #expect(library().shows.isEmpty)
    }

    @Test func addsAShowAndRemembersIt() async throws {
        let library = library(["https://example.com/feed": feed("A show")])
        let added = try await library.add(" http://example.com/feed ")
        #expect(added.episodes.count == 1)
        #expect(self.library().shows.map(\.title) == ["A show", "House Finesse"])
        #expect(self.library().show(URL(string: "https://example.com/feed")!) != nil)
    }

    @Test func findsTheFeedFromAWebsite() async throws {
        let library = library([
            "https://example.com": """
            <html><link rel="stylesheet" href="/a.css"><link rel="alternate" type="application/rss+xml" href="/blog.xml">
            <LINK href='/podcast.xml?a=1&amp;b=2' type='application/rss+xml' rel='alternate'></html>
            """,
            "https://example.com/blog.xml": feed("Just a blog", audio: false),
            "https://example.com/podcast.xml?a=1&b=2": feed("The podcast"),
        ])
        let added = try await library.add("example.com")
        #expect(added.title == "The podcast")
        #expect(added.url.absoluteString == "https://example.com/podcast.xml?a=1&b=2")
    }

    @Test func refusesWhatItCannotFollow() async {
        let library = library(["https://example.com/blog": feed("Blog", audio: false), "https://example.com/page": "<html></html>"])
        func problem(_ address: String) async -> String? {
            do { try await library.add(address); return nil } catch { return error.localizedDescription }
        }
        #expect(await problem("nonsense") == "That isn't a web address.")
        #expect(await problem("https://PINECAST.com/feed/housefinesse/") == "You already follow House Finesse.")
        #expect(await problem("example.com/blog")?.hasPrefix("No podcast was found") == true)
        #expect(await problem("example.com/page")?.hasPrefix("No podcast was found") == true)
        #expect(await problem("example.com/missing") != nil)
        #expect(library.shows.count == 1)
    }

    @Test func importsOPMLWithoutRepeats() throws {
        let library = library()
        let opml = Data("""
        <opml version="2.0"><body><outline text="Folder">
        <outline type="rss" text="Beta &amp; co" xmlUrl="http://example.com/beta"/>
        <outline type="rss" title="Alpha" xmlurl="https://example.com/alpha"/>
        <outline type="rss" text="Again" xmlUrl="https://example.com/alpha/"/>
        <outline type="rss" text="HF" xmlUrl="https://pinecast.com/feed/housefinesse"/>
        <outline type="rss" text="Bad" xmlUrl="javascript:alert(1)"/>
        </outline></body></opml>
        """.utf8)
        #expect(try library.importOPML(opml) == 2)
        #expect(library.shows.map(\.title) == ["Alpha", "Beta & co", "House Finesse"])
        #expect(try library.importOPML(opml) == 0)
        #expect(throws: Library.Problem.self) { try library.importOPML(Data("<rss/>".utf8)) }
    }

    @Test(arguments: [
        ("feed://example.com/a", "https://example.com/a"), ("feed:https://example.com/a", "https://example.com/a"),
        ("HTTP://example.com/a", "https://example.com/a"), ("example.com/a?b=c", "https://example.com/a?b=c"),
        ("", nil), ("file:///etc/passwd", nil), ("two words.com", nil), ("me@example.com", nil),
    ] as [(String, String?)])
    func tidiesAddresses(text: String, expected: String?) {
        #expect(Library.address(text)?.absoluteString == expected)
    }
}
