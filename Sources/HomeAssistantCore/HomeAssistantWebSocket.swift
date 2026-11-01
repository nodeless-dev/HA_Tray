import Foundation
import CFNetwork

public enum HomeAssistantStreamEvent: Sendable {
    case connected
    case stateChanged(EntityState)
    case stateRemoved(String)
    case resyncRequired(UInt64)
    case message(String)
}

public actor HomeAssistantWebSocket {
    private var socket: (any SocketConnection)?
    private var producer: Task<Void, Never>?
    private var connectionID: UUID?
    private var overflowSequence: UInt64 = 0
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.httpShouldSetCookies = false
        self.session = URLSession(configuration: configuration)
        self.decoder = .homeAssistant
        self.encoder = JSONEncoder()
    }

    deinit {
        socket?.cancel()
        producer?.cancel()
    }

    public func connect(
        baseURL: URL,
        token: String,
        entityIDs: [String],
        handshakeTimeout: TimeInterval = 10
    ) -> AsyncThrowingStream<HomeAssistantStreamEvent, Error> {
        disconnect()
        let id = UUID()
        connectionID = id
        let bufferCapacity = Self.eventBufferCapacity(forEntityCount: entityIDs.count)

        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(bufferCapacity)) { continuation in
            let task = Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.run(
                        baseURL: baseURL,
                        token: token,
                        entityIDs: entityIDs,
                        handshakeTimeout: handshakeTimeout,
                        continuation: continuation
                    )
                    if !Task.isCancelled { continuation.finish() }
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            producer = task
            continuation.onTermination = { [weak self] _ in
                task.cancel()
                Task { await self?.disconnect(ifMatching: id) }
            }
        }
    }

    /// Loads the three registries required by the optional category view over
    /// one short-lived authenticated WebSocket. This connection is independent
    /// from the long-running state stream, and is only opened by AppModel when
    /// automatic categories are enabled and its metadata cache is stale.
    public func fetchMenuMetadata(
        baseURL: URL,
        token: String,
        handshakeTimeout: TimeInterval = 10
    ) async throws -> HomeAssistantMenuMetadata {
        let url = try websocketURL(from: baseURL)
        let task = URLSessionSocketConnection(session.webSocketTask(with: url))
        try await task.start()
        defer { task.cancelNormally() }

        return try await withTaskCancellationHandler {
            try await authenticate(task: task, token: token, timeout: handshakeTimeout)

            let commands: [(id: Int, type: String)] = [
                (1, "config/area_registry/list"),
                (2, "config/device_registry/list"),
                (3, "config/entity_registry/list"),
            ]
            for command in commands {
                try await send(
                    [
                        "id": .number(Double(command.id)),
                        "type": .string(command.type),
                    ],
                    through: task
                )
            }

            var results: [Int: JSONValue] = [:]
            while results.count < commands.count {
                try Task.checkCancellation()
                let envelope = try await receiveEnvelope(from: task, timeout: handshakeTimeout)
                guard envelope.type == "result", let id = envelope.id else { continue }
                guard envelope.success != false else {
                    throw HomeAssistantError.websocket(
                        envelope.error?.message ?? "lecture du registre refusée"
                    )
                }
                guard let result = envelope.result else {
                    throw HomeAssistantError.malformedData("registre Home Assistant vide")
                }
                results[id] = result
            }

            guard let areaResult = results[1],
                  let deviceResult = results[2],
                  let entityResult = results[3] else {
                throw HomeAssistantError.malformedData("registres Home Assistant incomplets")
            }
            return HomeAssistantMenuMetadata(
                areas: try decodeRegistry([HomeAssistantAreaRegistryEntry].self, from: areaResult),
                devices: try decodeRegistry([HomeAssistantDeviceRegistryEntry].self, from: deviceResult),
                entities: try decodeRegistry([HomeAssistantEntityRegistryEntry].self, from: entityResult)
            )
        } onCancel: {
            task.cancel()
        }
    }

    /// State updates are consumed immediately in normal operation, so a large
    /// queue can retain unnecessarily many state payloads during exceptional
    /// bursts. Keep enough room for at least two updates per tracked entity,
    /// while retaining a conservative upper bound for unusually large setups.
    nonisolated static func eventBufferCapacity(forEntityCount count: Int) -> Int {
        let boundedCount = min(max(count, 0), 64)
        return max(boundedCount * 2, 16)
    }

    nonisolated static func yieldStateEvent(
        _ event: HomeAssistantStreamEvent,
        to continuation: AsyncThrowingStream<HomeAssistantStreamEvent, Error>.Continuation,
        overflowSequence: inout UInt64
    ) {
        if case .dropped = continuation.yield(event) {
            overflowSequence &+= 1
            continuation.yield(.resyncRequired(overflowSequence))
        }
    }

    public func latestOverflowSequence() -> UInt64 { overflowSequence }

    public func disconnect() {
        producer?.cancel()
        producer = nil
        socket?.cancel()
        socket = nil
        connectionID = nil
    }

    private func disconnect(ifMatching id: UUID) {
        guard connectionID == id else { return }
        disconnect()
    }

    private func run(
        baseURL: URL,
        token: String,
        entityIDs: [String],
        handshakeTimeout: TimeInterval,
        continuation: AsyncThrowingStream<HomeAssistantStreamEvent, Error>.Continuation
    ) async throws {
        let url = try websocketURL(from: baseURL)
        let (task, greetingReceived) = try await chooseConnection(url: url, timeout: handshakeTimeout)
        defer { task.cancel() }
        try await authenticate(task: task, token: token, timeout: handshakeTimeout, greetingReceived: greetingReceived)

        if entityIDs.isEmpty {
            // Keep one quiet real-time channel alive until the user adds a shortcut.
            try await send(
                [
                    "id": .number(1),
                    "type": .string("subscribe_events"),
                    "event_type": .string("core_config_updated")
                ],
                through: task
            )
        } else {
            try await send(
                [
                    "id": .number(1),
                    "type": .string("subscribe_trigger"),
                    "trigger": .object([
                        "platform": .string("state"),
                        "entity_id": .array(entityIDs.map(JSONValue.string))
                    ])
                ],
                through: task
            )
        }

        let subscription = try await receiveEnvelope(from: task, timeout: handshakeTimeout)
        guard subscription.type == "result", subscription.success != false else {
            throw HomeAssistantError.websocket(subscription.error?.message ?? "abonnement refusé")
        }
        continuation.yield(.connected)
        let activity = WebSocketActivity()

        let heartbeat = Task { [weak task] in
            guard let task else { return }
            while !Task.isCancelled {
                try await Task.sleep(for: .seconds(30), tolerance: .seconds(5))
                try Task.checkCancellation()
                // State events already keep the connection and its intermediary
                // proxies active. Avoid an extra packet when useful traffic was
                // received recently, while preserving the conservative 30 s
                // heartbeat for otherwise idle connections.
                guard activity.hasBeenIdle(for: .seconds(25)) else { continue }
                do {
                    try await self.sendPing(through: task)
                } catch {
                    task.cancel()
                    return
                }
            }
        }
        defer { heartbeat.cancel() }

        while !Task.isCancelled {
            let envelope = try await receiveEnvelope(from: task, timeout: nil)
            activity.markMessageReceived()
            if envelope.type == "event", let event = envelope.event {
                if let state = event.state {
                    Self.yieldStateEvent(.stateChanged(state), to: continuation, overflowSequence: &overflowSequence)
                } else if let entityID = event.entityID {
                    Self.yieldStateEvent(.stateRemoved(entityID), to: continuation, overflowSequence: &overflowSequence)
                }
            } else if envelope.type == "auth_invalid" {
                throw HomeAssistantError.unauthorized
            }
        }
    }

    private func websocketURL(from baseURL: URL) throws -> URL {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            throw HomeAssistantError.invalidURL
        }
        switch components.scheme?.lowercased() {
        case "https": components.scheme = "wss"
        case "http": components.scheme = "ws"
        default: throw HomeAssistantError.invalidURL
        }
        var path = components.path
        if path.hasSuffix("/") { path.removeLast() }
        components.path = path + "/api/websocket"
        guard let url = components.url else { throw HomeAssistantError.invalidURL }
        return url
    }

    private func authenticate(
        task: any SocketConnection,
        token: String,
        timeout: TimeInterval,
        greetingReceived: Bool = false
    ) async throws {
        if !greetingReceived {
            let authRequired = try await receiveEnvelope(from: task, timeout: timeout)
            guard authRequired.type == "auth_required" else {
                throw HomeAssistantError.websocket("protocole d’authentification inattendu")
            }
        }

        try await send(
            ["type": .string("auth"), "access_token": .string(token)],
            through: task
        )
        let authentication = try await receiveEnvelope(from: task, timeout: timeout)
        guard authentication.type == "auth_ok" else {
            if authentication.type == "auth_invalid" {
                throw HomeAssistantError.unauthorized
            }
            throw HomeAssistantError.websocket(authentication.message ?? "authentification refusée")
        }
    }

    private func decodeRegistry<Value: Decodable>(
        _ type: Value.Type,
        from value: JSONValue
    ) throws -> Value {
        do {
            let data = try encoder.encode(value)
            return try decoder.decode(type, from: data)
        } catch {
            throw HomeAssistantError.malformedData(error.localizedDescription)
        }
    }

    private func receiveEnvelope(
        from task: any SocketConnection,
        timeout: TimeInterval?
    ) async throws -> WebSocketEnvelope {
        let data: Data
        if let timeout {
            data = try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask { try await task.receive() }
                group.addTask {
                    try await Task.sleep(for: .seconds(max(1, timeout)))
                    task.cancel()
                    throw HomeAssistantError.websocket("délai de négociation dépassé")
                }
                guard let first = try await group.next() else {
                    throw HomeAssistantError.websocket("connexion fermée")
                }
                group.cancelAll()
                return first
            }
        } else {
            data = try await task.receive()
        }
        do {
            return try decoder.decode(WebSocketEnvelope.self, from: data)
        } catch {
            throw HomeAssistantError.malformedData(error.localizedDescription)
        }
    }

    private func send(_ object: [String: JSONValue], through task: any SocketConnection) async throws {
        try await task.send(encoder.encode(object))
    }

    private func sendPing(through task: any SocketConnection) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await task.ping() }
            group.addTask {
                try await Task.sleep(for: .seconds(10), tolerance: .seconds(1))
                task.cancel()
                throw HomeAssistantError.websocket("délai du heartbeat dépassé")
            }
            guard try await group.next() != nil else { throw CancellationError() }
            group.cancelAll()
        }
    }

    private func chooseConnection(url: URL, timeout: TimeInterval) async throws -> (any SocketConnection, Bool) {
        let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue()
        if ProxyRoutingPolicy.useDirectTransport(for: url, settings: settings) {
            let native = try NetworkWebSocketTransport(url: url)
            socket = native
            do {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    group.addTask { try await native.start() }
                    group.addTask {
                        try await Task.sleep(for: .seconds(max(1, timeout)))
                        native.cancel()
                        throw HomeAssistantError.websocket("délai de négociation dépassé")
                    }
                    guard try await group.next() != nil else { throw CancellationError() }
                    group.cancelAll()
                }
                let greeting = try await receiveEnvelope(from: native, timeout: timeout)
                guard greeting.type == "auth_required" else {
                    throw HomeAssistantError.websocket("protocole d’authentification inattendu")
                }
                return (native, true)
            } catch {
                native.cancel()
                try Task.checkCancellation()
            }
        }
        try Task.checkCancellation()
        let fallback = URLSessionSocketConnection(session.webSocketTask(with: url))
        socket = fallback
        do {
            try await fallback.start()
            try Task.checkCancellation()
        } catch {
            fallback.cancel()
            throw error
        }
        return (fallback, false)
    }

}

