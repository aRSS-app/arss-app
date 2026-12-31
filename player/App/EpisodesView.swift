import SwiftUI

/// A show's episodes, newest first. Tapping one plays it.
struct EpisodesView: View {
    let model: AppModel
    let subscription: Subscription
    /// Called once an episode is playing, so a sheet can close itself.
    let chosen: () -> Void
    let unfollow: () -> Void
    @State private var showingSettings = false
    @State private var reading: Episode?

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
                        if episode.id != model.player.episode?.id { status(episode) }
                    }
                    .buttonStyle(.plain)
                    .opacity(isDone(episode) ? 0.5 : 1)
                    .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
                    .contextMenu {
                        Button("Show notes", systemImage: "text.alignleft") { reading = episode }
                        if episode.id != model.player.episode?.id {
                            Button("Play next", systemImage: "text.insert") { model.queue.playNext(episode) }
                            if model.queue.contains(episode) {
                                Button("Remove from queue", systemImage: "minus.circle") { model.queue.remove(episode) }
                            } else {
                                Button("Add to queue", systemImage: "plus.circle") { model.queue.add(episode) }
                            }
                        }
                        DownloadButtons(downloads: model.downloads, episode: episode, isCurrent: episode.id == model.player.episode?.id)
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 28)
        }
        .showColours(colour)
        .refreshable { await subscription.refresh() }
        .task { await model.library.open(subscription) }
        .sheet(isPresented: $showingSettings) { ShowSettingsView(model: model, show: subscription) }
        .sheet(item: $reading) { episode in
            NotesView(model: model, episode: episode, colour: colour, isPage: true) { time in
                reading = nil
                model.choose(episode)
                model.player.seek(to: time)
                chosen()
            }
            .background(Color(colour).ignoresSafeArea())
            .presentationDragIndicator(.visible)
        }
        .onChange(of: subscription.title) { model.library.save() }
        .toolbar {
            Menu("Show options", systemImage: "ellipsis") {
                Button("Settings", systemImage: "slider.horizontal.3") { showingSettings = true }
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
                HStack(spacing: 5) {
                    DownloadMark(state: model.downloads.state(of: episode))
                    Text([
                        episode.published?.formatted(date: .abbreviated, time: .omitted),
                        model.isExpired(episode, in: subscription) ? "Expired" : model.place(in: episode),
                    ].compactMap(\.self).joined(separator: " · "))
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    /// Played, and not lined up to be played again.
    private func isDone(_ episode: Episode) -> Bool {
        episode.id != model.player.episode?.id && model.player.progress(of: episode) == .played && !model.queue.contains(episode)
    }

    /// A tick once played, otherwise a button to queue it. Played episodes can still be queued by holding the row.
    @ViewBuilder private func status(_ episode: Episode) -> some View {
        if isDone(episode) {
            // The row already says "Played".
            icon("checkmark").accessibilityHidden(true)
        } else {
            let isQueued = model.queue.contains(episode)
            Button { isQueued ? model.queue.remove(episode) : model.queue.add(episode) } label: {
                if isQueued {
                    Image(systemName: Queue.icon)
                        .font(.footnote.weight(.black))
                        .foregroundStyle(Color(colour))
                        .frame(width: 32, height: 32)
                        .background(Color(colour.ink), in: .circle)
                        .frame(width: 48, height: 48, alignment: .trailing)
                        .contentShape(.rect)
                } else {
                    icon("plus.circle")
                }
            }
            .accessibilityLabel(isQueued ? "Remove \(episode.title) from the queue" : "Add \(episode.title) to the queue")
        }
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.title2.weight(.semibold))
            .frame(width: 32)
            .frame(width: 48, height: 48, alignment: .trailing)
            .contentShape(.rect)
    }
}
