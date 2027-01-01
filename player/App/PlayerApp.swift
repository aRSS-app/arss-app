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
                if phase == .active {
                    model.downloads.retry()
                    Task { await model.library.openAutomatic() }
                }
            }
        }
        // iOS starts the app for a moment when downloads finish while it's closed.
        .backgroundTask(.urlSession(Downloads.background)) { await model.downloads.eventsDelivered() }
    }
}

/// Joins the player to the library and the log, and saves what it announces.
@MainActor @Observable
final class AppModel {
    let player: Player
    let library: Library
    let queue: Queue
    let downloads: Downloads
    let log: EventLog
    /// How many events have been saved since the app opened, so a screen showing the log knows when to look again.
    private(set) var logged = 0
    private(set) var logProblem: String?
    /// Whether the player shows an episode's full length instead of the time left.
    var showsLength: Bool { didSet { defaults.set(showsLength, forKey: "showsLength") } }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isUpdatingDownloads = false

    init() {
        var interval = 120.0
        var defaults = UserDefaults.standard
        var library: Library?
        var log = EventLog()
        var downloads: Downloads?
        #if DEBUG
        // Launch arguments for testing: -fixtures <folder URL> -media <file URL> -progress <seconds>
        var testing = URL.temporaryDirectory
        let arguments = UserDefaults.standard
        if arguments.double(forKey: "progress") > 0 { interval = arguments.double(forKey: "progress") }
        if let fixtures = arguments.string(forKey: "fixtures").flatMap(URL.init) {
            // Feeds come from files named after the end of their address, and nothing touches the real shows or log.
            // What the app saves goes in there too, so whoever made the folder can delete the lot.
            testing = fixtures.appending(path: "Saved")
            defaults = UserDefaults(suiteName: fixtures.lastPathComponent)!
            log = EventLog(folder: testing.appending(path: "Listening log"))
            library = Library(defaults: defaults, folder: testing) { try Data(contentsOf: fixtures.appending(path: $0.lastPathComponent)) }
        }
        if let media = arguments.string(forKey: "media").flatMap(URL.init) {
            // Only an ordinary session can read a file.
            downloads = Downloads(defaults: defaults, folder: testing.appending(path: "Test downloads"), configuration: .default) { _ in media }
        }
        #endif
        self.defaults = defaults
        showsLength = defaults.bool(forKey: "showsLength")
        let shows = library ?? Library(defaults: defaults)
        self.library = shows
        queue = Queue(defaults: defaults)
        let kept = downloads ?? Downloads(defaults: defaults)
        self.downloads = kept
        self.log = log
        let last = defaults.data(forKey: "episode").flatMap { try? JSONDecoder().decode(Episode.self, from: $0) }
        player = Player(episode: last, progressInterval: interval, defaults: defaults, images: shows.artwork) { kept.file(for: $0) }

        // Straight away rather than from the event stream, so iOS doesn't suspend the app in a silent gap.
        player.onFinish = { [weak self] in
            guard let self else { return }
            if let episode = player.episode { self.downloads.finished(episode) }
            _ = playNext()
        }
        if let last, let chapters = defaults.data(forKey: "chapters").flatMap({ try? JSONDecoder().decode([Chapter].self, from: $0) }) {
            player.use(chapters, for: last)
        }
        queue.onChange = { [weak self] in self?.updateDownloads() }
        kept.onChange = { [weak self] in self?.updateDownloads() }
        shows.onUnfollow = { [weak self] feed in
            guard let self else { return }
            self.downloads.forget(feed, keeping: queue.episodes + [player.episode].compactMap(\.self))
        }
        updateDownloads()
        findChapters()
        shows.rules.onChange = { [weak self] in self?.fillQueue() }
        shows.onLoad = { [weak self] in self?.fillQueue() }
        let events = player.events()
        Task {
            for await event in events {
                do {
                    try await log.append(event)
                    logProblem = nil
                    logged += 1
                } catch {
                    logProblem = "Couldn't save the listening log: \(error.localizedDescription)"
                }
            }
        }
    }

    /// Plays an episode picked from a list. The one it interrupts goes to the front of the queue, unless it's finished.
    func choose(_ episode: Episode) {
        if let current = player.episode, current.id != episode.id {
            queue.played(current)
            if !player.isFinished { queue.playNext(current) }
        }
        start(episode)
    }

