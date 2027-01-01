import AVFoundation
import MediaPlayer
import Observation

/// Plays one episode at a time and announces everything that happens to it.
/// It knows nothing about the log: listeners subscribe with `events()`.
@MainActor @Observable
final class Player {
    static let skipForward = 30.0
    static let skipBack = 15.0
    static let speeds = [0.8, 1, 1.2, 1.5, 2]

    private(set) var episode: Episode?
    private(set) var isPlaying = false
    private(set) var position = 0.0
    private(set) var duration = 0.0
    private(set) var speed = 1.0
    private(set) var output = Player.currentOutput()
    private(set) var problem: String?
    /// In order, and only those that start before the end. Set once they've been found, a moment after an episode loads.
    private(set) var chapters: [Chapter] = []

    /// Called when an episode plays to its end, after that's been announced.
    @ObservationIgnored var onFinish: (() -> Void)?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private let progressInterval: TimeInterval
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let images: Artwork?
    /// Finds the downloaded copy of an episode. Without one it's streamed.
    @ObservationIgnored private let file: (Episode) -> URL?
    @ObservationIgnored private var listeners: [UUID: AsyncStream<ListeningEvent>.Continuation] = [:]
    @ObservationIgnored private var lastEvent = Date.distantPast
    @ObservationIgnored private var resumeAfterInterruption = false
    /// AVPlayer reports the old time until a seek lands, so quick repeat skips add up from here.
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var foundChapters: [Chapter] = []
    /// The chapter that was last logged, to notice when playing moves into another.
    @ObservationIgnored private var loggedChapter: Int?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?
    @ObservationIgnored private var shownArtwork: URL?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?

    init(episode: Episode? = nil, progressInterval: TimeInterval = 120, defaults: UserDefaults = .standard, images: Artwork? = nil, file: @escaping (Episode) -> URL? = { _ in nil }) {
        self.progressInterval = progressInterval
        self.defaults = defaults
        self.images = images
        self.file = file
        observePlayback()
        observeAudioSession()
        addRemoteCommands()
        if let episode { load(episode) }
    }

