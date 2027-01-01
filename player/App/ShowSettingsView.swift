import SwiftUI

/// One show's own settings: whether its new episodes queue themselves and how, and whether they're downloaded.
struct ShowSettingsView: View {
    let model: AppModel
    let show: Subscription
    @Environment(\.dismiss) private var dismiss

    private var rules: QueueRules { model.library.rules }
    private var downloads: Downloads { model.downloads }
    /// All but the one that's playing, which is using its file.
    private var removable: [Downloads.Record] {
        downloads.stored(from: show.url).filter { $0.episode.id != model.player.episode?.id }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Queue episodes automatically", isOn: Binding(
                        get: { rules[show.url] != nil },
                        set: { rules[show.url] = $0 ? QueueRule(feed: show.url) : nil }
                    ))
                    // The app's own tint is white in dark mode, which hides the switch's knob.
                    .tint(.green)
                    if let rule = rules[show.url], let position = rules.position(of: show.url) {
                        Picker("Priority", selection: Binding(get: { position }, set: { rules.move(show.url, to: $0) })) {
                            ForEach(1...rules.all.count, id: \.self) { Text($0, format: .number) }
                        }
                        Picker("Play order", selection: Binding(get: { rule.order }, set: { rules[show.url]?.order = $0 })) {
                            ForEach(QueueRule.Order.allCases, id: \.self) { Text($0.name) }
                        }
                        Picker("Episodes to keep", selection: Binding(get: { rule.limit }, set: { rules[show.url]?.limit = $0 })) {
                            ForEach(QueueRule.limits, id: \.self) { Text(QueueRule.name(of: $0)) }
                        }
                    }
                } footer: {
                    if rules[show.url] == nil {
                        Text("Only episodes you add yourself will be queued.")
                    } else {
                        Text("Priority 1 plays first, after anything you queue yourself. Episodes older than the ones you keep are marked Expired, but you can still play them.")
                    }
                }
                Section {
                    Toggle("Download queued episodes", isOn: Binding(
                        get: { downloads.isAutomatic(show.url) },
                        set: { downloads.setAutomatic(show.url, $0) }
                    ))
                    .tint(.green)
                    if !removable.isEmpty {
                        let size = Int64(removable.reduce(0) { $0 + $1.bytes }).formatted(.byteCount(style: .file))
                        Button("Remove \(removable.count) \(removable.count == 1 ? "download" : "downloads") (\(size))", role: .destructive) {
                            for record in removable { downloads.remove(record.episode) }
                        }
                    }
                } footer: {
                    Text("Downloads this show's next \(Downloads.ahead) queued episodes on Wi-Fi, and deletes each one once it's played or leaves the queue. To keep any other episode, hold it and choose Download.")
                }
            }
            .navigationTitle(show.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        // Solid, because a bold colour behind makes small print hard to read.
        .presentationBackground(Color(.systemGroupedBackground))
    }
}
