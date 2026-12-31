import SwiftUI

@main
struct PlayerApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if let episode = model.player.episode {
                    PlayerView(model: model, episode: episode)
                } else {
                    ShowsView(model: model)
                }
            }
            .onChange(of: phase, initial: true) {
                if phase == .active { Task { await model.library.openAutomatic() } }
            }
        }
    }
}

/// Joins the player to the library and the log, and keeps the latest events for the screen.
@MainActor @Observable
final class AppModel {
    let player: Player
    let library: Library
    let queue: Queue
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
        queue = Queue(defaults: defaults)
        self.log = log
        let last = defaults.data(forKey: "episode").flatMap { try? JSONDecoder().decode(Episode.self, from: $0) }
        player = Player(episode: last, progressInterval: interval, defaults: defaults, images: shows.artwork)

        // Straight away rather than from the event stream, so iOS doesn't suspend the app in a silent gap.
        player.onFinish = { [weak self] in
            if let next = self?.queue.next() { self?.choose(next) }
        }
        shows.rules.onChange = { [weak self] in self?.fillQueue() }
        shows.onLoad = { [weak self] in self?.fillQueue() }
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
        queue.take(episode)
        player.start(episode)
        fillQueue()
        // The app only runs in the background while something plays, so this is the time to look for new episodes.
        Task { await library.openAutomatic() }
    }

    /// Brings the automatic part of the queue up to date with the shows' rules.
    private func fillQueue() {
        queue.fill(
            library.rules.all,
            episodes: { library.show($0)?.episodes ?? [] },
            isDone: { $0.id == player.episode?.id || player.progress(of: $0) == .played },
            isStarted: { player.progress(of: $0) != .unplayed }
        )
    }

    /// Never started, and older than the episodes its show keeps.
    func isExpired(_ episode: Episode, in show: Subscription) -> Bool {
        guard let rule = library.rules[show.url], rule.limit != nil, episode.id != player.episode?.id else { return false }
        return player.progress(of: episode) == .unplayed && !queue.contains(episode)
            && !rule.kept(show.episodes).contains { $0.id == episode.id }
    }

    /// How far through an episode the listener is, or its length if they haven't started.
    func place(in episode: Episode) -> String? {
        if episode.id == player.episode?.id { return player.isPlaying ? "Playing now" : "Paused" }
        return switch player.progress(of: episode) {
        case .unplayed: episode.duration > 0 ? length(episode.duration) : nil
        case .started(let position): episode.duration > position ? "\(length(episode.duration - position)) left" : "Started"
        case .played: "Played"
        }
    }

    private func length(_ seconds: Double) -> String {
        // Anything under a minute still reads as 1 min.
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
