import Foundation

/// Appends events to a JSON Lines file, one per day. Nothing already written is ever changed.
actor EventLog {
    let folder: URL
    private let calendar: Calendar
    private let encoder: JSONEncoder

    init(folder: URL = .documentsDirectory.appending(path: "Listening log"), calendar: Calendar = .current) {
        self.folder = folder
        self.calendar = calendar
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    }

    /// Files are split on the listener's own midnight, although timestamps inside are UTC.
    nonisolated func file(for date: Date) -> URL {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        return folder.appending(path: String(format: "%04d-%02d-%02d.jsonl", day.year!, day.month!, day.day!))
    }

    func append(_ event: ListeningEvent) throws {
        let line = try encoder.encode(event) + Data("\n".utf8)
        let file = file(for: event.ts)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: file.path) {
            try Data().write(to: file, options: .withoutOverwriting)
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: line)
    }
}
