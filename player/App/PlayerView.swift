import SwiftUI

extension Color {
    // Taken from each show's artwork in a later slice.
    static let showBackground = Color(red: 1, green: 0.353, blue: 0.122)
    static let ink = Color(red: 0.078, green: 0.067, blue: 0.059)
}

struct PlayerView: View {
    let model: AppModel
    let episode: Episode
    @State private var showingLog = false
    @State private var showingEpisodes = false
    /// Where the slider is while it's being dragged, so one drag logs one seek.
    @State private var dragging: Double?

    private var player: Player { model.player }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(episode.show.title)
                .font(.system(size: 64, weight: .black))
                .tracking(-2)
                .lineLimit(3)
                .minimumScaleFactor(0.5)
            Text(episode.title).font(.title2)
            Spacer(minLength: 0)
            Text(player.duration > 0 ? clock(player.duration - (dragging ?? player.position)) : "–:––")
                .font(.system(size: 88, weight: .black))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityLabel("Time left")
                .accessibilityValue(clock(player.duration - player.position))
            Text("left of \(clock(player.duration)) · \(player.output.name)").font(.headline)
            if let problem = player.problem ?? model.logProblem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.bold())
            }
            Slider(
                value: Binding(get: { dragging ?? player.position }, set: { dragging = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if !editing, let target = dragging {
                    player.seek(to: target)
                    dragging = nil
                }
            }
            .accessibilityLabel("Position")
            controls
            footer
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
        .tint(.ink)
        .background(Color.showBackground.ignoresSafeArea())
        .sheet(isPresented: $showingLog) { LogView(model: model) }
        .sheet(isPresented: $showingEpisodes) {
            EpisodesView(model: model) { showingEpisodes = false }
                .presentationDragIndicator(.visible)
        }
    }

    private var controls: some View {
        HStack {
            Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(by: -Player.skipBack) }
                .frame(minWidth: 64, minHeight: 64)
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play", action: player.toggle)
                .labelStyle(.titleOnly)
                .font(.title.weight(.black))
                .frame(width: 148, height: 76)
                .foregroundStyle(Color.showBackground)
                .background(Color.ink, in: .capsule)
            Spacer()
            Button("Forward 30 seconds", systemImage: "goforward.30") { player.skip(by: Player.skipForward) }
                .frame(minWidth: 64, minHeight: 64)
        }
        .font(.largeTitle)
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            Menu("\(player.speed.formatted())× speed") {
                ForEach(Player.speeds, id: \.self) { speed in
                    Button("\(speed.formatted())×") { player.setSpeed(speed) }
                }
            }
            Spacer()
            Button("Episodes") { showingEpisodes = true }
            Spacer()
            Button("Listening log") { showingLog = true }
        }
        .font(.headline)
        .frame(minHeight: 44)
    }
}

/// The latest events, mainly for checking the log on a test drive.
struct LogView: View {
    let model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Array(model.recent.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading) {
                    Text(title(event)).font(.headline)
                    Text(event.episode.title).font(.subheadline)
                    Text("\(event.ts.formatted(date: .omitted, time: .standard)) · \(place(event)) · \(event.output.name) (\(event.output.type))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .overlay {
                if model.recent.isEmpty {
                    ContentUnavailableView("Nothing yet", systemImage: "waveform", description: Text("Press play and every action shows up here."))
                }
            }
            .navigationTitle("Listening log")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let latest = model.recent.first { ShareLink(item: model.log.file(for: latest.ts)) }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func title(_ event: ListeningEvent) -> String {
        let name = event.event.rawValue.capitalized
        guard let reason = event.reason else { return name }
        return "\(name): \(reason.rawValue.replacingOccurrences(of: "_", with: " "))"
    }

    private func place(_ event: ListeningEvent) -> String {
        let end = clock(Double(event.position))
        return event.from.map { "\(clock(Double($0))) to \(end)" } ?? end
    }
}

private func clock(_ seconds: Double) -> String {
    let duration = Duration.seconds(max(0, seconds.rounded()))
    return duration.formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}
