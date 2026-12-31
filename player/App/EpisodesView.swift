import SwiftUI

/// A show's episodes, newest first. Tapping one plays it.
struct EpisodesView: View {
    let model: AppModel
    let subscription: Subscription
    /// Called once an episode is playing, so a sheet can close itself.
    let chosen: () -> Void
    let unfollow: () -> Void

    private var colour: ShowColour { model.library.colours[subscription.url] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Heading(subscription.title)
                    .padding(.bottom, 14)
                if let problem = subscription.problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.bold())
                        .padding(.bottom, 16)
                }
                if subscription.episodes.isEmpty {
                    if subscription.isRefreshing {
                        ProgressView("Getting episodes").frame(maxWidth: .infinity)
                    } else {
                        Button("Try again") { Task { await subscription.refresh() } }
                            .font(.headline)
                            .frame(minHeight: 44)
                    }
                }
                ForEach(subscription.episodes) { episode in
                    HStack(spacing: 0) {
                        Button {
                            model.choose(episode)
                            chosen()
                        } label: { row(episode) }
                        if episode.id != model.player.episode?.id { queueButton(episode) }
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
                    .contextMenu {
                        if episode.id != model.player.episode?.id {
                            Button("Play next", systemImage: "text.line.first.and.arrowtriangle.forward") { model.queue.playNext(episode) }
                        }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .showColours(colour)
        .refreshable { await subscription.refresh() }
        .task { await model.library.open(subscription) }
        .onChange(of: subscription.title) { model.library.save() }
        .toolbar {
            Menu("Show options", systemImage: "ellipsis") {
                Button("Unfollow", systemImage: "minus.circle", role: .destructive, action: unfollow)
            }
        }
    }

    private func row(_ episode: Episode) -> some View {
        let isCurrent = episode.id == model.player.episode?.id
        return HStack(spacing: 14) {
            // The feed reader has already fallen back to the show's cover for episodes without their own.
            Avatar(url: episode.artwork, title: episode.title, store: model.library.artwork)
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title)
                    .font(.title3.weight(isCurrent ? .black : .semibold))
                    .tightLines()
                    .multilineTextAlignment(.leading)
                Text([episode.published?.formatted(date: .abbreviated, time: .omitted), model.place(in: episode)].compactMap(\.self).joined(separator: " · "))
                    .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func queueButton(_ episode: Episode) -> some View {
        let isQueued = model.queue.contains(episode)
        return Button { isQueued ? model.queue.remove(episode) : model.queue.add(episode) } label: {
            Image(systemName: isQueued ? "checkmark.circle.fill" : "plus.circle")
                .font(.title2.weight(.semibold))
                .frame(width: 48, height: 48, alignment: .trailing)
                .contentShape(.rect)
        }
        .accessibilityLabel(isQueued ? "Remove \(episode.title) from the queue" : "Add \(episode.title) to the queue")
    }
}