    /// Each caller gets its own stream of every event from now on.
    func events() -> AsyncStream<ListeningEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: ListeningEvent.self)
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in self?.listeners[id] = nil }
        }
        return stream
    }

    // MARK: Choosing an episode

    enum Progress: Equatable {
        case unplayed, started(Double), played
    }

    func progress(of episode: Episode) -> Progress {
        let position = defaults.double(forKey: "position:\(episode.id)")
        if position > 0 { return .started(position) }
        return defaults.bool(forKey: "played:\(episode.id)") ? .played : .unplayed
    }

    /// Whether the current episode is over. One being played again isn't, though its last place saved may be the end.
    var isFinished: Bool { !isPlaying && episode.map { progress(of: $0) == .played } ?? true }

    /// Plays an episode from where it was left, first closing off the one before it.
    func start(_ new: Episode) {
        if new.id != episode?.id {
            pause(because: .switched)
            load(new)
        }
        play()
    }

    private func load(_ new: Episode) {
        episode = new
        duration = new.duration
        problem = nil
        position = 0
        seekTarget = nil
        resumeAfterInterruption = false
        foundChapters = []
        chapters = []
        loggedChapter = nil
        player.replaceCurrentItem(with: AVPlayerItem(url: file(new) ?? new.url))
        observeStatus()
        if case .started(let saved) = progress(of: new) { move(to: saved) }

        artwork = nil
        shownArtwork = nil
        updateNowPlaying()
    }

    // MARK: Chapters

    /// Takes an episode's chapters, unless it has changed since they were asked for.
    func use(_ new: [Chapter], for episode: Episode) {
        guard episode.id == self.episode?.id, new != foundChapters else { return }
        foundChapters = new
        fitChapters()
        updateNowPlaying()
    }

    /// Marks inside the audio itself. Reads what's already being played, rather than asking for it again.
    func chaptersInFile() async -> [Chapter] {
        guard let media = player.currentItem?.asset else { return [] }
        return await Chapter.read(media)
    }

    private func fitChapters() { chapters = foundChapters.filter { duration <= 0 || $0.start < duration } }

    /// The chapter at a place in the episode. Nil if there aren't any, or before the first.
    func chapter(at seconds: Double) -> Int? {
        // Places are logged to the second, so a chapter that starts partway through one counts from its start.
        chapters.lastIndex { $0.start.rounded(.down) <= seconds }
    }

    /// Goes to the next chapter, or skips forward if there isn't one.
    func nextChapter() {
        guard let next = chapters.first(where: { $0.start > now + 0.5 }) else { return skip(by: Self.skipForward) }
        jump(to: next.start, as: .skip)
    }

    /// Goes to the start of this chapter, or the one before if this has only just begun.
    func previousChapter() {
        guard !chapters.isEmpty else { return skip(by: -Self.skipBack) }
        jump(to: chapters.last { $0.start < now - 3 }?.start ?? 0, as: .skip)
    }

    private func id(_ index: Int) -> ListeningEvent.ChapterID {
        let end = index + 1 < chapters.count ? chapters[index + 1].start : max(duration, chapters[index].start)
        return .init(title: chapters[index].title, start: Int(chapters[index].start), end: Int(end))
    }

    // MARK: Controls

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard let episode, !isPlaying else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, policy: .longFormAudio)
            try session.setActive(true)
        } catch {
            problem = "Couldn't start audio: \(error.localizedDescription)"
            return
        }
        if player.currentItem?.status == .failed {
            // A failed item can't be reused, so start again with a fresh one.
            let place = position
            player.replaceCurrentItem(with: AVPlayerItem(url: file(episode) ?? episode.url))
            move(to: place)
            observeStatus()
        }
        problem = nil
        resumeAfterInterruption = false
        isPlaying = true
        output = Self.currentOutput()
        player.defaultRate = Float(speed)
        player.play()
        emit(.play)
    }

    func pause() { pause(because: .tapped) }

    private func pause(because reason: ListeningEvent.PauseReason) {
        // Pausing by hand during a call means it shouldn't start again afterwards.
        if reason == .tapped { resumeAfterInterruption = false }
        guard isPlaying else { return }
        player.pause()
        isPlaying = false
        emit(.pause, reason: reason)
    }

    func skip(by seconds: Double) { jump(to: now + seconds, as: .skip) }
    func seek(to seconds: Double) { jump(to: seconds, as: .seek) }

    func setSpeed(_ new: Double) {
        guard new != speed else { return }
        speed = new
        player.defaultRate = Float(new)
        if isPlaying { player.rate = Float(new) }
        emit(.speed)
    }

    private var now: Double {
        if let seekTarget { return seekTarget }
        let time = player.currentTime().seconds
        return time.isFinite ? time : position
    }

    private func jump(to seconds: Double, as kind: ListeningEvent.Kind) {
        guard episode != nil else { return }
        let from = now
        // Some feeds leave out the length, and it isn't known until the media loads.
        move(to: min(max(0, seconds), duration > 0 ? duration : .greatestFiniteMagnitude))
        emit(kind, from: from)
    }

    private func move(to seconds: Double) {
        seekTarget = seconds
        position = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) { [weak self] finished in
            // A newer seek cancels this one, and then the newer target still stands.
            guard finished else { return }
            Task { @MainActor in
                if self?.seekTarget == seconds { self?.seekTarget = nil }
            }
        }
    }

    // MARK: Events

    private func emit(_ kind: ListeningEvent.Kind, reason: ListeningEvent.PauseReason? = nil, from: Double? = nil) {
        guard let episode else { return }
        position = kind == .finished ? duration : now
        lastEvent = .now
        loggedChapter = chapter(at: position)
        let event = ListeningEvent(
            ts: lastEvent, event: kind, reason: reason,
            show: episode.show,
            episode: .init(title: episode.title, guid: episode.guid, url: episode.url),
            from: from.map { Int($0.rounded()) },
            position: Int(position.rounded()), duration: Int(duration.rounded()),
            speed: speed, output: output, chapter: loggedChapter.map(id)
        )
        for listener in listeners.values { listener.yield(event) }
        defaults.set(kind == .finished ? 0 : position, forKey: "position:\(episode.id)")
        if kind == .finished { defaults.set(true, forKey: "played:\(episode.id)") }
        updateNowPlaying()
    }

    // MARK: What the system tells us

    private func observePlayback() {
        player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 600), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        observe(AVPlayerItem.didPlayToEndTimeNotification) { [weak self] note in
            let item = (note.object as? AVPlayerItem).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { self?.finish(item) }
        }
    }

    private func observeStatus() {
        statusObservation = player.currentItem?.observe(\.status) { [weak self] item, _ in
            let failure = item.status == .failed ? item.error?.localizedDescription ?? "Unknown error" : nil
            let length = item.status == .readyToPlay ? item.duration.seconds : nil
            let id = ObjectIdentifier(item)
            Task { @MainActor in
                // News about an episode that has since been switched away from.
                guard id == self?.player.currentItem.map(ObjectIdentifier.init) else { return }
                if let length, length.isFinite, length > 0 {
                    self?.duration = length
                    self?.fitChapters()
                    self?.updateNowPlaying()
                }
                if let failure {
                    self?.problem = "Couldn't play this episode: \(failure)"
                    self?.pause(because: .failed)
                }
            }
        }
    }

    private func tick() {
        guard isPlaying else { return }
        position = now
        if chapter(at: position) != loggedChapter {
            emit(.chapter)
        } else if Date.now.timeIntervalSince(lastEvent) >= progressInterval {
            emit(.progress)
        }
    }

    private func finish(_ item: ObjectIdentifier?) {
        guard isPlaying, item == player.currentItem.map(ObjectIdentifier.init) else { return }
        isPlaying = false
        emit(.finished)
        move(to: 0)
        updateNowPlaying()
        onFinish?()
    }

    private func observeAudioSession() {
        observe(AVAudioSession.interruptionNotification) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            let options = AVAudioSession.InterruptionOptions(rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            MainActor.assumeIsolated { self?.interruption(type, options) }
        }
        observe(AVAudioSession.routeChangeNotification) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            MainActor.assumeIsolated { self?.routeChanged(reason, to: Player.currentOutput()) }
        }
    }

    func interruption(_ type: AVAudioSession.InterruptionType?, _ options: AVAudioSession.InterruptionOptions) {
        if type == .began, isPlaying {
            pause(because: .interrupted)
            resumeAfterInterruption = true
        } else if type == .ended, resumeAfterInterruption {
            resumeAfterInterruption = false
            if options.contains(.shouldResume) { play() }
        }
    }

    func routeChanged(_ reason: AVAudioSession.RouteChangeReason?, to new: ListeningEvent.Output) {
        // Log the pause against the output that went away, then the change itself.
        if reason == .oldDeviceUnavailable { pause(because: .outputDisconnected) }
        guard new != output else { return }
        output = new
        emit(.output)
    }

    private func observe(_ name: Notification.Name, _ handler: @escaping @Sendable (Notification) -> Void) {
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: handler)
    }

    private static func currentOutput() -> ListeningEvent.Output {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else {
            return .init(name: "None", type: "none")
        }
        let type = switch port.portType {
        case .builtInSpeaker, .builtInReceiver: "speaker"
        case .headphones, .usbAudio, .lineOut: "wired"
        case .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: "bluetooth"
        case .carAudio: "car"
        case .airPlay: "airplay"
        default: port.portType.rawValue
        }
        return .init(name: port.portName, type: type)
    }

    // MARK: Lock screen, car and headphone controls

    private func addRemoteCommands() {
        let centre = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (Player) -> Void) {
            command.addTarget { @Sendable [weak self] _ in
                Task { @MainActor in if let self { action(self) } }
                return .success
            }
        }
        on(centre.playCommand) { $0.play() }
        on(centre.pauseCommand) { $0.pause() }
        on(centre.togglePlayPauseCommand) { $0.toggle() }
        centre.skipForwardCommand.preferredIntervals = [Self.skipForward as NSNumber]
        centre.skipBackwardCommand.preferredIntervals = [Self.skipBack as NSNumber]
        on(centre.skipForwardCommand) { $0.skip(by: Player.skipForward) }
        on(centre.skipBackwardCommand) { $0.skip(by: -Player.skipBack) }
        // Steering wheels send next and previous. Without chapters, they skip too.
        on(centre.nextTrackCommand) { $0.nextChapter() }
        on(centre.previousTrackCommand) { $0.previousChapter() }
        centre.changePlaybackPositionCommand.addTarget { @Sendable [weak self] event in
            guard let time = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor in self?.seek(to: time) }
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let episode else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: episode.show.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? speed : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: speed,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        let current = chapter(at: position)
        if let current {
            info[MPNowPlayingInfoPropertyChapterNumber] = current
            info[MPNowPlayingInfoPropertyChapterCount] = chapters.count
            // Car displays rarely show chapters, but most have a line for an album.
            info[MPMediaItemPropertyAlbumTitle] = chapters[current].title
        }
        showArtwork(current.flatMap { chapters[$0].image } ?? episode.artwork)
        info[MPMediaItemPropertyArtwork] = artwork
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// The last picture stays until the new one has loaded.
    private func showArtwork(_ url: URL?) {
        guard let url, url != shownArtwork else { return }
        shownArtwork = url
        artworkTask?.cancel()
        artworkTask = Task {
            guard let image = await images?.image(url, .full), !Task.isCancelled else { return }
            artwork = Self.artwork(image)
            updateNowPlaying()
        }
    }

    /// Outside the main actor because the system asks for the image on its own queue.
    private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
