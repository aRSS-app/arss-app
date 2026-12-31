import SwiftUI

/// One show's own settings: whether its new episodes queue themselves, and how.
struct ShowSettingsView: View {
    let rules: QueueRules
    let show: Subscription
    @Environment(\.dismiss) private var dismiss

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
