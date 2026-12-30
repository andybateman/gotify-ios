import Foundation

/// Gotify for reading messages, iPush for telling it where this phone is.
struct GotifyAPI {
    let gotify: URL
    let ipush: URL
    let clientToken: String

    /// Our own session, with nothing kept on disk. The shared one files every reply in Caches, token and all.
    /// No point locking the key in the Keychain with a copy under the mat.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    struct Failure: LocalizedError {
        let host: String, status: Int
        var errorDescription: String? {
            status == 401 ? "\(host) refused the client token" : "\(host) answered with an error (\(status))"
        }
    }

    /// The newest messages, or those before `since`. `app` keeps it to one application.
    func messages(app: Int? = nil, since: Int? = nil, limit: Int = 50) async throws -> MessagePage {
        try JSONDecoder().decode(MessagePage.self, from: await messageData(app: app, since: since, limit: limit))
    }

    /// The same, as sent, for keeping a copy.
    func messageData(app: Int? = nil, since: Int? = nil, limit: Int = 50) async throws -> Data {
        let path = app.map { "application/\($0)/message" } ?? "message"
        var query = [URLQueryItem(name: "limit", value: String(limit))]
        if let since { query.append(URLQueryItem(name: "since", value: String(since))) }
        let url = gotify.appending(path: path).appending(queryItems: query)
        return try await send(URLRequest(url: url))
    }

    /// Gotify has no way to ask for one message, but "one message, before the next ID" comes to the same thing.
    func message(_ id: Int) async throws -> Message? {
        try await messages(since: id + 1, limit: 1).messages.first { $0.id == id }
    }

    func applicationData() async throws -> Data {
        try await send(URLRequest(url: gotify.appending(path: "application")))
    }

    func delete(_ message: Message) async throws {
        var request = URLRequest(url: gotify.appending(path: "message/\(message.id)"))
        request.httpMethod = "DELETE"
        do {
            _ = try await send(request)
        } catch let error as Failure where error.status == 404 {
            // Already gone, which is what we wanted.
        }
    }

    func stream() -> AsyncThrowingStream<LiveStream.Event, Error> {
        var url = URLComponents(url: gotify.appending(path: "stream"), resolvingAgainstBaseURL: false)!
        url.scheme = url.scheme == "http" ? "ws" : "wss"
        var request = URLRequest(url: url.url!)
        request.setValue(clientToken, forHTTPHeaderField: "X-Gotify-Key")
        return LiveStream.events(request)
    }

    func iconURL(_ app: GotifyApp) -> URL? {
        app.image.flatMap { $0.isEmpty ? nil : gotify.appending(path: $0) }
    }

    func register(deviceToken: Data, key: Data) async throws {
        // An Xcode build and a TestFlight build are known to different Apple servers.
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        var request = URLRequest(url: ipush.appending(path: "devices"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode([
            "token": deviceToken.map { String(format: "%02x", $0) }.joined(),
            "environment": environment,
            "key": key.base64EncodedString(),
        ])
        _ = try await send(request)
    }

    private func send(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 15
        request.setValue(clientToken, forHTTPHeaderField: "X-Gotify-Key")
        let (data, response) = try await Self.session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure(host: request.url?.host() ?? "Server", status: status) }
        return data
    }
}
