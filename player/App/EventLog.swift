import Foundation

/// Appends events to a JSON Lines file, one per day. Nothing already written is ever changed.
actor EventLog {
    let folder: URL
    private let calendar: Calendar
    private let encoder: JSONEncoder

    init(folder: URL = .documentsDirectory.appending(path: "Listening log"), calendar: Calendar = .current) {
        self.folder = folder
        self.calendar = calendar
        encoder = Self.encoder()
    }

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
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

    /// What was saved in some days, or ever. Reads a day more on each side, because listening can run over
    /// midnight and the phone may have changed time zone. A line that can't be read is left out.
    func events(in interval: DateInterval? = nil) -> [ListeningEvent] {
        let names = interval.map { interval in
            let days = [calendar.date(byAdding: .day, value: -1, to: interval.start)!, calendar.date(byAdding: .day, value: 1, to: interval.end)!]
            return days.map { file(for: $0).lastPathComponent }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files().filter { name in names.map { name >= $0[0] && name <= $0[1] } ?? true }.flatMap { name in
            let data = (try? Data(contentsOf: folder.appending(path: name))) ?? Data()
            return data.split(separator: UInt8(ascii: "\n")).compactMap { try? decoder.decode(ListeningEvent.self, from: Data($0)) }
        }
    }

    /// The first day with anything in it.
    func firstDay() -> Date? {
        guard let parts = files().first?.dropLast(6).split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Named by date, so their names are in order too.
    private func files() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
    }
}
