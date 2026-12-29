import Foundation
import Testing
@testable import aRSSPlayer

struct EventLogTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func event(_ ts: String, _ kind: ListeningEvent.Kind = .play) throws -> ListeningEvent {
        let episode = Episode.sample
        return ListeningEvent(
            ts: try Date(ts, strategy: .iso8601), event: kind, reason: kind == .pause ? .tapped : nil,
            show: episode.show, episode: .init(title: episode.title, guid: episode.guid, url: episode.url),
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
        {"duration":3723,"episode":{"guid":"https://pinecast.com/guid/fb35cca7-9cef-4668-a03b-6f92256bc2d0","title":"HF355 with Andi King","url":"https://op3.dev/e/pinecast.com/listen/fb35cca7-9cef-4668-a03b-6f92256bc2d0.mp3?source=rss&ext=asset.mp3"},"event":"pause","output":{"name":"AirPods","type":"bluetooth"},"position":1284,"reason":"tapped","show":{"feed":"https://pinecast.com/feed/housefinesse","title":"House Finesse"},"speed":1,"ts":"2026-12-25T12:37:00Z"}
        """#])
    }

    @Test func startsANewFileAtLocalMidnight() async throws {
        var london = Calendar(identifier: .gregorian)
        london.timeZone = try #require(TimeZone(identifier: "Europe/London"))
        let log = EventLog(folder: folder, calendar: london)
        // Half past midnight in British Summer Time is still the day before in UTC.
        #expect(log.file(for: try Date("2026-06-30T23:30:00Z", strategy: .iso8601)).lastPathComponent == "2026-07-01.jsonl")
    }
}
