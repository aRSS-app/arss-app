import Foundation
import Testing
@testable import aRSSPlayer

struct ListeningTests {
    private let feed = URL(string: "https://example.com/feed")!
    private var london: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }

    private func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }

    /// An event so many seconds after nine on New Year's Eve, a Thursday.
    private func event(
        _ kind: ListeningEvent.Kind, _ after: Double, at position: Int, from: Int? = nil, speed: Double = 1,
        output: String = "speaker", guid: String = "a", feed: URL? = nil
    ) throws -> ListeningEvent {
        ListeningEvent(
            ts: try date("2026-12-31T09:00:00Z").addingTimeInterval(after), event: kind, reason: kind == .pause ? .tapped : nil,
            show: .init(title: "Show", feed: feed ?? self.feed),
            episode: .init(title: "Episode \(guid)", guid: guid, url: URL(string: "https://example.com/\(guid).mp3")!),
            from: from, position: position, duration: 1000, speed: speed, output: .init(name: "Sam's things", type: output)
        )
    }

    private func summary(_ events: [ListeningEvent], _ kind: Period.Kind = .week) throws -> ListeningSummary {
        ListeningSummary(events, in: Period(kind, containing: try date("2026-12-31T12:00:00Z"), calendar: london), calendar: london)
    }

    @Test func countsRealTimeAcrossJumpsAndSpeeds() throws {
        let events = [
            try event(.play, 0, at: 0),
            try event(.progress, 60, at: 60),
            try event(.skip, 100, at: 130, from: 100),
            try event(.speed, 120, at: 150, speed: 2),
            try event(.output, 150, at: 210, speed: 2, output: "bluetooth"),
            try event(.pause, 160, at: 230, speed: 2, output: "bluetooth"),
            // Moving around while paused isn't listening.
            try event(.seek, 200, at: 500, from: 230, speed: 2, output: "bluetooth"),
        ]
        let stretches = ListeningEvent.stretches(in: events)
        #expect(stretches.map { [$0.from, $0.to] } == [[0, 60], [60, 100], [130, 150], [150, 210], [210, 230]])
        #expect(Set(stretches.map(\.run)).count == 2)
        let summary = try summary(events)
        #expect(summary.total == 160)
        #expect(summary.speeds == [.init(id: "1×", seconds: 120), .init(id: "2×", seconds: 40)])
        #expect(summary.outputs == [.init(id: "speaker", seconds: 150), .init(id: "bluetooth", seconds: 10)])
    }

    @Test func aCrashOnlyLosesWhatCameAfterTheLastEvent() throws {
        let events = [
            try event(.play, 0, at: 0), try event(.progress, 120, at: 120),
            // Hours later, with no pause in between.
            try event(.play, 9000, at: 120), try event(.pause, 9030, at: 150),
            // And another episode straight after a crash.
            try event(.play, 9100, at: 150), try event(.play, 9200, at: 0, guid: "b"), try event(.pause, 9210, at: 10, guid: "b"),
        ]
        #expect(try summary(events).total == 160)
    }

    @Test func aPlaceThatMovesFasterThanTimeIsNotListening() throws {
        #expect(try summary([try event(.play, 0, at: 0), try event(.pause, 10, at: 900)]).total == 11)
    }

    @Test func addsUpDaysHoursShowsAndEpisodes() throws {
        let other = URL(string: "https://example.com/other")!
        let events = [
            // Over midnight in the week before, then the day before and the day itself.
            try event(.play, -3 * 86400 - 9 * 3600 - 60, at: 0), try event(.pause, -3 * 86400 - 9 * 3600 + 60, at: 120),
            try event(.play, -86400, at: 0), try event(.pause, -86400 + 100, at: 100),
            try event(.play, 0, at: 900), try event(.finished, 100, at: 1000),
            try event(.play, 3600, at: 0, guid: "b", feed: other), try event(.pause, 3900, at: 300, guid: "b", feed: other),
        ]
        let week = try summary(events)
        #expect(week.bars.map(\.seconds) == [0, 0, 100, 400, 0, 0, 0])
        #expect(week.hours[9] == 200)
        #expect(week.hours[10] == 300)
        #expect(week.shows.map(\.seconds) == [300, 200])
        #expect(week.shows.first?.id == other)
        #expect(week.episodes.map(\.title) == ["Episode b", "Episode a"])
        #expect(week.episodes.map(\.isFinished) == [false, true])
        #expect(week.episodes.map(\.reached) == [0.3, 1])

        let year = try summary(events, .year)
        #expect(year.bars.count == 12)
        #expect(year.bars.last?.seconds == 620)
    }

    @Test func movesThroughPeriods() throws {
        let january = Period(.month, containing: try date("2026-01-31T12:00:00Z"), calendar: london)
        #expect(january.bars.count == 31)
        #expect(january.moved(by: 1).bars.count == 28)
        #expect(january.moved(by: -1).interval.end == january.interval.start)
        // The clocks go forward in this week, and it still has seven days.
        #expect(Period(.week, containing: try date("2026-03-29T12:00:00Z"), calendar: london).bars.count == 7)
    }

    @Test func showsWhichPartsOfAnEpisodeWerePlayed() throws {
        let history = EpisodeHistory([
            try event(.play, 0, at: 0), try event(.progress, 100, at: 100),
            try event(.skip, 200, at: 185, from: 200), try event(.skip, 300, at: 315, from: 285),
            try event(.pause, 400, at: 415),
            try event(.play, 90000, at: 415), try event(.pause, 90085, at: 500),
        ])
        #expect(history.parts == [
            .init(from: 0, to: 185, plays: 1), .init(from: 185, to: 200, plays: 2),
            .init(from: 200, to: 285, plays: 1), .init(from: 315, to: 500, plays: 1),
        ])
        #expect(history.heard == 0.47)
        #expect(history.seconds == 485)
        #expect(history.sittings.map(\.events.count) == [2, 4])
        #expect(history.sittings.first?.parts == [.init(from: 415, to: 500, plays: 1)])
    }

    @Test func showsWhatWasHeardOfEachChapter() throws {
        func event(_ kind: ListeningEvent.Kind, _ after: Double, at position: Int, from: Int? = nil, in chapter: Int?) throws -> ListeningEvent {
            var event = try self.event(kind, after, at: position, from: from)
            event.chapter = chapter.map { .init(title: "Chapter \($0)", start: $0 * 100, end: $0 * 100 + 100) }
            return event
        }
        // All of 0, half of 1, past 2, then 3 twice.
        let events = [
            // Chapters weren't known until a few seconds in.
            try event(.play, 0, at: 0, in: nil), try event(.chapter, 5, at: 5, in: 0), try event(.chapter, 100, at: 100, in: 1),
            try event(.skip, 150, at: 300, from: 150, in: 3), try event(.skip, 250, at: 300, from: 400, in: 3), try event(.pause, 350, at: 400, in: 4),
        ]
        let summary = try summary(events)
        #expect(summary.total == 350)
        #expect(summary.chaptersInFull == 2)
        #expect(summary.chaptersInPart == 1)

        let logged = EpisodeHistory(events)
        #expect(logged.chapters.map(\.title) == ["Chapter 0", "Chapter 1", "Chapter 3", "Chapter 4"])
        // The feed's list also has the one that was skipped.
        let full = EpisodeHistory(events, chapters: (0..<5).map { Chapter(start: Double($0) * 100, title: "\($0)") })
        #expect(full.chapters.map(\.state) == [.full, .part, .skipped, .full, .ahead])
        #expect(full.chapters.map(\.isReplayed) == [false, false, false, true, false])
        #expect(full.chapters.last?.end == 1000)
    }

    @Test func exportsWithoutNamesOrChosenShows() throws {
        let secret = URL(string: "https://example.com/feed?auth=abc")!
        let events = [
            try event(.play, 0, at: 0), try event(.pause, 10, at: 10),
            try event(.play, 20, at: 0, guid: "s", feed: secret), try event(.pause, 30, at: 10, guid: "s", feed: secret),
        ]
        for format in ListeningExport.Format.allCases {
            let export = try ListeningExport(events, leavingOut: [secret], as: format)
            #expect(!export.text.contains("Sam"))
            #expect(!export.text.contains("auth"))
            #expect(!export.text.contains("s.mp3"))
        }
        let lines = try ListeningExport(events, leavingOut: [secret], as: .jsonLines).text.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].contains(#""output":{"name":"speaker","type":"speaker"}"#))
    }

    @Test func exportsUnbrokenListeningToGPodder() throws {
        let events = [
            try event(.play, 0, at: 5), try event(.progress, 60, at: 65), try event(.speed, 70, at: 75, speed: 2),
            try event(.skip, 80, at: 125, from: 95, speed: 2), try event(.pause, 90, at: 145, speed: 2),
        ]
        let export = try ListeningExport(events, leavingOut: [], as: .gPodder)
        let actions = try #require(try JSONSerialization.jsonObject(with: Data(export.text.utf8)) as? [[String: Any]])
        #expect(actions.map { $0["started"] as? Int } == [5, 125])
        #expect(actions.map { $0["position"] as? Int } == [95, 145])
        #expect(actions[0]["timestamp"] as? String == "2026-12-31T09:01:20")
        #expect(actions[0]["podcast"] as? String == "https://example.com/feed")
        #expect(actions[0]["total"] as? Int == 1000)
        #expect(export.count == 2)
    }

    @Test(arguments: [
        ("https://example.com/feed.xml", false),
        ("https://feeds.example.com/the-very-long-name-of-a-show-2026", false),
        ("https://example.com/rss/show?format=mp3", false),
        ("https://example.com/rss/show?auth=x", true),
        ("https://sam:pass@example.com/feed", true),
        ("https://example.com/feed/podcast/12/private/abc.rss", true),
        ("https://example.com/rss/8f14e45fceea167a5a36dedd4bea2543.xml", true),
        ("https://example.com/6F9619FF-8B86-D011-B42D-00C04FC964FF/feed", true),
    ])
    func spotsPrivateFeeds(address: String, isPrivate: Bool) throws {
        #expect(ListeningExport.looksPrivate(try #require(URL(string: address))) == isPrivate)
    }
}
