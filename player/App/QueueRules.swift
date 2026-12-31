import Foundation
import Observation

/// How one show's episodes join the queue by themselves.
struct QueueRule: Codable, Equatable, Sendable {
    enum Order: String, Codable, CaseIterable, Sendable {
        case newest, oldest

        var name: String { self == .newest ? "Newest first" : "Oldest first" }
    }

    static let limits: [Int?] = [1, 2, 3, 4, 5, 10, 20, nil]

    var feed: URL
    var order = Order.newest
    /// How many of the latest episodes to keep. Older ones expire. Nil keeps them all.
    var limit: Int? = 3

    static func name(of limit: Int?) -> String { limit.map { "Latest \($0)" } ?? "All" }

    /// The episodes that haven't expired. Played ones count, so finishing one doesn't bring an older one back.
    func kept(_ newestFirst: [Episode]) -> ArraySlice<Episode> { newestFirst.prefix(limit ?? newestFirst.count) }
}

/// The shows that queue their own episodes, highest priority first. A show without a rule only plays what's queued by hand.
@MainActor @Observable
final class QueueRules {
    private(set) var all: [QueueRule] {
        didSet {
            guard all != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(all), forKey: "rules")
            onChange?()
        }
    }
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        all = defaults.data(forKey: "rules").flatMap { try? JSONDecoder().decode([QueueRule].self, from: $0) } ?? []
    }

    /// Setting a new rule gives that show the lowest priority. Nil turns it off.
    subscript(feed: URL) -> QueueRule? {
        get { all.first { $0.feed == feed } }
        set {
            let index = all.firstIndex { $0.feed == feed }
            switch (index, newValue) {
            case (let index?, let rule?): all[index] = rule
            case (let index?, nil): all.remove(at: index)
            case (nil, let rule?): all.append(rule)
            case (nil, nil): break
            }
        }
    }

    /// A show's place in the order, where 1 goes first.
    func position(of feed: URL) -> Int? { all.firstIndex { $0.feed == feed }.map { $0 + 1 } }

    /// Gives a show a place, and the others close up around it.
    func move(_ feed: URL, to position: Int) {
        guard let index = all.firstIndex(where: { $0.feed == feed }) else { return }
        var moved = all
        let rule = moved.remove(at: index)
        moved.insert(rule, at: min(max(0, position - 1), moved.count))
        all = moved
    }
}