    /// Moves on to the next episode in the queue. False if there isn't one.
    /// The current one isn't queued again, or skipping would only go back and forth between two.
    func playNext() -> Bool {
        guard let next = queue.next() else { return false }
        if let current = player.episode { queue.played(current) }
        start(next)
        return true
    }

    /// Goes back to the episode that played before this one. False if there isn't one.
    func playPrevious() -> Bool {
        guard let previous = queue.previous(replacing: player.episode, isDone: player.isFinished) else { return false }
        start(previous)
        return true
    }

    /// Plays an episode, and remembers it for next time the app opens.
    private func start(_ episode: Episode) {
        var episode = episode
        #if DEBUG
        if let media = UserDefaults.standard.string(forKey: "media").flatMap(URL.init) { episode.url = media }
        #endif
        defaults.set(try? JSONEncoder().encode(episode), forKey: "episode")
        if let notes = library.show(episode.show.feed)?.notes[episode.guid] {
            defaults.set(notes, forKey: "notes")
        } else if episode.id != player.episode?.id {
            defaults.removeObject(forKey: "notes")
        }
        if episode.id != player.episode?.id { defaults.removeObject(forKey: "chapters") }
        queue.take(episode)
        player.start(episode)
        findChapters()
        fillQueue()
        updateDownloads()
        // The app only runs in the background while something plays, so this is the time to look for new episodes.
        Task { await library.openAutomatic() }
    }

    /// An episode's description. The playing one's is kept, so it's there even if its show is unfollowed.
    func notes(for episode: Episode) async -> ShowNotes {
        let show = library.show(episode.show.feed)
        await show?.load()
        let text = show?.notes[episode.guid] ?? (episode.id == player.episode?.id ? defaults.string(forKey: "notes") : nil) ?? ""
        // Some run to thousands of words.
        return await Task.detached { ShowNotes(text, duration: episode.duration) }.value
    }

    /// Looks for the playing episode's chapters: from its feed, then inside its audio, then in its show notes.
    private func findChapters() {
        guard let episode = player.episode else { return }
        Task {
            @MainActor func use(_ chapters: [Chapter]) {
                guard episode.id == player.episode?.id else { return }
                player.use(chapters, for: episode)
                // Kept, so they're there even if its show is unfollowed.
                defaults.set(try? JSONEncoder().encode(chapters), forKey: "chapters")
            }
            let show = library.show(episode.show.feed)
            await show?.load()
            let source = show?.chapters[episode.guid] ?? FeedChapters()
            if let file = source.file {
                let saved = library.chapterFiles.saved(file) ?? []
                if !saved.isEmpty { use(saved) }
                if let latest = await library.chapterFiles.latest(file), !latest.isEmpty { return use(latest) }
                if !saved.isEmpty { return }
            }
            if !source.list.isEmpty { return use(source.list) }
            let marked = await player.chaptersInFile()
            if !marked.isEmpty { return use(marked) }
            let listed = Chapter.list(in: await notes(for: episode))
            if !listed.isEmpty { use(listed) }
        }
    }

    /// An episode's chapters, if they can be had without downloading anything.
    func knownChapters(feed: URL, guid: String) async -> [Chapter] {
        if let episode = player.episode, episode.show.feed == feed, episode.guid == guid { return player.chapters }
        guard let show = library.show(feed) else { return [] }
        await show.load()
        let source = show.chapters[guid] ?? FeedChapters()
        if let saved = source.file.flatMap(library.chapterFiles.saved), !saved.isEmpty { return saved }
        if !source.list.isEmpty { return source.list }
        guard let text = show.notes[guid] else { return [] }
        return await Task.detached { Chapter.list(in: ShowNotes(text)) }.value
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

    /// Waits for the current change to finish: an episode has left the queue just before it becomes the one playing.
    private func updateDownloads() {
        guard !isUpdatingDownloads else { return }
        isUpdatingDownloads = true
        Task {
            isUpdatingDownloads = false
            downloads.update(queue: queue.episodes, current: player.episode) { player.progress(of: $0) }
            // A downloaded episode should have its chapters offline too.
            for show in library.shows {
                for record in downloads.stored(from: show.url) {
                    if let file = show.chapters[record.episode.guid]?.file { await library.chapterFiles.keep(file) }
                }
            }
        }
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
