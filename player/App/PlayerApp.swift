import SwiftUI

@main
struct PlayerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup { PlayerView(model: model) }
    }
}

/// Joins the player to the log, and keeps the latest events for the screen.
@MainActor @Observable
final class AppModel {
    let player: Player
    let log = EventLog()
    private(set) var recent: [ListeningEvent] = []
    private(set) var logProblem: String?

    init() {
        var episode = Episode.sample
        var interval = 120.0
        #if DEBUG
        // Launch arguments for testing without the network: -media <file URL> -progress <seconds> -autoplay YES
        let arguments = UserDefaults.standard
        if let media = arguments.string(forKey: "media").flatMap(URL.init) { episode.url = media }
        if arguments.double(forKey: "progress") > 0 { interval = arguments.double(forKey: "progress") }
        #endif
        player = Player(episode: episode, progressInterval: interval)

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
        #if DEBUG
        if arguments.bool(forKey: "autoplay") { player.play() }
        #endif
    }
}
