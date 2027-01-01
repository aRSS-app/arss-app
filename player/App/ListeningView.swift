import Charts
import SwiftUI

/// What's been listened to over a week, month or year.
struct ListeningView: View {
    enum Page: Hashable {
        case episode(ListeningSummary.EpisodeTotal), events
    }

    let model: AppModel
    @State private var period = Period(.week)
    @State private var summary: ListeningSummary?
    @State private var firstDay: Date?
    /// The bar being touched.
    @State private var touched: Date?
    @State private var sharing: Sharing?
    @State private var showsAllEpisodes = false
    @Environment(\.dismiss) private var dismiss

    private enum Sharing: Identifiable {
        case picture, data
        var id: Self { self }
    }

    /// Loads again when the period changes or something new is logged.
    private struct Loading: Equatable {
        var period: Period
        var logged: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 36) {
                    VStack(alignment: .leading, spacing: 16) {
                        Heading("Listening")
                        periods
                    }
                    if let summary {
                        if summary.total > 0 { totals(summary) } else { nothing }
                        if !summary.events.isEmpty {
                            NavigationLink(value: Page.events) {
                                HStack {
                                    Text("Every event").font(.title3.weight(.black))
                                    Spacer()
                                    Text(summary.events.count, format: .number).font(.headline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .episode(let episode): EpisodeHistoryView(model: model, episode: episode)
                case .events: EventsView(events: summary?.events ?? [])
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Share", systemImage: "square.and.arrow.up") {
                        Button("Share a picture", systemImage: "photo") { sharing = .picture }.disabled((summary?.total ?? 0) == 0)
                        Button("Export the log", systemImage: "doc.text") { sharing = .data }.disabled(firstDay == nil)
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(.primary)
        .onChange(of: period) { touched = nil }
        .task(id: Loading(period: period, logged: model.logged)) {
            let period = period
            firstDay = await model.log.firstDay()
            let events = await model.log.events(in: period.interval)
            let new = await Task.detached { ListeningSummary(events, in: period) }.value
            if !Task.isCancelled { summary = new }
        }
        .sheet(item: $sharing) { kind in
            switch kind {
            case .picture: if let summary { SharePictureView(model: model, subject: .period(summary)) }
            case .data: ExportView(log: model.log, period: period)
            }
        }
    }

    private var periods: some View {
        VStack(spacing: 8) {
            Picker("Period", selection: Binding(get: { period.kind }, set: { kind in
                // The latest part of what was showing, but never the future.
                period = Period(kind, containing: min(.now, period.interval.end.addingTimeInterval(-1)))
            })) {
                ForEach(Period.Kind.allCases, id: \.self) { Text($0.rawValue.capitalized) }
            }
            .pickerStyle(.segmented)
            HStack {
                step(-1, "Earlier", icon: "chevron.left").disabled(firstDay.map { period.interval.start <= $0 } ?? true)
                Spacer()
                Text(period.title).font(.headline.weight(.bold))
                Spacer()
                step(1, "Later", icon: "chevron.right").disabled(period.interval.end > .now)
            }
        }
    }

    private func step(_ count: Int, _ name: String, icon: String) -> some View {
        Button(name, systemImage: icon) {
            period = period.moved(by: count)
        }
        .labelStyle(.iconOnly)
        .font(.headline.weight(.bold))
        .frame(width: 44, height: 44)
        .contentShape(.rect)
    }

    private var nothing: some View {
        ContentUnavailableView("Nothing played", systemImage: "waveform", description: Text("What you play shows up here."))
    }

    @ViewBuilder private func totals(_ summary: ListeningSummary) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            let bar = touched.map(summary.period.bar).flatMap { date in summary.bars.first { $0.id == date } }
            VStack(alignment: .leading, spacing: 4) {
                Text(listened(bar?.seconds ?? summary.total))
                    .font(.system(size: 44, weight: .black)).tracking(-1).lineLimit(1).minimumScaleFactor(0.5)
                Text(bar.map { name(of: $0.id, in: summary.period) } ?? counts(summary)).font(.headline)
            }
            .accessibilityElement(children: .combine)
            BarsChart(bars: summary.bars, period: summary.period, touched: $touched)
        }
        section("Shows") {
            let most = summary.shows.first?.seconds ?? 1
            ForEach(summary.shows) { show in
                HStack(spacing: 14) {
                    let followed = model.library.show(show.id)
                    Avatar(url: followed?.artwork ?? model.library.colours.artwork(show.id), title: show.show.title, store: model.library.artwork)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(show.show.title).font(.headline.weight(.black))
                            Spacer()
                            Text(listened(show.seconds)).font(.subheadline.weight(.bold)).monospacedDigit()
                        }
                        ShareBar(share: show.seconds / most, colour: Color(model.library.colours[show.id]))
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        section("Time of day") { HoursChart(hours: summary.hours) }
        shares("Played on", summary.outputs) { outputName($0) }
        // One speed all along isn't worth a chart.
        if summary.speeds.count > 1 { shares("Speed", summary.speeds) { $0 } }
        if summary.chaptersInFull + summary.chaptersInPart > 0 {
            section("Chapters") {
                let counts = [("Heard in full", summary.chaptersInFull), ("Heard in part", summary.chaptersInPart)]
                ForEach(counts, id: \.0) { name, count in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(name).font(.headline)
                            Spacer()
                            Text(count, format: .number).font(.subheadline.weight(.bold)).monospacedDigit()
                        }
                        ShareBar(share: Double(count) / Double(counts.map(\.1).max()!), colour: .primary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        section("Episodes") {
            let few = 5
            VStack(spacing: 0) {
                ForEach(showsAllEpisodes ? summary.episodes : Array(summary.episodes.prefix(few))) { episode in
                    NavigationLink(value: Page.episode(episode)) { row(episode) }.buttonStyle(.plain)
                }
                if summary.episodes.count > few, !showsAllEpisodes {
                    Button("Show all \(summary.episodes.count)") { showsAllEpisodes = true }
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                }
            }
        }
    }

    private func row(_ episode: ListeningSummary.EpisodeTotal) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.headline.weight(.black)).multilineTextAlignment(.leading)
                Text([episode.show, listened(episode.seconds), outcome(episode)].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
        }
        .padding(.vertical, 14)
        .contentShape(.rect)
        .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
    }

    private func outcome(_ episode: ListeningSummary.EpisodeTotal) -> String? {
        if episode.isFinished { return "Finished" }
        return episode.reached.map { "Got to \($0.formatted(.percent.precision(.fractionLength(0))))" }
    }

    private func counts(_ summary: ListeningSummary) -> String {
        let count = summary.episodes.count, finished = summary.episodes.count { $0.isFinished }
        return "\(count) \(count == 1 ? "episode" : "episodes"), \(finished) finished"
    }

    private func name(of bar: Date, in period: Period) -> String {
        period.kind == .year ? bar.formatted(.dateTime.month(.wide).year()) : bar.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private func shares(_ title: String, _ shares: [ListeningSummary.Share], name: @escaping (String) -> String) -> some View {
        section(title) {
            let most = shares.first?.seconds ?? 1
            ForEach(shares) { share in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(name(share.id)).font(.headline)
                        Spacer()
                        Text(listened(share.seconds)).font(.subheadline.weight(.bold)).monospacedDigit()
                    }
                    ShareBar(share: share.seconds / most, colour: .primary)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.weight(.black)).accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// Listening time for each day, or each month of a year. Touch it to read one bar.
private struct BarsChart: View {
    let bars: [ListeningSummary.Bar]
    let period: Period
    @Binding var touched: Date?

    var body: some View {
        let scale = TimeScale(bars.map(\.seconds))
        let marked = touched.map(period.bar)
        Chart(bars) { bar in
            BarMark(x: .value("Date", bar.id, unit: period.unit), y: .value("Listened", bar.seconds / scale.unit), width: .ratio(0.7))
                .cornerRadius(4)
                .foregroundStyle(.primary.opacity(marked == nil || marked == bar.id ? 1 : 0.3))
                .accessibilityLabel(bar.id.formatted(period.kind == .year ? .dateTime.month(.wide) : .dateTime.weekday(.wide).day().month(.wide)))
                .accessibilityValue(listened(bar.seconds))
        }
        .chartXSelection(value: $touched)
        .chartXAxis {
            switch period.kind {
            case .week: AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
            case .month: AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.day()) }
            case .year: AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.narrow), centered: true) }
            }
        }
        .chartYAxis { scale.axis }
        .frame(height: 180)
    }
}

private struct HoursChart: View {
    let hours: [Double]

    var body: some View {
        let scale = TimeScale(hours)
        Chart(Array(hours.enumerated()), id: \.offset) { hour, seconds in
            RectangleMark(
                xStart: .value("Hour", Double(hour) + 0.15), xEnd: .value("Hour", Double(hour) + 0.85),
                yStart: .value("Listened", 0), yEnd: .value("Listened", seconds / scale.unit)
            )
                .cornerRadius(3)
                .foregroundStyle(.primary)
                .accessibilityLabel(name(hour))
                .accessibilityValue(listened(seconds))
        }
        .chartXScale(domain: 0...24)
        .chartXAxis {
            AxisMarks(values: [0, 6, 12, 18]) { value in
                AxisGridLine()
                AxisValueLabel(anchor: .topLeading) { if let hour = value.as(Int.self) { Text(name(hour)) } }
            }
        }
        .chartYAxis { scale.axis }
        .frame(height: 120)
    }

    /// As the phone writes times, 12 or 24 hour.
    private func name(_ hour: Int) -> String {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: .now)!.formatted(.dateTime.hour())
    }
}

/// Minutes for short listening and hours for long, so the axis has round numbers.
private struct TimeScale {
    let unit: Double

    init(_ seconds: [Double]) { unit = (seconds.max() ?? 0) >= 5400 ? 3600 : 60 }

    var axis: some AxisContent {
        AxisMarks(values: .automatic(desiredCount: 3)) { value in
            AxisGridLine()
            AxisValueLabel { if let number = value.as(Double.self) { Text("\(number.formatted()) \(unit == 3600 ? "hr" : "min")") } }
        }
    }
}

private struct ShareBar: View {
    let share: Double
    let colour: Color

    var body: some View {
        Capsule().fill(.primary.opacity(0.12))
            .overlay(alignment: .leading) {
                GeometryReader { space in
                    Capsule().fill(colour)
                        // A show's colour can be close to the background.
                        .overlay(Capsule().strokeBorder(.primary.opacity(0.35)))
                        .frame(width: max(10, space.size.width * share))
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
    }
}

/// The log itself, latest first.
private struct EventsView: View {
    let events: [ListeningEvent]

    var body: some View {
        List(Array(events.enumerated().reversed()), id: \.offset) { _, event in
            VStack(alignment: .leading, spacing: 2) {
                Text(event.summary).font(.headline)
                Text(event.episode.title).font(.subheadline)
                Text("\(event.ts.formatted(.dateTime.day().month().hour().minute().second())) · \(event.output.name) (\(event.output.type))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .listStyle(.plain)
        .navigationTitle("Every event")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// How long something was listened to. Less than a minute still counts as one.
func listened(_ seconds: Double) -> String {
    let minutes = seconds > 0 ? max(1, (seconds / 60).rounded()) : 0
    // The comma after the hours gets in the way in large type.
    return Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)).replacing(",", with: "")
}

func outputName(_ type: String) -> String {
    switch type {
    case "speaker": "Phone speaker"
    case "wired": "Wired headphones"
    case "bluetooth": "Bluetooth"
    case "car": "Car"
    case "airplay": "AirPlay"
    default: "Something else"
    }
}

extension ListeningEvent {
    /// The event in words.
    var summary: String {
        let place = clock(Double(position)), start = clock(Double(from ?? position))
        return switch event {
        case .play: "Played from \(place)"
        case .chapter: "Chapter: \(chapter?.title ?? "")"
        case .progress: "Still playing at \(place)"
        case .finished: "Finished"
        case .speed: "Speed changed to \(speed.formatted())×"
        case .output: "Switched to \(output.type == "none" ? "no output" : outputName(output.type))"
        case .seek: "Moved from \(start) to \(place)"
        case .skip: position < from ?? 0 ? "Went back from \(start) to \(place)" : "Skipped from \(start) to \(place)"
        case .pause:
            switch reason {
            case .interrupted: "Interrupted at \(place)"
            case .outputDisconnected: "Disconnected at \(place)"
            case .failed: "Stopped working at \(place)"
            case .switched: "Changed episode at \(place)"
            case .tapped, nil: "Paused at \(place)"
            }
        }
    }
}
