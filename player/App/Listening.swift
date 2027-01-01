import Foundation

/// Time spent playing one episode, worked out from two neighbouring events in the log.
struct Stretch: Equatable, Sendable {
    var show: Episode.Show
    var episode: ListeningEvent.EpisodeID
    var duration: Int
    var start: Date
    var end: Date
    /// Where in the episode it began and ended.
    var from: Int
    var to: Int
    var speed: Double
    /// The kind of output, not its name.
    var output: String
    /// Stretches with the same number followed on without a pause or a jump.
    var run: Int
    var chapter: ListeningEvent.ChapterID?

    /// Real time, so an hour at 2× counts as half an hour.
    var seconds: Double { min(Double(to - from) / speed, end.timeIntervalSince(start) + 1) }
}

extension ListeningEvent {
    /// GUIDs are only unique within their own feed.
    var id: String { "\(show.feed.absoluteString) \(episode.guid)" }

    /// Works out what was listened to. A stretch cut short by a crash counts up to its last event.
    static func stretches(in events: [ListeningEvent]) -> [Stretch] {
        var stretches: [Stretch] = []
        var open: ListeningEvent?
        var run = 0
        for event in events.sorted(by: { $0.ts < $1.ts }) {
            // Playing again without a pause first means the app was closed in between.
            if let last = open, last.id == event.id, event.event != .play {
                let to = event.from ?? event.position
                if to > last.position, last.speed > 0 {
                    stretches.append(Stretch(
                        show: event.show, episode: event.episode, duration: event.duration, start: last.ts, end: event.ts,
                        from: last.position, to: to, speed: last.speed, output: last.output.type, run: run,
                        // They can turn up a moment after playing starts.
                        chapter: last.chapter ?? event.chapter.flatMap { $0.start <= last.position ? $0 : nil }
                    ))
                }
            }
            switch event.event {
            case .play:
                run += 1
                open = event
            case .pause, .finished: open = nil
            case .seek, .skip:
                run += 1
                if open?.id == event.id { open = event }
            case .speed, .output, .progress, .chapter:
                if open?.id == event.id { open = event }
            }
        }
        return stretches
    }
}

/// A week, month or year to look at.
struct Period: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case week, month, year

        var component: Calendar.Component {
            switch self {
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }
    }

    let kind: Kind
    let interval: DateInterval
    private let calendar: Calendar

    init(_ kind: Kind, containing date: Date = .now, calendar: Calendar = .current) {
        self.kind = kind
        self.calendar = calendar
        interval = calendar.dateInterval(of: kind.component, for: date)!
    }

    /// The period this many before (negative) or after this one.
    func moved(by count: Int) -> Period {
        Period(kind, containing: calendar.date(byAdding: kind.component, value: count, to: interval.start)!, calendar: calendar)
    }

    /// Each bar of its chart covers a day, or a month of a year.
    var unit: Calendar.Component { kind == .year ? .month : .day }

    var bars: [Date] {
        var dates: [Date] = []
        var date = interval.start
        while date < interval.end {
            dates.append(date)
            date = calendar.date(byAdding: unit, value: 1, to: date)!
        }
        return dates
    }

    func bar(for date: Date) -> Date { calendar.dateInterval(of: unit, for: date)!.start }

    func contains(_ date: Date) -> Bool { date >= interval.start && date < interval.end }

    var title: String {
        switch kind {
        case .week: (interval.start..<interval.end.addingTimeInterval(-1)).formatted(.interval.day().month(.abbreviated))
        case .month: interval.start.formatted(.dateTime.month(.wide).year())
        case .year: interval.start.formatted(.dateTime.year())
        }
    }
}

/// Totals for a period, all worked out afresh from the log.
struct ListeningSummary: Sendable {
    struct Bar: Identifiable, Equatable, Sendable {
        let id: Date
        var seconds: Double
    }

    struct ShowTotal: Identifiable, Sendable {
        var show: Episode.Show
        var seconds: Double
        var id: URL { show.feed }
    }

    struct EpisodeTotal: Identifiable, Hashable, Sendable {
        let id: String
        var feed: URL
        var guid: String
        var show: String
        var title: String
        var seconds: Double
        var last: Date
        var isFinished: Bool
        /// The furthest point heard, from 0 to 1. Nil if the length isn't known.
        var reached: Double?
    }

