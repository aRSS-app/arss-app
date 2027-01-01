import Foundation
import Observation

/// What plays after the current episode, in order: first whatever was placed by hand, then what shows' own rules add.
/// Episodes are kept whole, so ones placed by hand stay if their show is unfollowed.
@MainActor @Observable
final class Queue {
    /// Stands for the queue everywhere in the app.
    static let icon = "text.line.first.and.arrowtriangle.forward"

    private var placed: [Episode] { didSet { save(placed, "queue", unless: oldValue) } }
    private var automatic: [Episode] { didSet { save(automatic, "queue.automatic", unless: oldValue) } }
    /// Taken off by hand, so the rules don't put them straight back.
    @ObservationIgnored private var skipped: Set<String> {
        didSet { if skipped != oldValue { defaults.set(skipped.sorted(), forKey: "queue.skipped") } }
    }
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        func saved(_ key: String) -> [Episode] {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Episode].self, from: $0) } ?? []
        }
        placed = saved("queue")
        automatic = saved("queue.automatic")
        history = saved("history")
        skipped = Set(defaults.stringArray(forKey: "queue.skipped") ?? [])
    }

    private func save(_ episodes: [Episode], _ key: String, unless old: [Episode]) {
        guard episodes != old else { return }
        defaults.set(try? JSONEncoder().encode(episodes), forKey: key)
        onChange?()
    }

    var episodes: [Episode] { placed + automatic }

    func contains(_ episode: Episode) -> Bool { isAutomatic(episode) || placed.contains { $0.id == episode.id } }

    func isAutomatic(_ episode: Episode) -> Bool { automatic.contains { $0.id == episode.id } }

    // MARK: By hand

    /// Puts an episode first. One that's already queued moves up.
    func playNext(_ episode: Episode) {
        take(episode)
        skipped.remove(episode.id)
        placed.insert(episode, at: 0)
    }

    /// Puts an episode after the others placed by hand, unless it's already queued.
    func add(_ episode: Episode) {
        guard !contains(episode) else { return }
        skipped.remove(episode.id)
        placed.append(episode)
    }

    /// Takes an episode off, and keeps its show's rule from adding it again.
    func remove(_ episode: Episode) {
        take(episode)
        skipped.insert(episode.id)
    }

    /// Moving an episode fixes it and everything above it in place, so the order you see is the order that plays.
    func move(from: IndexSet, to: Int) {
        var moved = episodes
        // Array's own move comes from SwiftUI, so this does the same without it.
        let picked = from.map { moved[$0] }
        for index in from.reversed() { moved.remove(at: index) }
        let start = to - from.count(in: 0..<to)
        moved.insert(contentsOf: picked, at: start)
        let fixed = Set(placed.map(\.id))
        let end = max(start + picked.count, (moved.lastIndex { fixed.contains($0.id) } ?? -1) + 1)
        placed = Array(moved[..<end])
        automatic = Array(moved[end...])
    }

    func clear() {
        skipped.formUnion(episodes.map(\.id))
        placed = []
        automatic = []
    }

    // MARK: Playing

    /// Takes an episode off because it's about to play.
    func take(_ episode: Episode) {
        placed.removeAll { $0.id == episode.id }
        automatic.removeAll { $0.id == episode.id }
    }

    /// Takes the next episode off the queue.
    func next() -> Episode? {
        let next = episodes.first
        if let next { take(next) }
        return next
    }

    // MARK: Going back

    /// What played before the current episode, latest last.
    @ObservationIgnored private(set) var history: [Episode] {
        didSet { if history != oldValue { defaults.set(try? JSONEncoder().encode(history), forKey: "history") } }
    }

    /// Remembers an episode as it makes way for another.
    func played(_ episode: Episode) { history = (history.filter { $0.id != episode.id } + [episode]).suffix(20) }

    /// Takes the last episode off the history. The one it replaces goes back to the front of the queue, unless it's finished.
    func previous(replacing current: Episode?, isDone: Bool) -> Episode? {
        while let last = history.popLast() {
            guard last.id != current?.id else { continue }
            if let current, !isDone { playNext(current) }
            return last
        }
        return nil
    }

    // MARK: By rule

    /// Works out the automatic part again from the shows' rules, which come highest priority first.
    /// `episodes` gives a feed's episodes, newest first, or none if it hasn't loaded yet.
    func fill(_ rules: [QueueRule], episodes: (URL) -> [Episode], isDone: (Episode) -> Bool, isStarted: (Episode) -> Bool) {
        // Turning a rule off forgets what was skipped, for a fresh start if it's turned on again.
        skipped = skipped.filter { id in rules.contains { id.hasPrefix("\($0.feed.absoluteString) ") } }
        let leaveOut = skipped.union(placed.map(\.id))
        automatic = rules.flatMap { rule -> [Episode] in
            let queued = automatic.filter { $0.show.feed == rule.feed }
            let all = episodes(rule.feed)
            guard !all.isEmpty else { return queued }
            let kept = Set(rule.kept(all).map(\.id)), already = Set(queued.map(\.id))
            // One that's part-played stays when newer episodes push it past the limit.
            let picked = all.filter { kept.contains($0.id) || already.contains($0.id) && isStarted($0) }
            return rule.order == .newest ? picked : picked.reversed()
        }
        .filter { !leaveOut.contains($0.id) && !isDone($0) }
    }
}
