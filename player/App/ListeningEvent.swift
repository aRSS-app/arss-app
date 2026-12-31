import Foundation

/// One line of the listening log. The format is described in docs/podcast-player.md.
struct ListeningEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case play, pause, seek, skip, speed, output, finished
        /// Written every couple of minutes while playing, so a crash loses little.
        case progress
        /// Playing on into the next chapter.
        case chapter
    }

    enum PauseReason: String, Codable, Sendable {
        case tapped
        /// A call, Siri, an alarm or another app. iOS doesn't say which.
        case interrupted
        case outputDisconnected = "output_disconnected"
        case failed
        /// Another episode was chosen while this one was playing.
        case switched
    }

    struct EpisodeID: Codable, Equatable, Sendable {
        var title: String
        var guid: String
        var url: URL
    }

    /// The chapter an event happened in. In full, so the log makes sense without the feed. Times are in seconds.
    struct ChapterID: Codable, Hashable, Sendable {
        var title: String
        var start: Int
        var end: Int
    }

    struct Output: Codable, Equatable, Sendable {
        var name: String
        var type: String
    }

    var ts: Date
    var event: Kind
    var reason: PauseReason?
    var show: Episode.Show
    var episode: EpisodeID
    /// Where a seek or skip started. `position` is where it landed.
    var from: Int?
    var position: Int
    var duration: Int
    var speed: Double
    var output: Output
    /// Nil if the episode has no chapters, or before the first.
    var chapter: ChapterID?
}
