import SwiftUI

/// The playing episode's chapters. Tap one to go there.
struct ChaptersView: View {
    let player: Player
    let colour: ShowColour
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let current = player.chapter(at: player.position)
        ScrollViewReader { list in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    Heading("Chapters").padding(.bottom, 14)
                    ForEach(Array(player.chapters.enumerated()), id: \.offset) { index, chapter in
                        row(chapter, isCurrent: index == current)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 40)
            }
            .onAppear { if let current { list.scrollTo(current, anchor: .center) } }
        }
        .showColours(colour)
        .presentationDragIndicator(.visible)
    }

    private func row(_ chapter: Chapter, isCurrent: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                player.seek(to: chapter.start)
                dismiss()
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(clock(chapter.start)).font(.subheadline.weight(.bold)).monospacedDigit()
                    Text(chapter.title).font(.title3.weight(.black)).tightLines().multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if isCurrent { Image(systemName: "speaker.wave.2.fill").font(.headline).accessibilityLabel("Current chapter") }
                }
                .padding(.vertical, 14)
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            if let link = chapter.link {
                Link(destination: link) { Image(systemName: "arrow.up.right").font(.headline.weight(.bold)).frame(width: 44, height: 44) }
                    .accessibilityLabel("Open the link for \(chapter.title)")
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) { Rectangle().frame(height: 2) }
    }
}

/// Small lines under the position slider where chapters start.
struct ChapterMarks: View {
    let chapters: [Chapter]
    let duration: Double

    var body: some View {
        GeometryReader { space in
            // The middle of the slider's knob stops short of both ends.
            let inset = 14.0
            ForEach(chapters.filter { $0.start > 0 }, id: \.start) { chapter in
                Capsule().frame(width: 3, height: 8)
                    .position(x: inset + (space.size.width - inset * 2) * chapter.start / max(duration, 1), y: space.size.height / 2)
            }
        }
        .frame(height: 8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
