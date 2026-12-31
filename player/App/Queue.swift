import Foundation
import Observation

/// What plays after the current episode, in order. Episodes are kept whole, so they stay if their show is unfollowed.
@MainActor @Observable
final class Queue {
    /// Stands for the queue everywhere in the app.
    static let icon = "text.line.first.and.arrowtriangle.forward"

    private(set) var episodes: [Episode] {
        didSet { defaults.set(try? JSONEncoder().encode(episodes), forKey: "queue") }
    }
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        episodes = defaults.data(forKey: "queue").flatMap { try? JSONDecoder().decode([Episode].self, from: $0) } ?? []
    }

    func contains(_ episode: Episode) -> Bool { episodes.contains { $0.id == episode.id } }

    /// Puts an episode first. One that's already queued moves up.
    func playNext(_ episode: Episode) { episodes = [episode] + episodes.filter { $0.id != episode.id } }

    /// Puts an episode last, unless it's already queued.
    func add(_ episode: Episode) {
        if !contains(episode) { episodes.append(episode) }
    }

    func remove(_ episode: Episode) { episodes.removeAll { $0.id == episode.id } }

    func move(from: IndexSet, to: Int) {
        var moved = episodes
        // Array's own move comes from SwiftUI, so this does the same without it.
        let picked = from.map { moved[$0] }
        for index in from.reversed() { moved.remove(at: index) }
        moved.insert(contentsOf: picked, at: to - from.count(in: 0..<to))
        episodes = moved
    }

    func clear() { episodes = [] }

    /// Takes the next episode off the queue.
    func next() -> Episode? { episodes.isEmpty ? nil : episodes.removeFirst() }
}
