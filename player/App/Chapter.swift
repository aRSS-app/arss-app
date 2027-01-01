import AVFoundation
import CryptoKit
import Foundation

/// A named part of an episode.
struct Chapter: Codable, Equatable, Sendable {
    /// In seconds.
    var start: Double
    var title: String
    var image: URL?
    var link: URL?

    /// Puts chapters in order and drops what can't be used. One alone is no use, and would hide a better list elsewhere. They come from feeds and files, so they're untrusted.
    static func tidy(_ chapters: [Chapter]) -> [Chapter] {
        // The log works in whole seconds, so two in the same one can't be told apart.
        var starts: Set<Double> = []
        let tidied = chapters
            .filter { $0.start.isFinite && $0.start >= 0 && starts.insert($0.start.rounded(.down)).inserted }
            .sorted { $0.start < $1.start }
            .prefix(1000).enumerated().map { index, chapter in
                var chapter = chapter
                chapter.title = String(chapter.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
                if chapter.title.isEmpty { chapter.title = "Chapter \(index + 1)" }
                return chapter
            }
        return tidied.count > 1 ? tidied : []
    }

    /// Reads a Podcasting 2.0 chapters file. Nil if it isn't one.
    static func read(_ data: Data) -> [Chapter]? {
        guard data.count < 2_000_000, let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = file["chapters"] as? [[String: Any]] else { return nil }
        return tidy(list.compactMap { item in
            // Ones left out of the table of contents only change the picture.
            guard item["toc"] as? Bool != false,
                  let start = (item["startTime"] as? NSNumber)?.doubleValue ?? (item["startTime"] as? String).map(Feed.seconds) else { return nil }
            return Chapter(
                start: start, title: item["title"] as? String ?? "",
                image: (item["img"] as? String).flatMap(image), link: (item["url"] as? String).flatMap(web)
            )
        })
    }

    /// Chapters marked in the audio itself.
    static func read(_ media: AVAsset) async -> [Chapter] {
        guard let languages = try? await media.load(.availableChapterLocales), !languages.isEmpty else { return [] }
        let wanted = Locale.preferredLanguages.map { Locale(identifier: $0).language.languageCode }
        // Many files don't say which language theirs are in.
        let language = languages.first { wanted.contains($0.language.languageCode) } ?? languages[0]
        var chapters: [Chapter] = []
        for group in (try? await media.loadChapterMetadataGroups(withTitleLocale: language)) ?? [] {
            let title = AVMetadataItem.metadataItems(from: group.items, filteredByIdentifier: .commonIdentifierTitle).first
            chapters.append(Chapter(start: group.timeRange.start.seconds, title: (try? await title?.load(.stringValue)) ?? ""))
        }
        return tidy(chapters)
    }

    /// Makes chapters from a list of times in the show notes, for shows that only write them there.
    static func list(in notes: ShowNotes) -> [Chapter] {
        let found = notes.lines.compactMap { line -> Chapter? in
            let before = line.spans.prefix { if case .time = $0.target { false } else { true } }
            // The time has to come first, perhaps in brackets.
            guard before.count < line.spans.count, before.allSatisfy({ $0.text.allSatisfy { " ([".contains($0) } }),
                  case .time(let start) = line.spans[before.count].target else { return nil }
            let title = line.spans[(before.count + 1)...].map(\.text).joined()
            return Chapter(start: start, title: title.trimmingCharacters(in: CharacterSet(charactersIn: " )]-–—:|·•\t")))
        }
        // Two times could be anything, and a real list is in order.
        guard found.count >= 3, zip(found, found.dropFirst()).allSatisfy({ $0.start < $1.start }) else { return [] }
        return tidy(found)
    }

    /// iOS refuses plain http for images.
    static func image(_ text: String) -> URL? { web(text).flatMap { Library.address($0.absoluteString) } }

    static func web(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else { return nil }
        return url
    }
}

/// What a feed says about an episode's chapters.
struct FeedChapters: Equatable, Sendable {
    /// A separate file, which the show can correct at any time.
    var file: URL?
    /// Written into the feed.
    var list: [Chapter] = []

    var isEmpty: Bool { file == nil && list.isEmpty }
}

/// Chapter files, each kept so chapters still show offline.
@MainActor
final class ChapterFiles {
    private let folder: URL
    private let fetch: Library.Fetch
    /// Tried since the app opened, so one that's missing isn't asked for again and again.
    private var tried: Set<URL> = []

    init(folder: URL, fetch: @escaping Library.Fetch) {
        self.folder = folder
        self.fetch = fetch
    }

    func saved(_ url: URL) -> [Chapter]? { (try? Data(contentsOf: file(url))).flatMap(Chapter.read) }

    /// Downloads the file again. Nil if it can't be reached or read.
    func latest(_ url: URL) async -> [Chapter]? {
        tried.insert(url)
        guard let data = try? await fetch(url), let chapters = Chapter.read(data) else { return nil }
        // Only a convenience: without it they're downloaded again next time.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file(url), options: .atomic)
        return chapters
    }

    /// Makes sure there's a copy for listening offline.
    func keep(_ url: URL) async {
        if !tried.contains(url), saved(url) == nil { _ = await latest(url) }
    }

    private func file(_ url: URL) -> URL {
        folder.appending(path: SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() + ".json")
    }
}
