import AVKit
import SwiftUI

extension Color {
    init(_ colour: ShowColour) { self.init(.sRGB, red: colour.red, green: colour.green, blue: colour.blue) }
}

extension View {
    /// Pulls the lines of a wrapped title together. Before iOS 26 they keep the font's own spacing.
    @ViewBuilder func tightLines(_ factor: Double = 1) -> some View {
        if #available(iOS 26, *) { lineHeight(.multiple(factor: factor)) } else { self }
    }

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
    @State private var sheet: Sheet?
    /// Where the slider is while it's being dragged, so one drag logs one seek.
    @State private var dragging: Double?
    /// How far the cover has been turned, in degrees. Its other side has the show notes.
    @State private var turn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Sheet: Identifiable {
        case shows, queue, log
        var id: Self { self }
    }

    private var player: Player { model.player }
    private var colour: ShowColour { model.library.colours[episode.show.feed] }

    var body: some View {
        GeometryReader { screen in
            VStack(spacing: 0) {
                // Half the screen, giving way if large text needs the room. The gap below only gets what's left.
                TwoSided(turn: turn, fades: reduceMotion) { cover(isShowing: $0) } back: { notes(isShowing: $0) }
                    .frame(maxHeight: (screen.size.height + screen.safeAreaInsets.bottom) / 2)
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                        // Only clear sideways swipes, so it doesn't turn over while the notes are being scrolled.
                        let across = drag.translation.width
                        if abs(across) > 50, abs(across) > abs(drag.translation.height) * 2 { flip(across > 0 ? 180 : -180) }
                    })
                titles.layoutPriority(1)
                Spacer(minLength: 0).layoutPriority(-1)
                details.layoutPriority(1)
            }
        }
        .ignoresSafeArea(edges: .top)
        .showColours(colour)
        // The next episode starts with its cover.
        .onChange(of: episode.id) { turn = 0 }
        .task(id: episode.show.feed) {
            if let show = model.library.show(episode.show.feed), !model.library.colours.isKnown(show.url) { await model.library.open(show) }
        }
        .sheet(item: $sheet) { page in
            switch page {
            case .log: LogView(model: model)
            case .shows, .queue:
                ShowsView(model: model, opening: page == .queue ? .queue : nil) { sheet = nil }
                    .presentationDragIndicator(.visible)
            }
        }
    }

    private func flip(_ degrees: Double) {
        withAnimation(.spring(duration: 0.6, bounce: 0.15)) { turn += degrees }
    }

    private func cover(isShowing: Bool) -> some View {
        ArtworkImage(url: episode.artwork, size: .full, store: model.library.artwork) {
            Heading(episode.show.title).padding(28)
        }
        .overlay(alignment: .top) {
            // Keeps the clock and battery readable over a busy cover.
            LinearGradient(colors: [Color(colour).opacity(0.85), Color(colour).opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 80)
        }
        .overlay(alignment: .bottom) {
            // Always dark, to be readable on any artwork.
            HStack(spacing: 8) {
                Button("Show notes", systemImage: "text.alignleft") { flip(-180) }
                    .labelStyle(.iconOnly)
                    .font(.headline.weight(.bold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color(ShowColour.lightInk))
                    .background(Color(ShowColour.darkInk).opacity(0.7), in: .circle)
                    .contentShape(.circle)
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
                nextUp
            }
            .padding(16)
            .modifier(Present(isShowing))
        }
    }

    private func notes(isShowing: Bool) -> some View {
        NotesView(model: model, episode: episode, colour: colour, isPage: false, isShowing: isShowing) { player.seek(to: $0) }
            .background(Color(colour))
            .overlay(alignment: .bottom) {
                // Clears the text from behind the button, and hints that there's more.
                LinearGradient(stops: [.init(color: Color(colour).opacity(0), location: 0), .init(color: Color(colour), location: 0.35)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 76)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottom) { Rectangle().frame(height: 3) }
            // Where the button on the front ends up when it's turned over.
            .overlay(alignment: .bottomTrailing) {
                Button("Show cover", systemImage: "photo") { flip(180) }
                    .labelStyle(.iconOnly)
                    .font(.headline.weight(.bold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color(colour))
                    .background(Color(colour.ink), in: .circle)
                    .contentShape(.circle)
                    .buttonStyle(.plain)
                    .padding(16)
                    .modifier(Present(isShowing))
            }
    }

    /// What the queue plays next, over the corner of the cover.
    @ViewBuilder private var nextUp: some View {
        if let next = model.queue.episodes.first {
            Button { sheet = .queue } label: {
                Label("Next: \(next.title)", systemImage: Queue.icon)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .foregroundStyle(Color(ShowColour.lightInk))
                    .background(Color(ShowColour.darkInk).opacity(0.7), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(episode.title).font(.title2.weight(.black)).tightLines().lineLimit(2)
            Text(episode.show.title).font(.headline)
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            times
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

    /// Where you are, large, with the total beside it in the last third.
    private var times: some View {
        let position = clock(dragging ?? player.position)
        let total = player.duration > 0 ? clock(player.duration) : "–:––"
        return Thirds {
            Text(position)
                .font(.system(size: 72, weight: .black))
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(total)
                .font(.title2.weight(.bold))
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position")
        .accessibilityValue("\(position) of \(total)")
    }

    private var footer: some View {
        // One row, or two by two when large text needs it.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                shows.fixedSize()
                Spacer(minLength: 6)
                speed.fixedSize()
                Spacer(minLength: 6)
                // A long name, such as someone's AirPods, is cut short rather than breaking the row.
                output.frame(idealWidth: 90).layoutPriority(1)
                Spacer(minLength: 6)
                log.fixedSize()
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { shows; speed }
                GridRow { output; log }
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, -8)
    }

    private var shows: some View {
        Button { sheet = .shows } label: { Pill("Shows", icon: "chevron.left", colour: colour) }
    }

    private var speed: some View {
        Menu {
            ForEach(Player.speeds, id: \.self) { speed in
                Button("\(speed.formatted())×") { player.setSpeed(speed) }
            }
        } label: { Pill("\(player.speed.formatted())×", icon: "gauge.with.dots.needle.67percent", colour: colour) }
        .accessibilityLabel("Speed, \(player.speed.formatted())×")
    }

    private var output: some View {
        Pill(player.output.name, icon: player.output.icon, colour: colour)
            .accessibilityHidden(true)
            .overlay { OutputPicker(label: "Output, \(player.output.name)") }
    }

    private var log: some View {
        Button { sheet = .log } label: { Pill("Log", icon: "list.bullet", colour: colour) }
            .accessibilityLabel("Listening log")
    }
}

/// Takes controls away completely while they're on the side that's turned away.
private struct Present: ViewModifier {
    let isPresent: Bool

    init(_ isPresent: Bool) { self.isPresent = isPresent }

    func body(content: Content) -> some View {
        // They change over when the card is edge on, so there's nothing to animate.
        if isPresent { content.transition(.identity) }
    }
}

/// Splits a row into two thirds and one third, lined up on the text's baseline.
private struct Thirds: Layout {
    private let gap = 8.0

    private func widths(_ total: Double) -> [Double] { [(total - gap) * 2 / 3, (total - gap) / 3] }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        let heights = zip(subviews, widths(width)).map { $0.sizeThatFits(.init(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let proposals = widths(bounds.width).map { ProposedViewSize(width: $0, height: nil) }
        let baselines = zip(subviews, proposals).map { $0.dimensions(in: $1)[.lastTextBaseline] }
        let baseline = baselines.max() ?? 0
        var x = bounds.minX
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: x, y: bounds.minY + baseline - baselines[index]), proposal: proposals[index])
            x += (proposals[index].width ?? 0) + gap
        }
    }
}

/// A small button shape: the play button's ink at half strength.
private struct Pill: View {
    let text: String
    let icon: String
    let colour: ShowColour

    init(_ text: String, icon: String, colour: ShowColour) {
        self.text = text
        self.icon = icon
        self.colour = colour
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).symbolRenderingMode(.monochrome).imageScale(.small)
            Text(text).lineLimit(1)
        }
        .font(.subheadline.weight(.bold))
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .foregroundStyle(Color(colour.halfInk.ink))
        .background(Color(colour.ink).opacity(0.5), in: .capsule)
        .contentShape(.capsule)
    }
}

/// The system's own output picker, laid invisibly over a pill. It can only be opened by tapping its button.
private struct OutputPicker: UIViewRepresentable {
    let label: String

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .clear
        view.activeTintColor = .clear
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.isAccessibilityElement = true
        view.accessibilityTraits = .button
        view.accessibilityLabel = label
    }
}

private extension ListeningEvent.Output {
    var icon: String {
        switch type {
        case "none": "speaker.slash.fill"
        case "wired": "headphones"
        case "bluetooth": name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case "car": "car.fill"
        case "airplay": "airplayaudio"
        default: "speaker.wave.2.fill"
        }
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
