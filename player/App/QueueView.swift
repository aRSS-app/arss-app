import SwiftUI

/// What's playing next. Tap to play now, drag to reorder, swipe to remove.
struct QueueView: View {
    let model: AppModel
    let chosen: () -> Void

    private var queue: Queue { model.queue }

    var body: some View {
        List {
            Heading("Queue")
                .padding(.bottom, 20)
                .plainRow()
            if queue.episodes.isEmpty {
                Text("Nothing queued. Tap + beside an episode to add it, or turn on automatic queueing in a show's settings.").font(.title3).plainRow()
            }
            ForEach(queue.episodes) { episode in
                let colour = model.library.colours[episode.show.feed]
                Button {
                    model.choose(episode)
                    chosen()
                } label: {
                    HStack(spacing: 14) {
                        Avatar(url: episode.artwork, title: episode.title, store: model.library.artwork)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(episode.title).font(.title3.weight(.black)).tightLines().multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 5) {
                                DownloadMark(state: model.downloads.state(of: episode))
                                Text([episode.show.title, model.place(in: episode)].compactMap(\.self).joined(separator: " · "))
                            }
                            .font(.subheadline)
                        }
                        Spacer(minLength: 0)
                        if !queue.isAutomatic(episode) {
                            Image(systemName: "pin.fill").font(.subheadline).accessibilityLabel("Placed by you")
                        }
                        Image(systemName: "line.3.horizontal").font(.headline).accessibilityHidden(true)
                    }
                    .padding(.vertical, 14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(colour.ink))
                .plainRow(Color(colour))
                .swipeActions {
                    Button("Remove", role: .destructive) { queue.remove(episode) }
                }
            }
            .onMove { queue.move(from: $0, to: $1) }
        }
        .listStyle(.plain)
        .toolbar {
            if !queue.episodes.isEmpty { Button("Clear") { queue.clear() } }
        }
    }
}