/// Heartbeat activity is touched for every received state. A small lock avoids
/// scheduling an actor hop for each event while still making the heartbeat's
/// concurrent read safe.
private final class WebSocketActivity: @unchecked Sendable {
    private let clock: ContinuousClock
    private let lock = NSLock()
    private var lastMessage: ContinuousClock.Instant

    init() {
        let clock = ContinuousClock()
        self.clock = clock
        self.lastMessage = clock.now
    }

    func markMessageReceived() {
        let now = clock.now
        lock.withLock { lastMessage = now }
    }

    func hasBeenIdle(for interval: Duration) -> Bool {
        let now = clock.now
        return lock.withLock { lastMessage.duration(to: now) >= interval }
    }
}

/// URLSession may deliver the ping completion while a cancellation or timeout
/// is racing with it. Keep those three paths idempotent so a checked
/// continuation can never be resumed twice.
final class OneShotPingCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var terminalResult: Result<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    func install(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        if let terminalResult {
            lock.unlock()
            continuation.resume(with: terminalResult)
        } else {
            self.continuation = continuation
            lock.unlock()
        }
    }

    func scheduleTimeout(for socket: URLSessionWebSocketTask) {
        lock.lock()
        guard terminalResult == nil else {
            lock.unlock()
            return
        }
        let timeoutTask = Task { [weak self, weak socket] in
            try? await Task.sleep(for: .seconds(10), tolerance: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.finish(.failure(HomeAssistantError.websocket("délai du heartbeat dépassé")))
            socket?.cancel(with: .goingAway, reason: nil)
        }
        self.timeoutTask = timeoutTask
        lock.unlock()
    }

    func finish(_ result: Result<Void, Error>) {
        lock.lock()
        guard terminalResult == nil else {
            lock.unlock()
            return
        }
        terminalResult = result
        let continuation = continuation
        self.continuation = nil
        let timeoutTask = timeoutTask
        self.timeoutTask = nil
        lock.unlock()

        timeoutTask?.cancel()
        continuation?.resume(with: result)
    }
}

private struct WebSocketEnvelope: Decodable {
    let id: Int?
    let type: String
    let success: Bool?
    let message: String?
    let error: WebSocketErrorBody?
    let event: WebSocketEventBody?
    let result: JSONValue?
}

private struct WebSocketErrorBody: Decodable {
    let message: String?
}

private struct WebSocketEventBody: Decodable {
    let data: WebSocketEventData?
    let variables: WebSocketVariables?

    var state: EntityState? {
        data?.newState ?? variables?.trigger?.toState
    }

    var entityID: String? {
        data?.entityID ?? variables?.trigger?.entityID
    }
}

private struct WebSocketVariables: Decodable {
    let trigger: WebSocketTrigger?
}

private struct WebSocketTrigger: Decodable {
    let entityID: String?
    let toState: EntityState?

    enum CodingKeys: String, CodingKey {
        case entityID = "entity_id"
        case toState = "to_state"
    }
}

private struct WebSocketEventData: Decodable {
    let entityID: String?
    let newState: EntityState?

    enum CodingKeys: String, CodingKey {
        case entityID = "entity_id"
        case newState = "new_state"
    }
}
