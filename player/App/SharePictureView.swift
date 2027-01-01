import SwiftUI

/// Makes a picture of some listening on the phone, and shows it before it goes anywhere.
struct SharePictureView: View {
    enum Subject {
        case period(ListeningSummary)
        case episode(ListeningSummary.EpisodeTotal, EpisodeHistory)
    }

    let model: AppModel
    let subject: Subject
    @State private var picture: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16)).padding(28)
                        .accessibilityLabel("The picture that will be shared")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                if let picture {
                    let image = Image(uiImage: picture)
                    ShareLink(item: image, preview: SharePreview("Listening", image: image)) {
                        Label("Share", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(28)
                }
            }
            .navigationTitle("Share a picture")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        // Tinted as buttons were before the screen it opened from.
        .tint(.accentColor)
        .presentationBackground(Color(.systemGroupedBackground))
        .task { picture = await draw() }
    }

    private func draw() async -> UIImage? {
        let feeds = switch subject {
        case .period(let summary): summary.shows.prefix(ListeningCard.most).map(\.id)
        case .episode(let episode, _): [episode.feed]
        }
        // The picture is drawn in one go, so its covers have to be ready first.
        var covers: [URL: UIImage] = [:]
        for feed in feeds {
            guard let url = model.library.show(feed)?.artwork ?? model.library.colours.artwork(feed) else { continue }
            covers[feed] = await model.library.artwork.image(url, .full)
        }
        let renderer = ImageRenderer(content: ListeningCard(subject: subject, covers: covers, colour: model.library.colours[feeds[0]]))
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The picture itself, 1080 by 1350 pixels, which suits most places it might be posted.
private struct ListeningCard: View {
    static let most = 3

    let subject: SharePictureView.Subject
    let covers: [URL: UIImage]
    let colour: ShowColour

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch subject {
            case .period(let summary): period(summary)
            case .episode(let episode, let history): self.episode(episode, history)
            }
            Spacer(minLength: 0)
            Text("aRSS player").font(.system(size: 13, weight: .bold)).opacity(0.8)
        }
        .padding(28)
        .frame(width: 360, height: 450, alignment: .leading)
        .foregroundStyle(Color(colour.ink))
        .background(Color(colour))
        // The picture shouldn't depend on the phone's text size.
        .dynamicTypeSize(.large)
    }

    @ViewBuilder private func period(_ summary: ListeningSummary) -> some View {
        Text(summary.period.title).font(.system(size: 17, weight: .bold))
        big(listened(summary.total))
        Text("of podcasts").font(.system(size: 22, weight: .black))
        Spacer(minLength: 16)
        VStack(alignment: .leading, spacing: 12) {
            ForEach(summary.shows.prefix(Self.most)) { show in
                HStack(spacing: 12) {
                    cover(show.id, title: show.show.title, size: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(show.show.title).font(.system(size: 17, weight: .black)).lineLimit(1)
                        Text(listened(show.seconds)).font(.system(size: 14, weight: .bold))
                    }
                }
            }
        }
        .padding(.bottom, 20)
    }

    @ViewBuilder private func episode(_ episode: ListeningSummary.EpisodeTotal, _ history: EpisodeHistory) -> some View {
        cover(episode.feed, title: episode.show, size: 120)
        Text(episode.show).font(.system(size: 15, weight: .bold)).lineLimit(1).padding(.top, 16)
        Text(episode.title).font(.system(size: 30, weight: .black)).tracking(-0.5).tightLines(0.9).lineLimit(3).minimumScaleFactor(0.6)
        Spacer(minLength: 12)
        Text(history.heardText).font(.system(size: 17, weight: .black))
        PartsStrip(parts: history.parts, duration: history.duration).frame(height: 44).padding(.top, 8).padding(.bottom, 20)
    }

    private func big(_ text: String) -> some View {
        Text(text).font(.system(size: 72, weight: .black)).tracking(-3).tightLines(0.85).lineLimit(2).minimumScaleFactor(0.5)
            // Tight lines leave the last one hanging below the text's own box.
            .padding(.top, 6).padding(.bottom, 16)
    }

    @ViewBuilder private func cover(_ feed: URL, title: String, size: Double) -> some View {
        Group {
            if let cover = covers[feed] {
                Image(uiImage: cover).resizable().scaledToFill()
            } else {
                Text(title.prefix(1)).font(.system(size: size / 2, weight: .black)).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(colour.ink).opacity(0.15))
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
    }
}
