import Foundation
import Network

/// Network.framework connection for direct WebSocket routes.
final class NetworkWebSocketTransport: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "ha-tray.websocket")

    init(url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
            throw HomeAssistantError.invalidURL
        }
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.maximumMessageSize = 1_048_576
        let parameters = scheme == "wss" ? NWParameters.tls : NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
    }

    func start() async throws {
        try await perform { [connection, queue] gate in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.stateUpdateHandler = nil
                    gate.finish(.success(()))
                case .waiting(let error), .failed(let error):
                    connection.stateUpdateHandler = nil
                    gate.finish(.failure(error))
                case .cancelled:
                    connection.stateUpdateHandler = nil
                    gate.finish(.failure(CancellationError()))
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    func receive() async throws -> Data {
        try await perform { [connection] (gate: NetworkOperation<Data>) in
            connection.receiveMessage { data, _, _, error in
                if let error {
                    gate.finish(.failure(error))
                } else if let data {
                    gate.finish(.success(data))
                } else {
                    gate.finish(.failure(HomeAssistantError.websocket("connexion fermée")))
                }
            }
        }
    }

    func send(_ data: Data) async throws {
        try await perform { [connection] (gate: NetworkOperation<Void>) in
            let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
            let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
            connection.send(content: data, contentContext: context, isComplete: true,
                            completion: .contentProcessed { error in
                if let error { gate.finish(.failure(error)) }
                else { gate.finish(.success(())) }
            })
        }
    }

    func ping() async throws {
        // Network.framework delivers pong callbacks while a receive is active.
        try await perform { [connection, queue] (gate: NetworkOperation<Void>) in
            let metadata = NWProtocolWebSocket.Metadata(opcode: .ping)
            metadata.setPongHandler(queue) { error in
                if let error { gate.finish(.failure(error)) }
                else { gate.finish(.success(())) }
            }
            let context = NWConnection.ContentContext(identifier: "ping", metadata: [metadata])
            connection.send(content: Data(), contentContext: context, isComplete: true,
                            completion: .contentProcessed { error in
                if let error { gate.finish(.failure(error)) }
            })
        }
    }

    func cancel() {
        connection.cancel()
    }

    private func perform<Value: Sendable>(
        _ begin: @escaping @Sendable (NetworkOperation<Value>) -> Void
    ) async throws -> Value {
        let gate = NetworkOperation<Value>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
                gate.beginIfPending {
                    begin(gate)
                }
            }
        } onCancel: { [connection] in
            gate.finish(.failure(CancellationError()))
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
    }
}

private final class NetworkOperation<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Value, Error>?
    private var continuation: CheckedContinuation<Value, Error>?

    func install(_ continuation: CheckedContinuation<Value, Error>) {
        lock.lock()
        if let result {
            lock.unlock()
            continuation.resume(with: result)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func finish(_ result: Result<Value, Error>) {
        lock.lock()
        guard self.result == nil else { lock.unlock(); return }
        self.result = result
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
    }

    func beginIfPending(_ begin: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard result == nil else { return }
        begin()
    }
}
