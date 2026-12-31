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
                    .padding(.bottom, 28)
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
                    Button {
                        model.choose(episode)
                        chosen()
                    } label: { row(episode) }
                    .buttonStyle(.plain)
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
                Text(details(episode, isCurrent: isCurrent)).font(.subheadline)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .contentShape(.rect)
        .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
        .accessibilityElement(children: .combine)
    }

    private func details(_ episode: Episode, isCurrent: Bool) -> String {
        let place: String? = if isCurrent {
            model.player.isPlaying ? "Playing now" : "Paused"
        } else {
            switch model.player.progress(of: episode) {
            case .unplayed: episode.duration > 0 ? length(episode.duration) : nil
            case .started(let position): episode.duration > position ? "\(length(episode.duration - position)) left" : "Started"
            case .played: "Played"
            }
        }
        return [episode.published?.formatted(date: .abbreviated, time: .omitted), place].compactMap(\.self).joined(separator: " · ")
    }

    private func length(_ seconds: Double) -> String {
        // Anything under a minute still reads as 1 min.
        Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
