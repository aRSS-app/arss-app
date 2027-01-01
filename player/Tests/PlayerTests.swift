import AVFoundation
import Testing
@testable import aRSSPlayer

/// Runs the real player on a silent file, so there's no network.
@MainActor @Suite(.serialized)
struct PlayerTests {
    private let defaults = UserDefaults(suiteName: UUID().uuidString)!
    private let temporary = TemporaryFolder()
    private let speaker = ListeningEvent.Output(name: "Speaker", type: "speaker")

    private func episode(seconds: Double) throws -> Episode {
        let url = temporary.url.appending(path: "\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1))
        let frames = AVAudioFrameCount(seconds * 8000)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer)
        return Episode(
            show: .init(title: "Show", feed: URL(string: "https://example.com/feed")!),
            title: "Episode", guid: url.lastPathComponent, url: url, duration: seconds
        )
    }

    /// Collects a known number of events, giving up after ten seconds.
    private func next(_ count: Int, from stream: AsyncStream<ListeningEvent>) async -> [ListeningEvent] {
        let collector = Task {
            var events: [ListeningEvent] = []
            for await event in stream {
                events.append(event)
                if events.count == count { break }
            }
            return events
        }
        let timeout = Task { try await Task.sleep(for: .seconds(10)); collector.cancel() }
        defer { timeout.cancel() }
        return await collector.value
    }

    @Test func quickSkipsAddUpAndRecordWhereTheyStarted() async throws {
        let player = Player(episode: try episode(seconds: 300), defaults: defaults)
        let stream = player.events()
        player.play()
        player.skip(by: 30)
        player.skip(by: 30)
        player.seek(to: 200)
        player.setSpeed(1.5)
        player.pause()
        let events = await next(6, from: stream)
        #expect(events.map(\.event) == [.play, .skip, .skip, .seek, .speed, .pause])
        #expect(events.map(\.from) == [nil, 0, 30, 60, nil, nil])
        #expect(events.map(\.position) == [0, 30, 60, 200, 200, 200])
        #expect(events.last?.speed == 1.5)
        #expect(events.last?.reason == .tapped)
    }

    @Test func jumpsStayInsideTheEpisode() async throws {
        let player = Player(episode: try episode(seconds: 60), defaults: defaults)
        player.skip(by: -15)
        #expect(player.position == 0)
        player.seek(to: 500)
        #expect(player.position == 60)
    }

    @Test func picksUpWhereItLeftOff() async throws {
        let episode = try episode(seconds: 300)
        Player(episode: episode, defaults: defaults).seek(to: 120)
        #expect(Player(episode: episode, defaults: defaults).position == 120)
    }

    @Test func interruptionPausesThenResumes() async throws {
        let player = Player(episode: try episode(seconds: 60), defaults: defaults)
        let stream = player.events()
        player.play()
        player.interruption(.began, [])
        #expect(!player.isPlaying)
        player.interruption(.ended, .shouldResume)
        #expect(player.isPlaying)
        player.pause()
        let events = await next(4, from: stream)
        #expect(events.map(\.event) == [.play, .pause, .play, .pause])
        #expect(events.map(\.reason) == [nil, .interrupted, nil, .tapped])
    }

    @Test func pausingDuringAnInterruptionStaysPaused() async throws {
        let player = Player(episode: try episode(seconds: 60), defaults: defaults)
        player.play()
        player.interruption(.began, [])
        player.pause()
        player.interruption(.ended, .shouldResume)
        #expect(!player.isPlaying)
    }

    @Test func losingAnOutputIsLoggedAgainstThatOutput() async throws {
        let player = Player(episode: try episode(seconds: 60), defaults: defaults)
        player.play()
        let airPods = ListeningEvent.Output(name: "AirPods", type: "bluetooth")
        let stream = player.events()
        player.routeChanged(.newDeviceAvailable, to: airPods)
        player.routeChanged(.oldDeviceUnavailable, to: speaker)
        let events = await next(3, from: stream)
        #expect(events.map(\.event) == [.output, .pause, .output])
        #expect(events.map(\.output) == [airPods, airPods, speaker])
        #expect(events.map(\.reason) == [nil, .outputDisconnected, nil])
    }

    @Test func logsProgressThenFinishes() async throws {
        let player = Player(episode: try episode(seconds: 3), progressInterval: 1, defaults: defaults)
        let stream = player.events()
        player.play()
        var kinds: [ListeningEvent.Kind] = []
        var last: ListeningEvent?
        while last?.event != .finished, let event = await next(1, from: stream).first {
            kinds.append(event.event)
            last = event
        }
        #expect(kinds.contains(.progress))
        #expect(last?.event == .finished)
        #expect(last?.position == 3)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
    }

    @Test func aBrokenEpisodeSaysSo() async throws {
        var broken = try episode(seconds: 1)
        broken.url = URL.temporaryDirectory.appending(path: "missing.mp3")
        let player = Player(episode: broken, defaults: defaults)
        let stream = player.events()
        player.play()
        let events = await next(2, from: stream)
        #expect(events.last?.reason == .failed)
        #expect(player.problem != nil)
    }

