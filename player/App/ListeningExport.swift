import Foundation

/// A copy of the log to give to someone or something else, without the parts that identify the listener.
struct ListeningExport: Sendable {
    enum Format: String, CaseIterable, Sendable {
        case jsonLines, gPodder

        var name: String { self == .jsonLines ? "Full log" : "gPodder" }
        var fileExtension: String { self == .jsonLines ? "jsonl" : "json" }
    }

    /// One of gPodder's episode actions.
    private struct Action: Encodable {
        var podcast: URL
        var episode: URL
        var device = "arss-player"
        var action = "play"
        var timestamp: String
        var started: Int
        var position: Int
        var total: Int
    }

    let text: String
    /// How many events or gPodder actions there are.
    let count: Int

    init(_ events: [ListeningEvent], leavingOut feeds: Set<URL>, as format: Format) throws {
        // Outputs are often named after their owner ("Sam's AirPods"), so only their type is kept.
        let events = events.filter { !feeds.contains($0.show.feed) }.map {
            var event = $0
            event.output.name = event.output.type
            return event
        }
        switch format {
        case .jsonLines:
            let encoder = EventLog.encoder()
            text = try events.map { String(decoding: try encoder.encode($0), as: UTF8.self) + "\n" }.joined()
            count = events.count
        case .gPodder:
            let runs = Dictionary(grouping: ListeningEvent.stretches(in: events), by: \.run).sorted { $0.key < $1.key }.map(\.value)
            let actions = runs.map { run in
                let (first, last) = (run[0], run[run.count - 1])
                return Action(
                    podcast: last.show.feed, episode: last.episode.url,
                    // UTC, written without a zone.
                    timestamp: String(last.end.formatted(.iso8601).dropLast()),
                    started: first.from, position: last.to, total: max(last.duration, last.to)
                )
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            text = String(decoding: try encoder.encode(actions), as: UTF8.self) + "\n"
            count = actions.count
        }
    }

    /// Whether an address seems to be one listener's own, as paid feeds have. It's a guess that would
    /// rather be wrong about a public feed: the listener can still choose to include it.
    static func looksPrivate(_ feed: URL) -> Bool {
        guard let parts = URLComponents(url: feed, resolvingAgainstBaseURL: false) else { return true }
        if parts.user != nil || parts.password != nil { return true }
        let keys = ["auth", "token", "key", "secret", "sig", "pass", "user", "email", "member", "subscriber"]
        let asks = (parts.queryItems ?? []).contains { item in
            keys.contains { item.name.lowercased().contains($0) } || isKey(item.value ?? "")
        }
        return asks || feed.pathComponents.contains { $0.lowercased() == "private" || isKey($0) }
    }

    /// Long, with letters and digits mixed up, and not words joined by hyphens.
    private static func isKey(_ text: String) -> Bool {
        let name = text.split(separator: ".").first.map(String.init) ?? text
        if UUID(uuidString: name) != nil { return true }
        return name.count >= 20 && !name.contains("-") && name.contains(where: \.isNumber) && name.contains(where: \.isLetter)
    }
}
