import SwiftUI
import UniformTypeIdentifiers

/// The shows, with each one's episodes a tap away. Opens on the show that's playing.
struct ShowsView: View {
    enum Page: Hashable {
        case show(URL), queue
    }

    let model: AppModel
    /// Called once an episode is playing, so a sheet can close itself.
    let chosen: () -> Void
    @State private var path: [Page]
    @State private var adding = false
    @State private var importing = false
    @State private var imported: String?

    private var library: Library { model.library }

    init(model: AppModel, opening page: Page? = nil, chosen: @escaping () -> Void = {}) {
        self.model = model
        self.chosen = chosen
        let playing = model.player.episode.flatMap { model.library.show($0.show.feed) }
        _path = State(initialValue: (page ?? playing.map { .show($0.url) }).map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
            list
                .navigationDestination(for: Page.self) { page in
                    switch page {
                    case .queue: QueueView(model: model, chosen: chosen)
                    case .show(let url):
                        if let show = library.show(url) {
                            EpisodesView(model: model, subscription: show, chosen: chosen) {
                                path = []
                                library.unfollow(show)
                            }
                        }
                    }
                }
        }
        .tint(.primary)
        .sheet(isPresented: $adding) {
            AddShowView(library: library) { path = [.show($0.url)] }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "opml"), .xml].compactMap(\.self)) { result in
            do {
                let file = try result.get()
                let opened = file.startAccessingSecurityScopedResource()
                defer { if opened { file.stopAccessingSecurityScopedResource() } }
                let count = try library.importOPML(Data(contentsOf: file))
                imported = count == 0 ? "You already follow every show in that file." : "Added \(count) \(count == 1 ? "show" : "shows")."
            } catch {
                imported = error.localizedDescription
            }
        }
        .alert("Import from OPML", isPresented: Binding(get: { imported != nil }, set: { if !$0 { imported = nil } })) {
            Button("OK") {}
        } message: { Text(imported ?? "") }
    }

    private var list: some View {
        List {
            Heading("Shows")
                .padding(.bottom, 20)
                .plainRow()
            Button { path = [.queue] } label: {
                HStack(spacing: 14) {
                    Image(systemName: Queue.icon).font(.title2.weight(.bold)).frame(width: 52, height: 52)
                    Text("Queue").font(.title2.weight(.black))
                    Spacer()
                    Text(model.queue.episodes.count, format: .number).font(.title3.weight(.bold)).monospacedDigit()
                    Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
                }
                .padding(.vertical, 6)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .plainRow()
            if library.shows.isEmpty {
                Text("You don't follow any shows yet. Tap + to add one.").font(.title3).plainRow()
            }
            ForEach(library.shows, id: \.url) { show in
                Button { path = [.show(show.url)] } label: {
                    HStack(spacing: 14) {
                        Avatar(url: show.artwork ?? library.colours.artwork(show.url), title: show.title, store: library.artwork)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(show.title).font(.title2.weight(.black)).tightLines().multilineTextAlignment(.leading)
                            if let rule = library.rules[show.url], let position = library.rules.position(of: show.url) {
                                Text("Priority \(position) · \(rule.order.name) · \(QueueRule.name(of: rule.limit))").font(.subheadline)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.headline).accessibilityHidden(true)
                    }
                    .padding(.vertical, 14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(library.colours[show.url].ink))
                .plainRow(Color(library.colours[show.url]))
                .swipeActions(allowsFullSwipe: false) {
                    Button("Unfollow", role: .destructive) { library.unfollow(show) }
                }
            }
        }
        .listStyle(.plain)
        // Runs again when shows are added, for their colours.
        .task(id: library.shows.map(\.url)) { await library.findColours() }
        .toolbar {
            Menu("Add shows", systemImage: "plus") {
                Button("Add by address", systemImage: "link") { adding = true }
                Button("Import OPML file", systemImage: "square.and.arrow.down") { importing = true }
            }
        }
    }
}

/// The big title at the top of a screen.
struct Heading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 64, weight: .black))
            .tracking(-2)
            .tightLines(0.8)
            .lineLimit(3)
            .minimumScaleFactor(0.5)
            // Tight lines leave the last one hanging below the text's own box.
            .padding(.bottom, 14)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// A list row that runs edge to edge in one colour.
    func plainRow(_ background: Color = .clear) -> some View {
        listRowInsets(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28))
            .listRowSeparator(.hidden)
            .listRowBackground(background)
    }
}

private struct AddShowView: View {
    let library: Library
    let added: (Subscription) -> Void
    @State private var address = ""
    @State private var problem: String?
    @State private var checking: Task<Void, Never>?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Feed or website address", text: $address)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($typing)
                        .onSubmit(add)
                } footer: {
                    if let problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    } else {
                        Text("Paste the show's RSS feed, or its website if that links to the feed.")
                    }
                }
            }
            .navigationTitle("Add a show")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if checking == nil {
                        Button("Add", action: add).disabled(address.isEmpty)
                    } else {
                        ProgressView()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        // Solid, because a bold colour behind makes small print hard to read.
        .presentationBackground(Color(.systemGroupedBackground))
        .onAppear { typing = true }
        .onDisappear { checking?.cancel() }
    }

    private func add() {
        guard checking == nil, !address.isEmpty else { return }
        problem = nil
        checking = Task {
            defer { checking = nil }
            do {
                let show = try await library.add(address)
                added(show)
                dismiss()
            } catch {
                problem = error.localizedDescription
                // Back to the address, ready to fix it.
                typing = true
            }
        }
    }
}
