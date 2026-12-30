import Foundation

/// The newest messages as last seen, so the app opens with something to read when Gotify is out of reach.
/// Kept as Gotify sent them and locked away whenever the phone is. Cold storage for yesterday's hot news.
struct Snapshot: Codable {
    let server: URL
    let messages: Data
    let apps: Data

    private static let file = URL.cachesDirectory.appending(path: "newest.json")

    func save(to file: URL = Self.file) {
        try? JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtection])
    }

    /// Another server's messages are no use to anyone, so they don't count.
    static func load(server: URL, from file: URL = Self.file) -> Snapshot? {
        guard let data = try? Data(contentsOf: file),
              let saved = try? JSONDecoder().decode(Snapshot.self, from: data), saved.server == server
        else { return nil }
        return saved
    }

    static func clear(_ file: URL = Self.file) {
        try? FileManager.default.removeItem(at: file)
    }
}