    @Test func switchingEpisodeClosesOffTheOldOneAndKeepsItsPlace() async throws {
        let (first, second) = (try episode(seconds: 300), try episode(seconds: 60))
        let player = Player(defaults: defaults)
        let stream = player.events()
        player.start(first)
        player.seek(to: 120)
        player.start(second)
        #expect(player.position == 0)
        #expect(player.duration == 60)
        player.start(first)
        #expect(player.position == 120)
        let events = await next(6, from: stream)
        #expect(events.map(\.event) == [.play, .seek, .pause, .play, .pause, .play])
        #expect(events.map(\.reason) == [nil, nil, .switched, nil, .switched, nil])
        #expect(events.map(\.episode.guid) == [first, first, first, second, second, first].map(\.guid))
        #expect(events.map(\.position) == [0, 120, 120, 0, 0, 120])
        #expect(player.progress(of: first) == .started(120))
    }

    @Test func choosingTheCurrentEpisodeCarriesOn() async throws {
        let episode = try episode(seconds: 300)
        let player = Player(defaults: defaults)
        let stream = player.events()
        player.start(episode)
        player.start(episode)
        player.pause()
        player.start(episode)
        let events = await next(3, from: stream)
        #expect(events.map(\.event) == [.play, .pause, .play])
    }

    @Test func playbackMovesOnFromTheSavedPlace() async throws {
        let episode = try episode(seconds: 300)
        Player(episode: episode, defaults: defaults).seek(to: 120)
        let player = Player(progressInterval: 1, defaults: defaults)
        let stream = player.events()
        player.start(episode)
        let events = await next(3, from: stream)
        #expect(events.map(\.event) == [.play, .progress, .progress])
        #expect((121...124).contains(events.last?.position ?? 0))
    }

    @Test func aFinishedEpisodeCountsAsPlayed() async throws {
        let episode = try episode(seconds: 1)
        let player = Player(defaults: defaults)
        #expect(player.progress(of: episode) == .unplayed)
        let stream = player.events()
        player.start(episode)
        #expect(await next(2, from: stream).last?.event == .finished)
        #expect(player.progress(of: episode) == .played)
    }

    @Test func playingAFinishedEpisodeAgainMeansItIsNotFinished() async throws {
        let player = Player(defaults: defaults)
        #expect(player.isFinished)
        let stream = player.events()
        player.start(try episode(seconds: 1))
        #expect(!player.isFinished)
        #expect(await next(2, from: stream).last?.event == .finished)
        #expect(player.isFinished)
        player.play()
        #expect(!player.isFinished)
    }

    @Test func skipsWorkBeforeTheLengthIsKnown() async throws {
        var episode = try episode(seconds: 300)
        episode.duration = 0
        let player = Player(episode: episode, defaults: defaults)
        player.skip(by: 30)
        #expect(player.position == 30)
    }

    @Test func nothingChosenMeansNothingHappens() async throws {
        let player = Player(defaults: defaults)
        player.play()
        player.skip(by: 30)
        #expect(!player.isPlaying)
        #expect(player.position == 0)
    }

    @Test func draggingToTheEndFinishesAndSaysSo() async throws {
        let player = Player(defaults: defaults)
        var finished = 0
        player.onFinish = { finished += 1 }
        let stream = player.events()
        player.start(try episode(seconds: 60))
        player.seek(to: 60)
        let events = await next(3, from: stream)
        #expect(events.map(\.event) == [.play, .seek, .finished])
        #expect(finished == 1)
    }

    @Test func movesBetweenChaptersAndLogsThem() async throws {
        let episode = try episode(seconds: 300)
        let player = Player(episode: episode, defaults: defaults)
        let stream = player.events()
        player.play()
        // Chapters turn up after it's started. The last is past the end.
        player.use([0, 100, 200, 900].map { Chapter(start: $0, title: "From \(Int($0))") }, for: episode)
        player.nextChapter()
        player.nextChapter()
        player.skip(by: 10)
        player.previousChapter()
        player.previousChapter()
        player.seek(to: 250)
        // There's no next one, so it skips.
        player.nextChapter()
        player.pause()

        let events = await next(9, from: stream)
        #expect(events.map(\.position) == [0, 100, 200, 210, 200, 100, 250, 280, 280])
        #expect(events.map { $0.chapter?.start } == [nil, 100, 200, 200, 200, 100, 200, 200, 200])
        #expect(events.last?.chapter == .init(title: "From 200", start: 200, end: 300))
        #expect(player.chapters.count == 3)
    }

    @Test func playingIntoAChapterIsLogged() async throws {
        let episode = try episode(seconds: 60)
        let player = Player(episode: episode, defaults: defaults)
        player.use([Chapter(start: 0, title: "One"), Chapter(start: 2, title: "Two")], for: episode)
        let stream = player.events()
        player.play()
        let events = await next(2, from: stream)
        player.pause()
        #expect(events.map(\.event) == [.play, .chapter])
        #expect(events.map { $0.chapter?.title } == ["One", "Two"])
        #expect(events.last?.position == 2)
    }

    @Test func chaptersForAnotherEpisodeAreIgnored() throws {
        let player = Player(episode: try episode(seconds: 60), defaults: defaults)
        player.use([Chapter(start: 0, title: "One")], for: try episode(seconds: 60))
        #expect(player.chapters.isEmpty)
        #expect(player.chapter(at: 10) == nil)
    }
}
