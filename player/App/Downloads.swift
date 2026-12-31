import CryptoKit
import Foundation
import Observation
import UniformTypeIdentifiers

/// Episodes kept on the phone. iOS does the downloading, so it carries on while the app is closed.
@MainActor @Observable
final class Downloads: NSObject {
    enum State: Equatable {
        /// Not started yet, which for automatic downloads often means there's no Wi-Fi.
        case waiting
        case downloading(Double)
        case done
        case failed(String)
    }

    enum Problem: LocalizedError, Equatable {
        case refused(Int), notMedia

        var errorDescription: String? {
            switch self {
            case .refused(404), .refused(410): "The file isn't there any more."
            case .refused(let status): "The show's server refused it (error \(status))."
            case .notMedia: "A web page arrived instead of the episode."
            }
        }
    }

    struct Record: Codable, Equatable, Sendable {
        var episode: Episode
        /// Asked for by the listener, so it can use mobile data and only goes once it's been played.
        var byHand: Bool
        /// The name of the file, once it has arrived.
        var file: String?
        var bytes = 0
        /// Played to the end since it was downloaded.
        var isFinished = false
    }

    /// The most episodes one show downloads ahead by itself, because a queue can hold its whole back catalogue.
    nonisolated static let ahead = 10
    nonisolated static let background = "app.arss.player.downloads"

    private(set) var records: [String: Record] {
        didSet { if records != oldValue { defaults.set(try? JSONEncoder().encode(records), forKey: "downloads") } }
    }
    /// The shows whose queued episodes download by themselves.
    private var feeds: Set<URL> {
        didSet { if feeds != oldValue { defaults.set(feeds.map(\.absoluteString).sorted(), forKey: "downloads.shows") } }
    }
    /// Removed by the listener, so they aren't fetched again while they stay queued.
    @ObservationIgnored private var declined: Set<String> {
        didSet { if declined != oldValue { defaults.set(declined.sorted(), forKey: "downloads.declined") } }
    }
    private var progress: [String: Double] = [:]
    private var failures: [String: String] = [:]

    /// Called when something changes that affects which episodes should be downloaded.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let source: (Episode) -> URL
    @ObservationIgnored private var session: URLSession!
    @ObservationIgnored private var tasks: [String: URLSessionDownloadTask] = [:]
    /// False until iOS has said which downloads were already running.
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var hasDeliveredEvents = false
    @ObservationIgnored private var waitingForEvents: CheckedContinuation<Void, Never>?

    init(
        defaults: UserDefaults,
        folder: URL = .applicationSupportDirectory.appending(path: "Downloads"),
        configuration: URLSessionConfiguration = .background(withIdentifier: Downloads.background),
        source: @escaping (Episode) -> URL = Downloads.secure
    ) {
        self.defaults = defaults
        self.folder = folder
        self.source = source
        records = defaults.data(forKey: "downloads").flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
        feeds = Set((defaults.stringArray(forKey: "downloads.shows") ?? []).compactMap(URL.init))
        declined = Set(defaults.stringArray(forKey: "downloads.declined") ?? [])
        super.init()
        configuration.httpMaximumConnectionsPerHost = 3
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        Task {
            for case let task as URLSessionDownloadTask in await session.allTasks {
                if let id = task.taskDescription, let record = records[id], record.file == nil { tasks[id] = task } else { task.cancel() }
            }
            isReady = true
            startPending()
        }
    }

    /// iOS refuses plain http for downloads, and nearly every host answers on https.
    nonisolated static func secure(_ episode: Episode) -> URL {
        episode.url.scheme?.lowercased() == "http" ? Library.address(episode.url.absoluteString) ?? episode.url : episode.url
    }

    // MARK: Looking

    func state(of episode: Episode) -> State? {
        guard let record = records[episode.id] else { return nil }
        if record.file != nil { return .done }
        if let failure = failures[episode.id] { return .failed(failure) }
        return progress[episode.id].map { .downloading($0) } ?? .waiting
    }

