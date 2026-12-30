import Foundation

struct Message: Decodable, Identifiable, Hashable {
    let id: Int
    let appid: Int
    let title: String
    let message: String
    let priority: Int
    let date: Date?
    let isMarkdown: Bool
    let clickURL: URL?

    enum Level { case quiet, normal, urgent }

    /// The same bands iPush uses to decide how loud an alert is.
    var level: Level { priority < 4 ? .quiet : priority < 8 ? .normal : .urgent }

    private enum Keys: String, CodingKey { case id, appid, title, message, priority, date, extras }

    private struct Extras: Decodable {
        struct Display: Decodable { let contentType: String? }
        struct Notification: Decodable {
            struct Click: Decodable { let url: String? }
            let click: Click?
        }
        let display: Display?
        let notification: Notification?

        enum CodingKeys: String, CodingKey {
            case display = "client::display", notification = "client::notification"
        }

        init(from decoder: Decoder) throws {
            // Senders can put anything in extras. A mess in there shouldn't cost us the message.
            let box = try decoder.container(keyedBy: CodingKeys.self)
            display = try? box.decode(Display.self, forKey: .display)
            notification = try? box.decode(Notification.self, forKey: .notification)
        }
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        id = try box.decode(Int.self, forKey: .id)
        appid = try box.decode(Int.self, forKey: .appid)
        title = try box.decodeIfPresent(String.self, forKey: .title) ?? ""
        message = try box.decode(String.self, forKey: .message)
        priority = try box.decodeIfPresent(Int.self, forKey: .priority) ?? 0
        date = Self.date(from: try box.decodeIfPresent(String.self, forKey: .date) ?? "")
        let extras = try? box.decode(Extras.self, forKey: .extras)
        isMarkdown = extras?.display?.contentType == "text/markdown"
        clickURL = extras?.notification?.click?.url.flatMap { URL(string: $0) }
    }

    /// A message rebuilt from an alert, for when it's tapped and Gotify is out of reach.
    init(id: Int, appid: Int, title: String, message: String) {
        self.id = id
        self.appid = appid
        self.title = title
        self.message = message
        priority = 0
        date = nil
        isMarkdown = false
        clickURL = nil
    }

    /// Go sends up to nine decimal places of a second, more than Foundation will swallow. Nobody will miss them.
    static func date(from text: String) -> Date? {
        let trimmed = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return try? Date(trimmed, strategy: .iso8601)
    }
}

struct GotifyApp: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let image: String?
}

struct MessagePage: Decodable {
    struct Paging: Decodable { let next: String? }
    let messages: [Message]
    let paging: Paging

    var hasMore: Bool { !(paging.next ?? "").isEmpty }
}
