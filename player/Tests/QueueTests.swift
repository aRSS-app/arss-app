import Foundation
import Testing
@testable import aRSSPlayer

@MainActor
struct QueueTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!

    private func episode(_ guid: String, feed: String = "https://example.com/feed") -> Episode {
        Episode(show: .init(title: "Show", feed: URL(string: feed)!), title: guid, guid: guid, url: URL(string: "https://example.com/\(guid).mp3")!, duration: 60)
    }

    private func queue(_ guids: String...) -> Queue {
        let queue = Queue(defaults: defaults)
        guids.forEach { queue.add(episode($0)) }
        return queue
    }

    @Test func addsInOrderWithoutRepeats() {
        let queue = queue("a", "b", "a")
        #expect(queue.episodes.map(\.guid) == ["a", "b"])
        // The same GUID from another feed is a different episode.
        queue.add(episode("a", feed: "https://example.com/other"))
        #expect(queue.episodes.count == 3)
    }

    @Test func playNextGoesFirstAndMovesUp() {
        let queue = queue("a", "b")
        queue.playNext(episode("c"))
        queue.playNext(episode("b"))
        #expect(queue.episodes.map(\.guid) == ["b", "c", "a"])
    }

    @Test func movesLikeAListDoes() {
        let queue = queue("a", "b", "c", "d")
        queue.move(from: [0], to: 3)
        #expect(queue.episodes.map(\.guid) == ["b", "c", "a", "d"])
        queue.move(from: [3], to: 0)
        #expect(queue.episodes.map(\.guid) == ["d", "b", "c", "a"])
        queue.move(from: [0, 2], to: 4)
        #expect(queue.episodes.map(\.guid) == ["b", "a", "d", "c"])
    }

    @Test func takesFromTheFrontAndIsRemembered() {
        let first = queue("a", "b", "c")
        #expect(first.next()?.guid == "a")
        first.remove(episode("c"))
        #expect(Queue(defaults: defaults).episodes == [episode("b")])
        first.clear()
        #expect(first.next() == nil)
        #expect(Queue(defaults: defaults).episodes.isEmpty)
    }
}
