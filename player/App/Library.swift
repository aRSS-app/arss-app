import Foundation
import Observation

/// The shows the listener follows, in title order. Unfollowing never touches the listening log or saved places.
@MainActor @Observable
final class Library {
    typealias Fetch = @Sendable (URL) async throws -> Data

    enum Problem: LocalizedError {
        case notAnAddress, alreadyFollowed(String), noEpisodes, notOPML

        var errorDescription: String? {
            switch self {
            case .notAnAddress: "That isn't a web address."
            case .alreadyFollowed(let title): "You already follow \(title)."
            case .noEpisodes: "No podcast was found at that address. Try the show's feed address."
            case .notOPML: "That file isn't a list of podcasts in OPML format."
            }
        }
    }

    private struct Saved: Codable {
        var title: String
        var url: URL
    }

    private(set) var shows: [Subscription] = []
    let colours: ShowColours
    let artwork: Artwork
    let rules: QueueRules
    let chapterFiles: ChapterFiles
    /// Called when any show's episodes have loaded.
    @ObservationIgnored var onLoad: (() -> Void)?
    @ObservationIgnored var onUnfollow: ((URL) -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let fetch: Fetch

    init(
        defaults: UserDefaults = .standard,
        folder: URL = .cachesDirectory.appending(path: "Feeds"),
        fetch: @escaping Fetch = Library.download
    ) {
        self.defaults = defaults
        self.folder = folder
        self.fetch = fetch
        rules = QueueRules(defaults: defaults)
        colours = ShowColours(defaults: defaults, fetch: fetch)
        artwork = Artwork(folder: folder.appending(path: "Artwork"), fetch: fetch)
        chapterFiles = ChapterFiles(folder: folder.appending(path: "Chapters"), fetch: fetch)
        // Only a first launch starts with House Finesse: once saved, an empty list stays empty.
        let saved = defaults.data(forKey: "shows").flatMap { try? JSONDecoder().decode([Saved].self, from: $0) }
            ?? [Saved(title: "House Finesse", url: URL(string: "https://pinecast.com/feed/housefinesse")!)]
        shows = saved.map { subscription($0.title, $0.url) }
        sort()
    }

    nonisolated static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: url)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
        return data
    }

    func show(_ url: URL) -> Subscription? { shows.first { $0.url == url } }

    /// Follows a show from its feed address, or from a website that links to its feed.
    @discardableResult
    func add(_ text: String) async throws -> Subscription {
        guard let url = Self.address(text) else { throw Problem.notAnAddress }
        try refuseRepeat(of: url)
        let data = try await fetch(url)
        if let added = try await follow(url, data) { return added }
        for link in Self.feedLinks(in: data, from: url).prefix(5) {
            try refuseRepeat(of: link)
            if let data = try? await fetch(link), let added = try await follow(link, data) { return added }
        }
        throw Problem.noEpisodes
    }

    private func follow(_ url: URL, _ data: Data) async throws -> Subscription? {
        let new = subscription(url.host() ?? "Podcast", url)
        guard (try? await new.use(data)) != nil, !new.episodes.isEmpty else { return nil }
        // Checked again because another add may have finished while this one was loading.
        try refuseRepeat(of: url)
        shows.append(new)
        save()
        return new
    }

    /// Follows every new show in an OPML file, and returns how many that was. Feeds load when they're opened.
    func importOPML(_ data: Data) throws -> Int {
        let found = OPML.shows(in: data)
        guard !found.isEmpty else { throw Problem.notOPML }
        var added = 0
        for (title, address) in found {
            guard let url = Self.address(address), !shows.contains(where: { Self.same($0.url, url) }) else { continue }
            shows.append(subscription(title.isEmpty ? url.host() ?? address : title, url))
            added += 1
        }
        save()
        return added
    }

    /// Loads a show's feed, and its colour if that's new.
    func open(_ show: Subscription) async {
        await show.open()
        await colours.update(show)
    }

    /// Finds the colours of shows that haven't been opened yet, such as those just imported.
    func findColours() async {
        for show in shows where !colours.isKnown(show.url) {
            if Task.isCancelled { return }
            await open(show)
        }
    }

    /// Checks the shows that queue their own episodes for new ones.
    func openAutomatic() async {
        for rule in rules.all {
            if let show = show(rule.feed) { await open(show) }
        }
    }

    func unfollow(_ show: Subscription) {
        shows.removeAll { $0 === show }
        rules[show.url] = nil
        onUnfollow?(show.url)
        show.forget()
        save()
    }

    /// Also called when a feed changes its title.
    func save() {
        sort()
        defaults.set(try? JSONEncoder().encode(shows.map { Saved(title: $0.title, url: $0.url) }), forKey: "shows")
    }

    private func sort() {
        shows.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func subscription(_ title: String, _ url: URL) -> Subscription {
        let new = Subscription(title: title, url: url, folder: folder, fetch: fetch)
        new.onLoad = { [weak self] in self?.onLoad?() }
        return new
    }

    private func refuseRepeat(of url: URL) throws {
        if let show = shows.first(where: { Self.same($0.url, url) }) { throw Problem.alreadyFollowed(show.title) }
    }

    // MARK: Addresses

    /// Tidies a typed or imported address. iOS refuses plain http, and nearly every feed answers on https.
    nonisolated static func address(_ text: String) -> URL? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scheme in ["feed://", "http://", "https://", "feed:"] where text.lowercased().hasPrefix(scheme) {
            text.removeFirst(scheme.count)
            // Some links are written feed:https://…
            if scheme == "feed:" { return address(text) }
            break
        }
        guard let url = URL(string: "https://\(text)"), let host = url.host(), host.contains("."), url.user() == nil else { return nil }
        return url
    }

    private static func same(_ a: URL, _ b: URL) -> Bool {
        func key(_ url: URL) -> String {
            let path = url.path().hasSuffix("/") ? String(url.path().dropLast()) : url.path()
            return "\(url.host()?.lowercased() ?? "")\(path)?\(url.query() ?? "")"
        }
        return key(a) == key(b)
    }

    /// The feeds a web page says it has, from its `<link rel="alternate">` tags.
    static func feedLinks(in data: Data, from page: URL) -> [URL] {
        let html = String(decoding: data.prefix(500_000), as: UTF8.self)
        return html.matches(of: /<link\b[^>]*>/.ignoresCase()).compactMap { match in
            guard match.output.localizedCaseInsensitiveContains("application/rss+xml"),
                  let href = match.output.firstMatch(of: /href\s*=\s*["']([^"']+)["']/.ignoresCase())?.output.1,
                  let link = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: page) else { return nil }
            return address(link.absoluteString)
        }
    }
}

/// Reads the shows out of an OPML file, the format podcast apps use to exchange subscriptions.
enum OPML {
    static func shows(in data: Data) -> [(title: String, address: String)] {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() ? reader.shows : []
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var shows: [(title: String, address: String)] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            // Folders are outlines too, but only feeds have an address. Its case varies between apps.
            guard name.lowercased() == "outline",
                  let address = attributes.first(where: { $0.key.lowercased() == "xmlurl" })?.value else { return }
            shows.append((attributes["text"] ?? attributes["title"] ?? "", address))
        }
    }
}
