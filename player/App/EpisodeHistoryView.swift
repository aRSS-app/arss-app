import SwiftUI

/// One episode's listening: which parts were heard, and each time it was played.
struct EpisodeHistoryView: View {
    let model: AppModel
    let episode: ListeningSummary.EpisodeTotal
    @State private var history: EpisodeHistory?
    @State private var sharing = false

    private var colour: ShowColour { model.library.colours[episode.feed] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(episode.show).font(.headline)
                    Text(episode.title).font(.largeTitle.weight(.black)).tightLines(0.9).accessibilityAddTraits(.isHeader)
                }
                if let history {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(history.heardText).font(.title3.weight(.black))
                        PartsStrip(parts: history.parts, duration: history.duration, marks: history.chapters.map(\.start)).frame(height: 64)
                        HStack {
                            Text("0:00")
                            Spacer()
                            Text(clock(Double(history.duration)))
                        }
                        .font(.subheadline.weight(.bold)).monospacedDigit()
                        HStack(spacing: 16) {
                            key("Heard", PartsStrip.once)
                            if history.parts.contains(where: { $0.plays > 1 }) { key("Replayed", PartsStrip.again) }
                            key("Not heard", PartsStrip.never)
                        }
                        .font(.subheadline)
                    }
                    if !history.chapters.isEmpty { chapters(history.chapters) }
                    ForEach(history.sittings) { sitting($0, duration: history.duration) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .showColours(colour)
        .toolbar {
            Button("Share a picture", systemImage: "square.and.arrow.up") { sharing = true }.disabled(history == nil)
        }
        .task(id: model.logged) {
            // All of it, as an episode is often finished weeks after it was started.
            let events = await model.log.events(), id = episode.id
            let chapters = await model.knownChapters(feed: episode.feed, guid: episode.guid)
            history = await Task.detached { EpisodeHistory(events.filter { $0.id == id }, chapters: chapters) }.value
        }
        .sheet(isPresented: $sharing) {
            if let history { SharePictureView(model: model, subject: .episode(episode, history)) }
        }
    }

    private func chapters(_ chapters: [ChapterHeard]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Chapters").font(.title3.weight(.black)).accessibilityAddTraits(.isHeader)
            ForEach(chapters, id: \.start) { chapter in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(clock(Double(chapter.start))).monospacedDigit().opacity(0.8)
                    Text(chapter.title).fontWeight([.skipped, .ahead].contains(chapter.state) ? .regular : .bold)
                    Spacer(minLength: 0)
                    Text(chapter.outcome).fontWeight(.bold)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func sitting(_ sitting: EpisodeHistory.Sitting, duration: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(sitting.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())).font(.headline.weight(.black))
                Spacer()
                Text(listened(sitting.seconds)).font(.subheadline.weight(.bold))
            }
            PartsStrip(parts: sitting.parts, duration: duration).frame(height: 14)
            ForEach(Array(sitting.events.enumerated()), id: \.offset) { _, event in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(event.ts.formatted(.dateTime.hour().minute())).monospacedDigit().opacity(0.8)
                    Text(event.summary)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.top, 16)
        .overlay(alignment: .top) { Rectangle().frame(height: 2) }
    }

    private func key(_ name: String, _ opacity: Double) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).opacity(opacity).frame(width: 14, height: 14)
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(lineWidth: 1))
            Text(name)
        }
    }
}

private extension ChapterHeard {
    var outcome: String {
        switch state {
        case .full: isReplayed ? "Replayed" : "Heard"
        case .part: heard.formatted(.percent.precision(.fractionLength(0)))
        case .skipped: "Skipped"
        case .ahead: "Not reached"
        }
    }
}

extension EpisodeHistory {
    /// Rounded down, so it only says all of it when it was.
    var heardText: String { "Heard \(Int(heard * 100))% in \(listened(seconds))" }
}

/// An episode from start to end, filled in where it was played. Takes the colour of the text around it.
struct PartsStrip: View {
    static let never = 0.12, once = 0.5, again = 1.0

    let parts: [EpisodeHistory.Part]
    let duration: Int
    /// Where chapters start.
    var marks: [Int] = []

    var body: some View {
        GeometryReader { space in
            let scale = space.size.width / Double(max(1, duration))
            ZStack(alignment: .leading) {
                Rectangle().opacity(Self.never)
                ForEach(parts, id: \.from) { part in
                    Rectangle()
                        .opacity(part.plays > 1 ? Self.again : Self.once)
                        .frame(width: max(1, Double(part.to - part.from) * scale))
                        .offset(x: Double(part.from) * scale)
                }
                // Gaps, so whatever is behind shows through.
                ForEach(marks.filter { $0 > 0 }, id: \.self) { mark in
                    Rectangle().frame(width: 2).offset(x: Double(mark) * scale - 1).blendMode(.destinationOut)
                }
            }
        }
        .compositingGroup()
        .clipShape(.rect(cornerRadius: 4))
        .accessibilityHidden(true)
    }
}
