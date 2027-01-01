import SwiftUI

/// A small sign of how an episode's download is going. Nothing if it isn't being kept.
struct DownloadMark: View {
    let state: Downloads.State?

    var body: some View {
        switch state {
        case nil: EmptyView()
        case .waiting: Image(systemName: "arrow.down.circle.dotted").accessibilityLabel("Waiting to download")
        case .done: Image(systemName: "arrow.down.circle.fill").accessibilityLabel("Downloaded")
        case .failed: Image(systemName: "exclamationmark.circle").accessibilityLabel("Download failed")
        case .downloading(let progress):
            Circle()
                .trim(from: 0, to: max(0.05, progress))
                .rotation(.degrees(-90))
                .stroke(style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .background(Circle().stroke(lineWidth: 2.5).opacity(0.3))
                .frame(width: 12, height: 12)
                .accessibilityLabel("Downloading, \(progress.formatted(.percent.precision(.fractionLength(0))))")
        }
    }
}

/// What can be done about an episode's download, for the menu when it's held.
struct DownloadButtons: View {
    let downloads: Downloads
    let episode: Episode
    let isCurrent: Bool

    var body: some View {
        let state = downloads.state(of: episode)
        let byHand = downloads.records[episode.id]?.byHand == true
        Section {
            switch state {
            case nil:
                Button("Download", systemImage: "arrow.down.circle") { downloads.add(episode) }
            case .failed:
                Button("Try download again", systemImage: "arrow.clockwise") { downloads.add(episode) }
            case .waiting where !byHand:
                Button("Download without Wi-Fi", systemImage: "arrow.down.circle") { downloads.add(episode) }
            default: EmptyView()
            }
            if state == .done {
                // The player is using the file.
                if !isCurrent { Button("Remove download", systemImage: "trash") { downloads.remove(episode) } }
            } else if state != nil {
                Button("Cancel download", systemImage: "xmark.circle") { downloads.remove(episode) }
            }
        } header: {
            if case .failed(let problem) = state { Text("Couldn't download: \(problem)") }
        }
    }
}
