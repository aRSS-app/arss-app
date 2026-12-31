import Foundation
import Testing
@testable import aRSSPlayer

/// Downloads real files from a folder instead of the network.
@MainActor
struct DownloadsTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let temporary = TemporaryFolder()
    private var folder: URL { temporary.url }
    private let feed = URL(string: "https://example.com/feed")!

    private func downloads() -> Downloads {
        let web = folder.appending(path: "web")
        return Downloads(defaults: defaults, folder: folder.appending(path: "kept"), configuration: .ephemeral) { web.appending(path: $0.url.lastPathComponent) }
    }

    private func episode(_ guid: String, exists: Bool = true, feed: URL? = nil) throws -> Episode {
        let web = folder.appending(path: "web")
        try FileManager.default.createDirectory(at: web, withIntermediateDirectories: true)
        if exists { try Data("audio \(guid)".utf8).write(to: web.appending(path: "\(guid).mp3")) }
        return Episode(show: .init(title: "Show", feed: feed ?? self.feed), title: guid, guid: guid, url: URL(string: "https://example.com/\(guid).mp3")!, duration: 60)
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    private func isFailed(_ state: Downloads.State?) -> Bool {
        if case .failed = state { true } else { false }
    }

    @Test func keepsAnEpisodeAndRemembersIt() async throws {
        let first = downloads(), a = try episode("a")
        #expect(first.state(of: a) == nil)
        first.add(a)
        #expect(first.state(of: a) == .waiting)
        await wait { first.state(of: a) == .done }
        let file = try #require(downloads().file(for: a))
        #expect(try Data(contentsOf: file) == Data("audio a".utf8))
        #expect(first.stored(from: feed).map(\.bytes) == [7])
        first.remove(a)
        #expect(!FileManager.default.fileExists(atPath: file.path()))
        #expect(downloads().state(of: a) == nil)
    }

    @Test func carriesOnAfterTheAppCloses() async throws {
        let a = try episode("a")
        // Saved before the first one has had a chance to start.
        downloads().add(a)
        let second = downloads()
        await wait { second.state(of: a) == .done }
    }

    @Test func saysWhenItFailsAndCanTryAgain() async throws {
        let downloads = downloads(), a = try episode("a", exists: false)
        downloads.add(a)
        await wait { isFailed(downloads.state(of: a)) }
        // It isn't tried over and over.
        downloads.update(queue: [], current: nil) { _ in .unplayed }
        #expect(isFailed(downloads.state(of: a)))
        _ = try episode("a")
        downloads.retry()
        await wait { downloads.state(of: a) == .done }
    }

    @Test func downloadsWhatChosenShowsHaveQueued() async throws {
        let downloads = downloads(), a = try episode("a"), other = try episode("a", feed: URL(string: "https://example.com/other")!)
        downloads.update(queue: [a, other], current: nil) { _ in .unplayed }
        #expect(downloads.records.isEmpty)
        downloads.setAutomatic(feed, true)
        downloads.update(queue: [a, other], current: nil) { _ in .unplayed }
        #expect(Array(downloads.records.keys) == [a.id])
        await wait { downloads.state(of: a) == .done }

        // Kept while it's playing, and if it's left part-way.
        downloads.update(queue: [], current: a) { _ in .unplayed }
        #expect(downloads.state(of: a) == .done)
        downloads.update(queue: [], current: nil) { _ in .started(5) }
        #expect(downloads.state(of: a) == .done)
        downloads.update(queue: [], current: nil) { _ in .unplayed }
        #expect(downloads.state(of: a) == nil)
    }

    @Test func limitsHowFarAheadItGoes() throws {
        let downloads = downloads()
        let queue = try (1...15).map { try episode("\($0)") }
        downloads.setAutomatic(feed, true)
        downloads.update(queue: queue, current: nil) { _ in .unplayed }
        #expect(Set(downloads.records.keys) == Set(queue.prefix(10).map(\.id)))
        // Switching off stops the ones on their way.
        downloads.setAutomatic(feed, false)
        downloads.update(queue: queue, current: nil) { _ in .unplayed }
        #expect(downloads.records.isEmpty)
    }

    @Test func removedOnesAreNotFetchedAgainWhileQueued() throws {
        let downloads = downloads(), a = try episode("a")
        downloads.setAutomatic(feed, true)
        downloads.update(queue: [a], current: nil) { _ in .unplayed }
        downloads.remove(a)
        downloads.update(queue: [a], current: nil) { _ in .unplayed }
        #expect(downloads.records.isEmpty)
        downloads.update(queue: [], current: nil) { _ in .unplayed }
        downloads.update(queue: [a], current: nil) { _ in .unplayed }
        #expect(downloads.records.count == 1)
    }

    @Test func onesAskedForStayUntilPlayed() async throws {
        let downloads = downloads(), a = try episode("a")
        downloads.add(a)
        await wait { downloads.state(of: a) == .done }
        // Downloading something already played, to hear it again, doesn't lose it.
        downloads.update(queue: [], current: nil) { _ in .played }
        #expect(downloads.state(of: a) == .done)
        downloads.finished(a)
        downloads.update(queue: [], current: a) { _ in .played }
        #expect(downloads.state(of: a) == .done)
        downloads.update(queue: [], current: nil) { _ in .played }
        #expect(downloads.state(of: a) == nil)
    }

    @Test func unfollowingClearsAShow() async throws {
        let downloads = downloads(), a = try episode("a"), b = try episode("b")
        downloads.add(a)
        downloads.add(b)
        await wait { downloads.state(of: a) == .done && downloads.state(of: b) == .done }
        downloads.forget(feed, keeping: [b])
        #expect(Array(downloads.records.keys) == [b.id])
    }

    @Test func namesFilesSoTheyPlay() {
        let mp3 = URL(string: "https://example.com/a.MP3?x=1")!, php = URL(string: "https://example.com/get.php")!
        #expect(Downloads.fileExtension(mp3, "application/octet-stream") == "mp3")
        #expect(Downloads.fileExtension(php, "audio/x-m4a") == "m4a")
        #expect(Downloads.fileExtension(php, nil) == "mp3")
    }

    @Test func usesHTTPS() throws {
        var a = try episode("a")
        a.url = URL(string: "http://example.com/a.mp3?x=1")!
        #expect(Downloads.secure(a).absoluteString == "https://example.com/a.mp3?x=1")
    }
}
