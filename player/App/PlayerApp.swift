import SwiftUI

@main
struct PlayerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            if let episode = model.player.episode {
                PlayerView(model: model, episode: episode)
            } else {
                ShowsView(model: model)
            }
        }
    }
}

/// Joins the player to the library and the log, and keeps the latest events for the screen.
@MainActor @Observable
final class AppModel {
    let player: Player
    let library: Library
    let log: EventLog
    private(set) var recent: [ListeningEvent] = []
    private(set) var logProblem: String?
    @ObservationIgnored private let defaults: UserDefaults

    init() {
        var interval = 120.0
        var defaults = UserDefaults.standard
        var library: Library?
        var log = EventLog()
        #if DEBUG
        // Launch arguments for testing: -fixtures <folder URL> -media <file URL> -progress <seconds>
        let arguments = UserDefaults.standard
        if arguments.double(forKey: "progress") > 0 { interval = arguments.double(forKey: "progress") }
        if let fixtures = arguments.string(forKey: "fixtures").flatMap(URL.init) {
            // Feeds come from files named after the end of their address, and nothing touches the real shows or log.
            let name = fixtures.lastPathComponent
            let folder = URL.temporaryDirectory.appending(path: name)
            defaults = UserDefaults(suiteName: name)!
            log = EventLog(folder: folder.appending(path: "Listening log"))
            library = Library(defaults: defaults, folder: folder) { try Data(contentsOf: fixtures.appending(path: $0.lastPathComponent)) }
        }
        #endif
        self.defaults = defaults
        let shows = library ?? Library(defaults: defaults)
        self.library = shows
        self.log = log
        let last = defaults.data(forKey: "episode").flatMap { try? JSONDecoder().decode(Episode.self, from: $0) }
        player = Player(episode: last, progressInterval: interval, defaults: defaults, images: shows.artwork)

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
        if let media = UserDefaults.standard.string(forKey: "media").flatMap(URL.init) { episode.url = media }
        #endif
        defaults.set(try? JSONEncoder().encode(episode), forKey: "episode")
        player.start(episode)
    }
}
