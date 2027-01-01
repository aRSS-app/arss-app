import CryptoKit
import Foundation
import Observation

/// A show the listener follows. The last copy of its feed is kept, so the list opens at once and works offline.
@MainActor @Observable
final class Subscription {
    let url: URL
    private(set) var title: String
    private(set) var artwork: URL?
    private(set) var episodes: [Episode] = []
    /// Each episode's description as published, by GUID.
    @ObservationIgnored private(set) var notes: [String: String] = [:]
    @ObservationIgnored private(set) var chapters: [String: FeedChapters] = [:]
    private(set) var isRefreshing = false
    private(set) var problem: String?

    @ObservationIgnored var onLoad: (() -> Void)?
    @ObservationIgnored private let fetch: Library.Fetch
    @ObservationIgnored private let saved: URL
    @ObservationIgnored private var refreshed = Date.distantPast

    init(title: String, url: URL, folder: URL, fetch: @escaping Library.Fetch) {
        self.title = title
        self.url = url
        self.fetch = fetch
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        saved = folder.appending(path: "\(name).xml")
    }

    /// Shows the saved copy, then checks for new episodes unless that was done in the last few minutes.
    func open() async {
        await load()
        if Date.now.timeIntervalSince(refreshed) > 600 { await refresh() }
    }

    /// Reads the saved copy, if nothing has been loaded yet.
    func load() async {
        if episodes.isEmpty, let data = try? Data(contentsOf: saved), let feed = try? await parse(data) { show(feed) }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            try await use(try await fetch(url))
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
            // The list was closed before it finished.
        } catch {
            problem = "Couldn't check for new episodes: \(error.localizedDescription)"
        }
    }

    /// Takes a freshly downloaded feed, and keeps it for next time.
    func use(_ data: Data) async throws {
        show(try await parse(data))
        problem = nil
        refreshed = .now
        // Only a convenience: without it the list still loads from the network next time.
        try? FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: saved, options: .atomic)
    }

    /// Clears the saved copy of the feed when a show is unfollowed.
    func forget() { try? FileManager.default.removeItem(at: saved) }

    private func show(_ feed: Feed) {
        title = feed.title
        artwork = feed.artwork
        episodes = feed.episodes
        notes = feed.notes
        chapters = feed.chapters
        onLoad?()
    }

    /// Long-running shows have big feeds, so they're read off the main thread.
    private func parse(_ data: Data) async throws -> Feed {
        let url = url
        return try await Task.detached { try Feed(data: data, url: url) }.value
    }
}
