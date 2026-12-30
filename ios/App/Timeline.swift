import Foundation

/// The list of messages, newest first, kept straight while pages, live messages and deletions all arrive at once.
struct Timeline {
    private(set) var messages: [Message] = []
    private(set) var hasMore = false
    private var deleted: Set<Int> = []

    var newestID: Int { messages.first?.id ?? 0 }

    /// Take the newest page from the server. `newestAtRequest` is `newestID` from when the page was asked for:
    /// anything above it came in live while we waited, so the page can't know about it.
    mutating func refresh(_ page: MessagePage, newestAtRequest: Int) {
        let top = page.messages.first?.id ?? 0
        let live = messages.filter { $0.id > max(top, newestAtRequest) }
        var older: [Message] = []
        var more = page.hasMore
        if page.hasMore, let bottom = page.messages.last?.id, messages.contains(where: { $0.id >= bottom && $0.id <= top }) {
            // The page meets what we already had, so keep the older ones that were scrolled to.
            older = messages.filter { $0.id < bottom }
            if !older.isEmpty { more = hasMore }
        }
        messages = (live + page.messages + older).filter { !deleted.contains($0.id) }
        hasMore = more
    }

    /// One app's share of what's already here, to show while the server is asked for the rest.
    func only(_ app: Int) -> Timeline {
        var part = self
        part.messages.removeAll { $0.appid != app }
        part.hasMore = hasMore && !part.messages.isEmpty
        return part
    }

    mutating func append(older page: MessagePage) {
        let bottom = messages.last?.id ?? .max
        messages += page.messages.filter { $0.id < bottom && !deleted.contains($0.id) }
        hasMore = page.hasMore
    }

    mutating func insert(_ message: Message) {
        guard !deleted.contains(message.id), !messages.contains(where: { $0.id == message.id }) else { return }
        messages.insert(message, at: messages.firstIndex { $0.id < message.id } ?? messages.endIndex)
    }

    mutating func delete(_ message: Message) {
        deleted.insert(message.id)
        messages.removeAll { $0.id == message.id }
    }

    mutating func undoDelete(_ message: Message) {
        deleted.remove(message.id)
        insert(message)
    }
}
