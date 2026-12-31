import CryptoKit
import Foundation
import Observation

/// A show the listener follows. The last copy of its feed is kept, so the list opens at once and works offline.
@MainActor @Observable
final class Subscription {
    let url: URL
    private(set) var title: String
    private(set) var episodes: [Episode] = []
    private(set) var isRefreshing = false
    private(set) var problem: String?

    @ObservationIgnored private let source: URL
    @ObservationIgnored private let saved: URL
    @ObservationIgnored private var refreshed = Date.distantPast

    /// `source` is where the feed is really read from, so tests can use a local file.
    init(title: String, url: URL, source: URL? = nil, folder: URL = .cachesDirectory.appending(path: "Feeds")) {
        self.title = title
        self.url = url
        self.source = source ?? url
        let name = SHA256.hash(data: Data(self.source.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        saved = folder.appending(path: "\(name).xml")
    }

    /// Shows the saved copy, then checks for new episodes unless that was done in the last few minutes.
    func open() async {
        if episodes.isEmpty, let data = try? Data(contentsOf: saved), let feed = try? await parse(data) { show(feed) }
        if Date.now.timeIntervalSince(refreshed) > 600 { await refresh() }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let (data, response) = try await URLSession.shared.data(from: source)
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 { throw URLError(.badServerResponse) }
            show(try await parse(data))
            problem = nil
            refreshed = .now
            // Only a convenience: without it the list still loads from the network next time.
            try? FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: saved, options: .atomic)
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
            // The list was closed before it finished.
        } catch {
            problem = "Couldn't check for new episodes: \(error.localizedDescription)"
        }
    }

    private func show(_ feed: Feed) {
        title = feed.title
        episodes = feed.episodes
    }

    /// Long-running shows have big feeds, so they're read off the main thread.
    private func parse(_ data: Data) async throws -> Feed {
        let url = url
        return try await Task.detached { try Feed(data: data, url: url) }.value
    }
}
