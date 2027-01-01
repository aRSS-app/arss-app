import Foundation

/// A folder for one test, deleted with whatever is in it when the test ends.
final class TemporaryFolder: Sendable {
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}
