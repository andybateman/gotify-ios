import Foundation

/// Gotify's app icons, saved where the notification extension can find them.
///
/// The extension can't fetch them itself: with Tailscale off, Gotify is out of reach, and alerts still arrive.
enum IconStore {
    private static let folder: URL? = {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AppGroup") as? String,
              let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        let folder = shared.appending(path: "icons")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Files are named `<app id>-<Gotify's own file name>`, which Gotify changes with every upload.
    static func saved() -> [URL] {
        guard let folder else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    static func icon(for app: Int) -> Data? {
        saved().first { $0.lastPathComponent.hasPrefix("\(app)-") }.flatMap { try? Data(contentsOf: $0) }
    }

    static func save(_ data: Data, as name: String) {
        guard let folder else { return }
        // Readable while the phone is locked, which is when it matters.
        try? data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
