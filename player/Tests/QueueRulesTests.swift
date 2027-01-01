import Foundation
import Testing
@testable import aRSSPlayer

@MainActor
struct QueueRulesTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let a = URL(string: "https://example.com/a")!
    private let b = URL(string: "https://example.com/b")!

    private func episode(_ guid: String, _ feed: URL) -> Episode {
        Episode(show: .init(title: "Show", feed: feed), title: guid, guid: guid, url: URL(string: "https://example.com/\(guid).mp3")!, duration: 60)
    }

    /// Feeds are newest first, so a5 is the latest of show A.
    private func feeds(_ feed: URL) -> [Episode] {
        feed == a ? ["a5", "a4", "a3", "a2", "a1"].map { episode($0, a) } : ["b2", "b1"].map { episode($0, b) }
    }

    private func fill(_ queue: Queue, _ rules: [QueueRule], done: Set<String> = [], started: Set<String> = [], feeds: ((URL) -> [Episode])? = nil) -> [String] {
        queue.fill(rules, episodes: feeds ?? self.feeds, isDone: { done.contains($0.guid) }, isStarted: { started.contains($0.guid) })
        return queue.episodes.map(\.guid)
    }

    @Test func followsPriorityOrderAndLimit() {
        let queue = Queue(defaults: defaults)
        #expect(fill(queue, [QueueRule(feed: a)]) == ["a5", "a4", "a3"])
        #expect(fill(queue, [QueueRule(feed: b, limit: 1), QueueRule(feed: a, order: .oldest)]) == ["b2", "a3", "a4", "a5"])
        #expect(fill(queue, [QueueRule(feed: a, order: .oldest, limit: nil)]) == ["a1", "a2", "a3", "a4", "a5"])
        #expect(Queue(defaults: defaults).episodes == queue.episodes)
        #expect(fill(queue, []) == [])
    }

    @Test func finishingOneDoesNotBringBackAnOlderOne() {
        #expect(fill(Queue(defaults: defaults), [QueueRule(feed: a)], done: ["a5"]) == ["a4", "a3"])
    }

    @Test func handPlacedEpisodesStayAhead() {
        let queue = Queue(defaults: defaults)
        queue.add(episode("b1", b))
        #expect(fill(queue, [QueueRule(feed: a, limit: 2)]) == ["b1", "a5", "a4"])
        queue.add(episode("a1", a))
        #expect(queue.episodes.map(\.guid) == ["b1", "a1", "a5", "a4"])
        queue.playNext(episode("a4", a))
        #expect(fill(queue, [QueueRule(feed: a, limit: 2)]) == ["a4", "b1", "a1", "a5"])
        // They outlast the rule.
        #expect(fill(queue, []) == ["a4", "b1", "a1"])
    }

    @Test func movingFixesTheOrderAboveIt() {
        let queue = Queue(defaults: defaults)
        _ = fill(queue, [QueueRule(feed: a)])
        queue.move(from: [1], to: 0)
        #expect(!queue.isAutomatic(episode("a4", a)))
        #expect(queue.isAutomatic(episode("a5", a)))
        // A higher priority show goes in behind it.
        #expect(fill(queue, [QueueRule(feed: b), QueueRule(feed: a)]) == ["a4", "b2", "b1", "a5", "a3"])
        // Moving one down keeps what it passed.
        queue.move(from: [0], to: 3)
        #expect(fill(queue, [QueueRule(feed: a), QueueRule(feed: b)]) == ["b2", "b1", "a4", "a5", "a3"])
    }

    @Test func removedOnesStayOff() {
        let rules = [QueueRule(feed: a)]
        let queue = Queue(defaults: defaults)
        _ = fill(queue, rules)
        queue.remove(episode("a5", a))
        #expect(fill(Queue(defaults: defaults), rules) == ["a4", "a3"])
        queue.clear()
        #expect(fill(queue, rules) == [])
        // Unless they're put back, or the rule is turned off and on.
        queue.add(episode("a5", a))
        queue.remove(episode("a5", a))
        #expect(fill(queue, rules) == [])
        _ = fill(queue, [])
        #expect(fill(queue, rules) == ["a5", "a4", "a3"])
    }

    @Test func keepsWhatItHasUntilAFeedLoads() {
        let queue = Queue(defaults: defaults)
        _ = fill(queue, [QueueRule(feed: a)])
        #expect(fill(queue, [QueueRule(feed: a)], done: ["a5"]) { _ in [] } == ["a4", "a3"])
    }

    @Test func partPlayedEpisodesDoNotExpire() {
        let queue = Queue(defaults: defaults)
        _ = fill(queue, [QueueRule(feed: a, limit: 2)])
        #expect(fill(queue, [QueueRule(feed: a, limit: 1)], started: ["a4", "a1"]) == ["a5", "a4"])
        #expect(fill(queue, [QueueRule(feed: a, limit: 1)]) == ["a5"])
    }

    @Test func positionsCloseUp() {
        let rules = QueueRules(defaults: defaults)
        let c = URL(string: "https://example.com/c")!
        var changes = 0
        rules.onChange = { changes += 1 }
        for feed in [a, b, c] { rules[feed] = QueueRule(feed: feed) }
        #expect(rules.position(of: c) == 3)
        rules.move(c, to: 1)
        #expect(rules.all.map(\.feed) == [c, a, b])
        rules.move(c, to: 9)
        #expect(rules.all.map(\.feed) == [a, b, c])
        rules[b]?.limit = nil
        rules[a] = nil
        #expect(changes == 7)
        let saved = QueueRules(defaults: defaults)
        #expect(saved.all == [QueueRule(feed: b, limit: nil), QueueRule(feed: c)])
        #expect(saved.position(of: a) == nil)
    }
}
