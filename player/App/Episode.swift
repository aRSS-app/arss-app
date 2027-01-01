import Foundation

/// Something to play. Titles are for reading; the feed URL, GUID and media URL are what identify it.
struct Episode: Codable, Equatable, Identifiable, Sendable {
    struct Show: Codable, Equatable, Sendable {
        var title: String
        var feed: URL
    }

    var show: Show
    var title: String
    var guid: String
    var url: URL
    var published: Date?
    /// Length according to the feed, used until the media itself has loaded. Zero if the feed doesn't say.
    var duration: Double
    var artwork: URL?

    /// GUIDs are only unique within their own feed.
    var id: String { "\(show.feed.absoluteString) \(guid)" }
}