    struct Share: Identifiable, Equatable, Sendable {
        let id: String
        var seconds: Double
    }

    let period: Period
    /// The period's events, oldest first.
    let events: [ListeningEvent]
    let total: Double
    let bars: [Bar]
    /// Seconds for each hour of the day.
    let hours: [Double]
    let shows: [ShowTotal]
    let episodes: [EpisodeTotal]
    let outputs: [Share]
    let speeds: [Share]
    /// How many chapters were heard, by whether it was all of them.
    let chaptersInFull: Int
    let chaptersInPart: Int

    /// `events` should start a day early, so listening that began before the period isn't lost.
    init(_ events: [ListeningEvent], in period: Period, calendar: Calendar = .current) {
        self.period = period
        let stretches = ListeningEvent.stretches(in: events).filter { period.contains($0.start) }
        self.events = events.filter { period.contains($0.ts) }.sorted { $0.ts < $1.ts }
        total = stretches.reduce(0) { $0 + $1.seconds }

        var bars: [Date: Double] = [:], outputs: [String: Double] = [:], speeds: [String: Double] = [:]
        var hours = [Double](repeating: 0, count: 24)
        var shows: [URL: ShowTotal] = [:], episodes: [String: EpisodeTotal] = [:]
        let finished = Set(self.events.filter { $0.event == .finished }.map(\.id))
        for stretch in stretches {
            let seconds = stretch.seconds
            bars[period.bar(for: stretch.start), default: 0] += seconds
            hours[calendar.component(.hour, from: stretch.start)] += seconds
            outputs[stretch.output, default: 0] += seconds
            speeds["\(stretch.speed.formatted())×", default: 0] += seconds
            // Stretches are in order, so the last title seen is the latest.
            shows[stretch.show.feed, default: ShowTotal(show: stretch.show, seconds: 0)].seconds += seconds
            shows[stretch.show.feed]?.show = stretch.show

            let id = "\(stretch.show.feed.absoluteString) \(stretch.episode.guid)"
            let reached = stretch.duration > 0 ? min(1, Double(stretch.to) / Double(stretch.duration)) : nil
            let before = episodes[id]
            episodes[id] = EpisodeTotal(
                id: id, feed: stretch.show.feed, guid: stretch.episode.guid, show: stretch.show.title, title: stretch.episode.title,
                seconds: (before?.seconds ?? 0) + seconds, last: stretch.end, isFinished: finished.contains(id),
                reached: [before?.reached, reached].compactMap(\.self).max()
            )
        }
        self.bars = period.bars.map { Bar(id: $0, seconds: bars[$0] ?? 0) }
        self.hours = hours
        self.shows = shows.values.sorted { ($1.seconds, $0.show.title) < ($0.seconds, $1.show.title) }
        self.episodes = episodes.values.sorted { $0.last > $1.last }
        func shares(_ totals: [String: Double]) -> [Share] {
            totals.map { Share(id: $0, seconds: $1) }.sorted { ($1.seconds, $0.id) < ($0.seconds, $1.id) }
        }
        self.outputs = shares(outputs)
        self.speeds = shares(speeds)

        let heard = Dictionary(grouping: stretches) { "\($0.show.feed.absoluteString) \($0.episode.guid)" }.values.flatMap { stretches in
            let parts = EpisodeHistory.parts(stretches)
            return Set(stretches.compactMap(\.chapter)).map { ChapterHeard(title: $0.title, start: $0.start, end: $0.end, parts: parts) }
        }
        chaptersInFull = heard.count { $0.state == .full }
        chaptersInPart = heard.count { $0.state == .part }
    }
}

