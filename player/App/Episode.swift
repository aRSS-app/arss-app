import Foundation

/// Something to play. Titles are for reading; the feed URL, GUID and media URL are what identify it.
struct Episode: Sendable {
    struct Show: Codable, Equatable, Sendable {
        var title: String
        var feed: URL
    }

    var show: Show
    var title: String
    var guid: String
    var url: URL
    /// Length according to the feed, used until the media itself has loaded.
    var duration: Double
    var artwork: URL?
}

extension Episode {
    /// Slice one plays a single hard-coded episode. Feeds and OPML come next.
    static let sample = Episode(
        show: .init(title: "House Finesse", feed: URL(string: "https://pinecast.com/feed/housefinesse")!),
        title: "HF355 with Andi King",
        guid: "https://pinecast.com/guid/fb35cca7-9cef-4668-a03b-6f92256bc2d0",
        url: URL(string: "https://op3.dev/e/pinecast.com/listen/fb35cca7-9cef-4668-a03b-6f92256bc2d0.mp3?source=rss&ext=asset.mp3")!,
        duration: 3723,
        artwork: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/Podcasts211/v4/fe/7a/ce/fe7ace4a-b88f-32f8-36da-ca9ec1ccc308/mza_4077162567133877975.jpg/600x600bb.jpg")
    )
}