    /// The downloaded copy of an episode, if there is one.
    func file(for episode: Episode) -> URL? {
        guard let name = records[episode.id]?.file else { return nil }
        let file = folder.appending(path: name)
        return FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) ? file : nil
    }

    func stored(from feed: URL) -> [Record] { records.values.filter { $0.episode.show.feed == feed && $0.file != nil } }

    func isAutomatic(_ feed: URL) -> Bool { feeds.contains(feed) }

    func setAutomatic(_ feed: URL, _ on: Bool) {
        if on {
            feeds.insert(feed)
            // A fresh start, in case some were removed before.
            declined = declined.filter { !$0.hasPrefix("\(feed.absoluteString) ") }
        } else {
            feeds.remove(feed)
        }
        onChange?()
    }

    // MARK: By hand

    /// Downloads an episode now, on any connection.
    func add(_ episode: Episode) {
        if let record = records[episode.id], record.file != nil || record.byHand && failures[episode.id] == nil { return }
        cancel(episode.id)
        declined.remove(episode.id)
        records[episode.id] = Record(episode: episode, byHand: true)
        startPending()
    }

    /// Deletes a download, or stops one that's on its way.
    func remove(_ episode: Episode) {
        delete(episode.id)
        declined.insert(episode.id)
    }

    // MARK: Keeping up

    /// Starts what's newly queued from shows that download by themselves, and clears away what's no longer needed.
    func update(queue: [Episode], current: Episode?, progress: (Episode) -> Player.Progress) {
        let queued = Set(queue.map(\.id))
        declined.formIntersection(queued)
        for (id, record) in records where id != current?.id && !queued.contains(id) {
            let place = progress(record.episode)
            var isStarted = false
            if case .started = place { isStarted = true }
            // One left part-way is kept to come back to.
            if record.isFinished ? place == .played : !record.byHand && !isStarted { delete(id) }
        }
        var wanted: Set<String> = []
        for feed in feeds {
            for episode in queue.filter({ $0.show.feed == feed }).prefix(Self.ahead) where !declined.contains(episode.id) {
                wanted.insert(episode.id)
                if records[episode.id] == nil { records[episode.id] = Record(episode: episode, byHand: false) }
            }
        }
        // Such as when a show's downloads are switched off with some still on their way.
        for (id, record) in records where !record.byHand && record.file == nil && !wanted.contains(id) { delete(id) }
        startPending()
    }

    func finished(_ episode: Episode) { records[episode.id]?.isFinished = true }

    /// Lets automatic downloads that failed have another go.
    func retry() {
        failures = [:]
        startPending()
    }

    /// Clears a show's downloads when it's unfollowed, except any still queued or playing.
    func forget(_ feed: URL, keeping: [Episode]) {
        feeds.remove(feed)
        let keep = Set(keeping.map(\.id))
        for (id, record) in records where record.episode.show.feed == feed && !keep.contains(id) { delete(id) }
    }

    // MARK: Downloading

    private func startPending() {
        guard isReady else { return }
        for (id, record) in records where record.file == nil && tasks[id] == nil && failures[id] == nil {
            var request = URLRequest(url: source(record.episode))
            // Automatic ones wait for Wi-Fi, which leaves out phone hotspots and Low Data Mode too.
            request.allowsCellularAccess = record.byHand
            request.allowsExpensiveNetworkAccess = record.byHand
            request.allowsConstrainedNetworkAccess = record.byHand
            let task = session.downloadTask(with: request)
            task.taskDescription = id
            tasks[id] = task
            task.resume()
        }
    }

    private func cancel(_ id: String) {
        // Forgotten first, so its cancellation isn't taken for a failure.
        tasks.removeValue(forKey: id)?.cancel()
        progress[id] = nil
        failures[id] = nil
    }

    private func delete(_ id: String) {
        cancel(id)
        if let file = records[id]?.file { try? FileManager.default.removeItem(at: folder.appending(path: file)) }
        records[id] = nil
    }

    private func received(_ id: String, _ arrived: URL, _ response: URLResponse?) {
        tasks[id] = nil
        progress[id] = nil
        guard var record = records[id] else { return }
        do {
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { throw Problem.refused(status) }
            // Wi-Fi login pages and missing files often arrive as a web page.
            if response?.mimeType == "text/html" { throw Problem.notMedia }
            var folder = folder
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // They can be fetched again, so they don't belong in the phone's backup.
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            let hash = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
            let name = "\(hash).\(Self.fileExtension(source(record.episode), response?.mimeType))"
            let file = folder.appending(path: name)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: arrived, to: file)
            record.bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            record.file = name
            records[id] = record
        } catch {
            failures[id] = error.localizedDescription
        }
    }

    /// The player goes by a file's extension, so it has to be right.
    nonisolated static func fileExtension(_ url: URL, _ mimeType: String?) -> String {
        let known = url.pathExtension.lowercased()
        if UTType(filenameExtension: known)?.conforms(to: .audiovisualContent) == true { return known }
        let type = mimeType.flatMap { UTType(mimeType: $0) }
        return type?.conforms(to: .audiovisualContent) == true ? type?.preferredFilenameExtension ?? "mp3" : "mp3"
    }

    /// Waits until iOS has passed on everything that happened while the app was closed.
    func eventsDelivered() async {
        if !hasDeliveredEvents { await withCheckedContinuation { waitingForEvents = $0 } }
        hasDeliveredEvents = false
    }
}

/// These all arrive on the main queue, which the session was given.
extension Downloads: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        // The file is gone as soon as this returns, so it can't wait for another task.
        MainActor.assumeIsolated {
            guard let id = task.taskDescription, isCurrent(task, id) else { return }
            received(id, file, task.response)
        }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask task: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        MainActor.assumeIsolated {
            guard let id = task.taskDescription, isCurrent(task, id) else { return }
            let new = total > 0 ? Double(written) / Double(total) : 0
            // Only whole steps, so the screen isn't redrawn for every packet.
            if progress[id] == nil || new - progress[id]! >= 0.02 { progress[id] = new }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let message = error?.localizedDescription else { return }
        MainActor.assumeIsolated {
            guard let id = task.taskDescription, isCurrent(task, id) else { return }
            tasks[id] = nil
            progress[id] = nil
            failures[id] = message
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated {
            hasDeliveredEvents = true
            waitingForEvents?.resume()
            waitingForEvents = nil
        }
    }

    /// Ignores news of a download that has since been stopped or restarted. Until the running ones are known, all count.
    private func isCurrent(_ task: URLSessionTask, _ id: String) -> Bool {
        tasks[id].map { $0.taskIdentifier == task.taskIdentifier } ?? (!isReady && records[id] != nil)
    }
}
