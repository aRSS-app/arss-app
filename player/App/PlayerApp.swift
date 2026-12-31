import SwiftUI

@main
struct PlayerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if let episode = model.player.episode {
                PlayerView(model: model, episode: episode)
            } else {
                EpisodesView(model: model)
            }
        }
    }
}

/// Joins the player to the subscription and the log, and keeps the latest events for the screen.
@MainActor @Observable
final class AppModel {
    let player: Player
    /// One show for now. OPML import brings the rest.
    let subscription: Subscription
    let log = EventLog()
    private(set) var recent: [ListeningEvent] = []
    private(set) var logProblem: String?
    @ObservationIgnored private let defaults = UserDefaults.standard

    init() {
        var interval = 120.0
        var source: URL?
        #if DEBUG
        // Launch arguments for testing without the network: -feed <file URL> -media <file URL> -progress <seconds>
        source = defaults.string(forKey: "feed").flatMap(URL.init)
        if defaults.double(forKey: "progress") > 0 { interval = defaults.double(forKey: "progress") }
        #endif
        subscription = Subscription(title: "House Finesse", url: URL(string: "https://pinecast.com/feed/housefinesse")!, source: source)
        let last = defaults.data(forKey: "episode").flatMap { try? JSONDecoder().decode(Episode.self, from: $0) }
        player = Player(episode: last, progressInterval: interval)

        let events = player.events()
        Task {
            for await event in events {
                recent = Array(([event] + recent).prefix(20))
                do {
                    try await log.append(event)
                    logProblem = nil
                } catch {
                    logProblem = "Couldn't save the listening log: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Plays an episode, and remembers it for next time the app opens.
    func choose(_ episode: Episode) {
        var episode = episode
        #if DEBUG
        if let media = defaults.string(forKey: "media").flatMap(URL.init) { episode.url = media }
        #endif
        defaults.set(try? JSONEncoder().encode(episode), forKey: "episode")
        player.start(episode)
    }
}
