import Foundation

/// A podcast feed, read from its RSS. Feeds are untrusted, so anything unusable is left out.
struct Feed: Equatable, Sendable {
    var title: String
    var artwork: URL?
    /// Newest first.
    var episodes: [Episode]
    /// Each episode's description as published, by GUID. Kept apart because they're long and episodes get saved in several places.
    var notes: [String: String]
    /// Where each episode's chapters are, by GUID.
    var chapters: [String: FeedChapters]

    struct NotAPodcast: LocalizedError {
        var errorDescription: String? { "That address isn't a podcast feed." }
    }

    /// `url` is the address subscribed to, which is what the listening log records.
    init(data: Data, url: URL) throws {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), let title = reader.title else { throw NotAPodcast() }
        let show = Episode.Show(title: title, feed: url)
        var seen: Set<String> = []
        self.title = title
        artwork = reader.artwork ?? reader.plainImage
        let artwork = artwork
        var notes: [String: String] = [:], chapters: [String: FeedChapters] = [:]
        episodes = reader.items
            .compactMap { item in
                guard let episode = item.episode(of: show, showArtwork: artwork) else { return nil }
                if notes[episode.guid] == nil, !item.notes.isEmpty { notes[episode.guid] = item.notes }
                if chapters[episode.guid] == nil, !item.chapters.isEmpty { chapters[episode.guid] = item.chapters }
                return episode
            }
            .filter { seen.insert($0.guid).inserted }
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        self.notes = notes
        self.chapters = chapters.mapValues { FeedChapters(file: $0.file, list: Chapter.tidy($0.list)) }
    }

    /// Seconds, or MM:SS, or HH:MM:SS.
    static func seconds(_ text: String) -> Double {
        let parts = text.split(separator: ":").map { Double($0) }
        guard (1...3).contains(parts.count), !parts.contains(where: { $0 == nil || !($0! >= 0 && $0! < 1e6) }) else { return 0 }
        return parts.reduce(0) { $0 * 60 + $1! }
    }

    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, d MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm:ss Z"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }
}

private struct FeedItem {
    var title = ""
    var guid = ""
    var published = ""
    var duration = ""
    var notes = ""
    var artwork: URL?
    var media: URL?
    var chapters = FeedChapters()

    func episode(of show: Episode.Show, showArtwork: URL?) -> Episode? {
        guard let media else { return nil }
        return Episode(
            show: show, title: title.isEmpty ? "Untitled episode" : title,
            guid: guid.isEmpty ? media.absoluteString : guid, url: media,
            published: Feed.date(published), duration: Feed.seconds(duration), artwork: artwork ?? showArtwork
        )
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    var title: String?
    var artwork: URL?
    /// RSS's own <image>, which is often tiny. Only used without a podcast cover.
    var plainImage: URL?
    var items: [FeedItem] = []
    private var path: [String] = []
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        // The parent matters: a channel's <image> has its own <title>, for example.
        switch (path.last, name) {
        case ("channel", "item"): items.append(FeedItem())
        case ("channel", "itunes:image"): artwork = image(attributes["href"])
        case ("item", "itunes:image"): items[items.count - 1].artwork = image(attributes["href"])
        case ("item", "enclosure"):
            let type = attributes["type"]?.lowercased() ?? ""
            if type.hasPrefix("audio/") || type.isEmpty || type == "application/octet-stream" {
                items[items.count - 1].media = web(attributes["url"])
            }
        case ("item", "podcast:chapters"): items[items.count - 1].chapters.file = image(attributes["url"])
        case ("psc:chapters", "psc:chapter") where path.dropLast().last == "item":
            guard let start = attributes["start"] else { break }
            items[items.count - 1].chapters.list.append(Chapter(
                start: Feed.seconds(start), title: attributes["title"] ?? "",
                image: image(attributes["image"]), link: attributes["href"].flatMap(Chapter.web)
            ))
        default: break
        }
        path.append(name)
        text = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        path.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (path.last, name) {
        case ("channel", "title"): title = value
        case ("image", "url") where path.dropLast().last == "channel": plainImage = image(value)
        case ("item", "title"): items[items.count - 1].title = value
        case ("item", "guid"): items[items.count - 1].guid = value
        case ("item", "pubDate"): items[items.count - 1].published = value
        // Feeds can have several versions, and the shorter ones are sometimes only a teaser.
        case ("item", "description"), ("item", "content:encoded"), ("item", "itunes:summary"):
            if value.utf8.count > items[items.count - 1].notes.utf8.count { items[items.count - 1].notes = value }
        case ("item", "itunes:duration"): items[items.count - 1].duration = value
        default: break
        }
        text = ""
    }

    /// iOS refuses plain http for anything but audio.
    private func image(_ text: String?) -> URL? { web(text).flatMap { Library.address($0.absoluteString) } }

    private func web(_ text: String?) -> URL? {
        guard let url = text.flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
              ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }
}
