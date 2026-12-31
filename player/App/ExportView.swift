import SwiftUI

/// Makes a file of the log to take elsewhere, showing exactly what's in it first.
struct ExportView: View {
    let log: EventLog
    let period: Period
    @State private var format = ListeningExport.Format.jsonLines
    @State private var isEverything = false
    @State private var events: [ListeningEvent] = []
    @State private var leftOut: Set<URL> = []
    @State private var export: ListeningExport?
    @State private var file: URL?
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    private struct Choices: Equatable {
        var format: ListeningExport.Format
        var leftOut: Set<URL>
        var events: Int
        var isEverything: Bool
    }

    private var shows: [Episode.Show] {
        Dictionary(events.map { ($0.show.feed, $0.show) }) { $1 }.values.sorted { $0.title < $1.title }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Days", selection: $isEverything) {
                        Text(period.title).tag(false)
                        Text("Everything").tag(true)
                    }
                    Picker("Format", selection: $format) {
                        ForEach(ListeningExport.Format.allCases, id: \.self) { Text($0.name) }
                    }
                } footer: {
                    Text(format == .jsonLines
                        ? "Every play, pause, jump and change, one per line."
                        : "Only what was played and when, for apps and servers that work with gPodder. Speeds, pauses and outputs are left out.")
                }
                Section {
                    ForEach(shows, id: \.feed) { show in
                        Toggle(isOn: Binding(get: { !leftOut.contains(show.feed) }, set: { isOn in
                            if isOn { leftOut.remove(show.feed) } else { leftOut.insert(show.feed) }
                        })) {
                            Text(show.title)
                            if ListeningExport.looksPrivate(show.feed) { Text("Its address may be private to you") }
                        }
                        .tint(.green)
                    }
                } header: { Text("Shows") } footer: {
                    Text("Paid shows often give you an address of your own, and anyone who has it can listen as you. Shows that look like that start switched off. Names of headphones and cars are never included, only their type.")
                }
                Section {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else if let export, export.count > 0, let file {
                        NavigationLink("See what will be shared") { ExportText(text: export.text) }
                        ShareLink(item: file) { Label("Share \(count(export))", systemImage: "square.and.arrow.up") }
                    } else {
                        Text("Nothing to share").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Export the log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(.accentColor)
        // Solid, because a bold colour behind makes small print hard to read.
        .presentationBackground(Color(.systemGroupedBackground))
        .task(id: isEverything) {
            let found = await log.events(in: isEverything ? nil : period.interval).filter { isEverything || period.contains($0.ts) }
            let known = Set(events.map(\.show.feed))
            // Only for shows not seen yet, to keep what's been chosen.
            leftOut.formUnion(Set(found.map(\.show.feed)).subtracting(known).filter(ListeningExport.looksPrivate))
            events = found
        }
        .task(id: Choices(format: format, leftOut: leftOut, events: events.count, isEverything: isEverything)) { await make() }
        .onDisappear { try? FileManager.default.removeItem(at: folder) }
    }

    private let folder = URL.temporaryDirectory.appending(path: "Listening export")

    private func make() async {
        let (events, leftOut, format, folder) = (events, leftOut, format, folder)
        // Named by its days, as in "Listening 2026-12-28 to 2027-01-03".
        let days = [events.first, events.last].compactMap { $0?.ts.formatted(.iso8601.year().month().day()) }
        let name = "Listening \(days.first == days.last ? days.first ?? "" : days.joined(separator: " to ")).\(format.fileExtension)"
        do {
            let (made, saved) = try await Task.detached {
                let export = try ListeningExport(events, leavingOut: leftOut, as: format)
                // A folder each, as an earlier file may still be on its way somewhere.
                let own = folder.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
                let file = own.appending(path: name)
                try Data(export.text.utf8).write(to: file)
                return (export, file)
            }.value
            guard !Task.isCancelled else { return }
            (export, file, problem) = (made, saved, nil)
        } catch {
            problem = "Couldn't make the file: \(error.localizedDescription)"
        }
    }

    private func count(_ export: ListeningExport) -> String {
        let noun = format == .jsonLines ? "event" : "play"
        return "\(export.count.formatted()) \(noun)\(export.count == 1 ? "" : "s")"
    }
}

private struct ExportText: View {
    let text: String

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                // A line at a time, because a year is far too long for one piece of text.
                ForEach(Array(text.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption.monospaced()).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding()
        }
        .navigationTitle("What will be shared")
        .navigationBarTitleDisplayMode(.inline)
    }
}