/// How much of a chapter has been played.
struct ChapterHeard: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case full, part, skipped
        /// Later than anything that's been played.
        case ahead
    }

    var title: String
    var start: Int
    var end: Int
    /// From 0 to 1.
    var heard: Double
    var isReplayed: Bool
    private var isAhead: Bool

    init(title: String, start: Int, end: Int, parts: [EpisodeHistory.Part]) {
        self.title = title
        self.start = start
        self.end = end
        func overlap(_ parts: [EpisodeHistory.Part]) -> Double {
            Double(parts.reduce(0) { $0 + max(0, min($1.to, end) - max($1.from, start)) }) / Double(max(1, end - start))
        }
        heard = overlap(parts)
        isAhead = start >= parts.last?.to ?? 0
        // Going back a few seconds isn't playing it again.
        isReplayed = overlap(parts.filter { $0.plays > 1 }) >= 0.5
    }

    /// With some leeway at both ends: a jump can clip the end, or land just inside one that wasn't wanted.
    var state: State {
        if heard >= 0.9 { return .full }
        if heard * Double(end - start) >= 5 { return .part }
        return isAhead ? .ahead : .skipped
    }
}

/// Everything that happened to one episode.
struct EpisodeHistory: Sendable {
    /// A part of the episode, and how many times it was played.
    struct Part: Equatable, Sendable {
        var from: Int
        var to: Int
        var plays: Int
    }

    /// Listening with no more than half an hour between events.
    struct Sitting: Identifiable, Sendable {
        let id: Int
        /// Without the regular progress events, which only matter to the sums.
        var events: [ListeningEvent]
        var parts: [Part]
        var seconds: Double
        var start: Date
    }

    let duration: Int
    let parts: [Part]
    let seconds: Double
    /// Latest first.
    let sittings: [Sitting]
    /// In order. Without the feed's own list, only those the log has seen.
    let chapters: [ChapterHeard]

    /// How much of the episode has been heard at least once, from 0 to 1.
    var heard: Double {
        duration > 0 ? min(1, Double(parts.reduce(0) { $0 + $1.to - $1.from }) / Double(duration)) : 0
    }

    init(_ events: [ListeningEvent], chapters known: [Chapter] = []) {
        let events = events.sorted { $0.ts < $1.ts }
        let stretches = ListeningEvent.stretches(in: events)
        // The last known length, but always long enough to show everything played.
        duration = max(events.last { $0.duration > 0 }?.duration ?? 0, stretches.map(\.to).max() ?? 0)
        let parts = Self.parts(stretches), length = duration
        self.parts = parts
        if known.isEmpty {
            // Shows can change a chapter after it was logged, so the latest version counts.
            chapters = Dictionary(events.compactMap(\.chapter).map { ($0.start, $0) }) { $1 }.values.sorted { $0.start < $1.start }
                .map { ChapterHeard(title: $0.title, start: $0.start, end: $0.end, parts: parts) }
        } else {
            let within = known.filter { Int($0.start) < length }
            chapters = within.enumerated().map { index, chapter in
                let end = index + 1 < within.count ? Int(within[index + 1].start) : length
                return ChapterHeard(title: chapter.title, start: Int(chapter.start), end: end, parts: parts)
            }
        }
        seconds = stretches.reduce(0) { $0 + $1.seconds }

        var groups: [[ListeningEvent]] = []
        for event in events {
            if let last = groups.last?.last, event.ts.timeIntervalSince(last.ts) <= 30 * 60 {
                groups[groups.count - 1].append(event)
            } else {
                groups.append([event])
            }
        }
        sittings = groups.enumerated().map { index, group in
            let within = ListeningEvent.stretches(in: group)
            return Sitting(
                id: index, events: group.filter { $0.event != .progress }, parts: Self.parts(within),
                seconds: within.reduce(0) { $0 + $1.seconds }, start: group[0].ts
            )
        }
        .filter { !$0.events.isEmpty }
        .reversed()
    }

    /// Splits the episode wherever the number of plays changes.
    fileprivate static func parts(_ stretches: [Stretch]) -> [Part] {
        var changes: [Int: Int] = [:]
        for stretch in stretches {
            changes[stretch.from, default: 0] += 1
            changes[stretch.to, default: 0] -= 1
        }
        var parts: [Part] = []
        var plays = 0, from = 0
        for (place, change) in changes.sorted(by: { $0.key < $1.key }) where change != 0 {
            if plays > 0 { parts.append(Part(from: from, to: place, plays: plays)) }
            plays += change
            from = place
        }
        return parts
    }
}
