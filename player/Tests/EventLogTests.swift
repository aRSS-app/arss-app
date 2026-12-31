import Foundation
import Testing
@testable import aRSSPlayer

struct EventLogTests {
    private let temporary = TemporaryFolder()
    /// With a space in it, as the real one has.
    private var folder: URL { temporary.url.appending(path: "Listening log") }

    private func event(_ ts: String, _ kind: ListeningEvent.Kind = .play) throws -> ListeningEvent {
        return ListeningEvent(
            ts: try Date(ts, strategy: .iso8601), event: kind, reason: kind == .pause ? .tapped : nil,
            show: .init(title: "Show", feed: URL(string: "https://example.com/feed")!),
            episode: .init(title: "Episode", guid: "abc", url: URL(string: "https://example.com/abc.mp3")!),
            from: nil, position: 1284, duration: 3723, speed: 1, output: .init(name: "AirPods", type: "bluetooth")
        )
    }

    private func lines(_ file: URL) throws -> [Substring] {
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    }

    @Test func appendsOneLinePerEventEvenAfterReopening() async throws {
        let first = try event("2026-12-25T12:00:00Z"), second = try event("2026-12-25T12:37:00Z", .pause)
        let log = EventLog(folder: folder)
        try await log.append(first)
        try await EventLog(folder: folder).append(second)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let saved = try lines(log.file(for: first.ts)).map { try decoder.decode(ListeningEvent.self, from: Data($0.utf8)) }
        #expect(saved == [first, second])
    }

    @Test func writesTheDocumentedFields() async throws {
        let pause = try event("2026-12-25T12:37:00Z", .pause)
        let log = EventLog(folder: folder)
        try await log.append(pause)
        #expect(try lines(log.file(for: pause.ts)) == [#"""
        {"duration":3723,"episode":{"guid":"abc","title":"Episode","url":"https://example.com/abc.mp3"},"event":"pause","output":{"name":"AirPods","type":"bluetooth"},"position":1284,"reason":"tapped","show":{"feed":"https://example.com/feed","title":"Show"},"speed":1,"ts":"2026-12-25T12:37:00Z"}
        """#])
    }

    @Test func startsANewFileAtLocalMidnight() async throws {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let log = EventLog(folder: folder, calendar: london)
        // Half past midnight in British Summer Time is still the day before in UTC.
        #expect(log.file(for: try Date("2026-06-30T23:30:00Z", strategy: .iso8601)).lastPathComponent == "2026-07-01.jsonl")
    }

    @Test func readsDaysBackAndSkipsBrokenLines() async throws {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let log = EventLog(folder: folder, calendar: london)
        #expect(await log.events().isEmpty)
        #expect(await log.firstDay() == nil)
        let days = ["2026-12-01T12:00:00Z", "2026-12-24T12:00:00Z", "2026-12-25T12:00:00Z"]
        for day in days { try await log.append(event(day)) }
        try Data("{\"cut\": \"sho\n".utf8).write(to: folder.appending(path: "2026-12-26.jsonl"))

        #expect(await log.events().map { $0.ts.ISO8601Format() } == days)
        let christmas = try #require(london.dateInterval(of: .day, for: Date(days[2], strategy: .iso8601)))
        // The day before comes too, for anything still playing at midnight.
        #expect(await log.events(in: christmas).count == 2)
        #expect(await log.firstDay()?.ISO8601Format() == "2026-12-01T00:00:00Z")
    }
}
