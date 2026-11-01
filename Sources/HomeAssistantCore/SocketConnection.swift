import Foundation

protocol SocketConnection: AnyObject, Sendable {
    func start() async throws
    func receive() async throws -> Data
    func send(_ data: Data) async throws
    func ping() async throws
    func cancel()
}

extension NetworkWebSocketTransport: SocketConnection {}

final class URLSessionSocketConnection: SocketConnection {
    private let task: URLSessionWebSocketTask
    init(_ task: URLSessionWebSocketTask) { self.task = task }
    func start() async throws { task.resume() }
    func receive() async throws -> Data {
        let message = try await task.receive()
        switch message {
        case .data(let data): return data
        case .string(let text): return Data(text.utf8)
        @unknown default: throw HomeAssistantError.websocket("format de message inconnu")
        }
    }
    func send(_ data: Data) async throws {
        guard let text = String(data: data, encoding: .utf8) else {
            throw HomeAssistantError.malformedData("encodage WebSocket UTF-8 impossible")
        }
        try await task.send(.string(text))
    }
    func ping() async throws {
        let completion = OneShotPingCompletion()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                completion.install(continuation)
                completion.scheduleTimeout(for: task)
                task.sendPing { error in
                    if let error { completion.finish(.failure(error)) }
                    else { completion.finish(.success(())) }
                }
            }
        } onCancel: { [task] in
            completion.finish(.failure(CancellationError()))
            task.cancel(with: .goingAway, reason: nil)
        }
    }
    func cancel() { task.cancel(with: .goingAway, reason: nil) }
    func cancelNormally() { task.cancel(with: .normalClosure, reason: nil) }
}
