import Foundation

/// Gotify's `/stream`, while the app is open. In the background, iPush takes over.
final class LiveStream: NSObject, URLSessionWebSocketDelegate, @unchecked Sendable {
    enum Event { case opened, message(Message) }

    private let continuation: AsyncThrowingStream<Event, Error>.Continuation

    private init(_ continuation: AsyncThrowingStream<Event, Error>.Continuation) {
        self.continuation = continuation
    }

    static func events(_ request: URLRequest) -> AsyncThrowingStream<Event, Error> {
        AsyncThrowingStream { continuation in
            let configuration = URLSessionConfiguration.ephemeral
            // Gotify pings every 45 seconds. Twice that with nothing heard means the line has gone dead.
            configuration.timeoutIntervalForRequest = 90
            let stream = LiveStream(continuation)
            let session = URLSession(configuration: configuration, delegate: stream, delegateQueue: nil)
            let socket = session.webSocketTask(with: request)
            continuation.onTermination = { _ in session.invalidateAndCancel() }
            stream.receive(from: socket)
            socket.resume()
        }
    }

    private func receive(from socket: URLSessionWebSocketTask) {
        socket.receive { [self] result in
            switch result {
            case .success(let frame):
                if case .string(let text) = frame,
                   let message = try? JSONDecoder().decode(Message.self, from: Data(text.utf8)) {
                    continuation.yield(.message(message))
                }
                receive(from: socket)
            case .failure(let error):
                continuation.finish(throwing: error)
            }
        }
    }

    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        continuation.yield(.opened)
    }
}
