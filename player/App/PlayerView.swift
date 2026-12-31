import SwiftUI

extension Color {
    init(_ colour: ShowColour) { self.init(.sRGB, red: colour.red, green: colour.green, blue: colour.blue) }
}

extension View {
    /// Fills the screen with a show's colour, with everything on it in its ink.
    func showColours(_ colour: ShowColour) -> some View {
        foregroundStyle(Color(colour.ink))
            .tint(Color(colour.ink))
            .background(Color(colour).ignoresSafeArea())
            // Keeps the status bar and system buttons readable too.
            .preferredColorScheme(colour.ink == .lightInk ? .dark : .light)
    }
}

struct PlayerView: View {
    let model: AppModel
    let episode: Episode
    @State private var showingLog = false
    @State private var showingShows = false
    /// Where the slider is while it's being dragged, so one drag logs one seek.
    @State private var dragging: Double?

    private var player: Player { model.player }
    private var colour: ShowColour { model.library.colours[episode.show.feed] }

    var body: some View {
        GeometryReader { screen in
            VStack(spacing: 0) {
                // Half the screen, giving way if large text needs the room. The gap below only gets what's left.
                ArtworkImage(url: episode.artwork, size: .full, store: model.library.artwork) {
                    Heading(episode.show.title).padding(28)
                }
                .frame(maxHeight: (screen.size.height + screen.safeAreaInsets.bottom) / 2)
                .overlay(alignment: .top) {
                    // Keeps the clock and battery readable over a busy cover.
                    LinearGradient(colors: [Color(colour).opacity(0.85), Color(colour).opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 80)
                }
                titles.layoutPriority(1)
                Spacer(minLength: 0).layoutPriority(-1)
                details.layoutPriority(1)
            }
        }
        .ignoresSafeArea(edges: .top)
        .showColours(colour)
        .task(id: episode.show.feed) {
            if let show = model.library.show(episode.show.feed), !model.library.colours.isKnown(show.url) { await model.library.open(show) }
        }
        .sheet(isPresented: $showingLog) { LogView(model: model) }
        .sheet(isPresented: $showingShows) {
            ShowsView(model: model) { showingShows = false }
                .presentationDragIndicator(.visible)
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episode.title).font(.title2.weight(.black)).lineLimit(2)
            Text(episode.show.title).font(.headline)
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(player.duration > 0 ? clock(player.duration - (dragging ?? player.position)) : "–:––")
                .font(.system(size: 72, weight: .black))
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
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                .foregroundStyle(Color(colour))
                .background(Color(colour.ink), in: .capsule)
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
            Button("Shows") { showingShows = true }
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
