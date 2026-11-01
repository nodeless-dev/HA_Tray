import Darwin
import Foundation
import Network
import Security

private let queue = DispatchQueue(label: "ha-tray-websocket-probe")

private func start(_ connection: NWConnection) async -> Bool {
    await withCheckedContinuation { continuation in
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.stateUpdateHandler = nil
                continuation.resume(returning: true)
            case .waiting(let error), .failed(let error):
                fputs("Network connection failed: \(error)\n", stderr)
                connection.stateUpdateHandler = nil
                continuation.resume(returning: false)
            case .cancelled:
                connection.stateUpdateHandler = nil
                continuation.resume(returning: false)
            default:
                break
            }
        }
        connection.start(queue: queue)
    }
}

private func receive(_ connection: NWConnection) async -> [String: Any]? {
    await withCheckedContinuation { continuation in
        connection.receiveMessage { data, _, _, error in
            guard error == nil, let data else { continuation.resume(returning: nil); return }
            continuation.resume(returning: (try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
        }
    }
}

private func send(_ message: [String: Any], through connection: NWConnection) async -> Bool {
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return false }
    let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
    return await withCheckedContinuation { continuation in
        connection.send(
            content: data,
            contentContext: .init(identifier: "text", metadata: [metadata]),
            isComplete: true,
            completion: .contentProcessed { error in continuation.resume(returning: error == nil) }
        )
    }
}

private func fallbackConnection(_ session: URLSession, url: URL) async -> Bool {
    let task = session.webSocketTask(with: url)
    task.resume()
    defer { task.cancel(with: .goingAway, reason: nil) }
    func read() async throws -> [String: Any] {
        let message = try await task.receive()
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return [:]
        }
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }
    func write(_ value: [String: Any]) async throws {
        let data = try JSONSerialization.data(withJSONObject: value)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }
    do {
        guard try await read()["type"] as? String == "auth_required" else { return false }
        try await write(["type": "auth", "access_token": "performance-test"])
        guard try await read()["type"] as? String == "auth_ok" else { return false }
        try await write(["type": "subscribe_trigger", "id": 1,
                         "trigger": ["platform": "state", "entity_id": ["light.performance_test"]]])
        let result = try await read()
        guard result["type"] as? String == "result", result["success"] as? Bool == true else { return false }
        _ = try? await task.receive()
        return true
    } catch {
        fputs("URLSession connection failed: \(error.localizedDescription)\n", stderr)
        return false
    }
}

private func networkConnection(url: URL, tls: Bool, testCA: SecCertificate?) async -> Bool {
    let options = NWProtocolWebSocket.Options()
    options.autoReplyPing = true
    let parameters: NWParameters
    if tls, let testCA {
        // Test-only anchor: preserve certificate and hostname verification
        // without modifying the system trust store.
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(tlsOptions.securityProtocolOptions, { _, trust, complete in
            let evaluation = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetAnchorCertificates(evaluation, [testCA] as CFArray)
            SecTrustSetAnchorCertificatesOnly(evaluation, true)
            SecTrustSetPolicies(evaluation, SecPolicyCreateSSL(true, "127.0.0.1" as CFString))
            var trustError: CFError?
            let accepted = SecTrustEvaluateWithError(evaluation, &trustError)
            if let trustError { fputs("Test trust evaluation: \(trustError)\n", stderr) }
            complete(accepted)
        }, queue)
        parameters = NWParameters(tls: tlsOptions)
    } else {
        parameters = tls ? NWParameters.tls : NWParameters.tcp
    }
    parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
    let connection = NWConnection(to: .url(url), using: parameters)
    defer { connection.cancel() }
    guard await start(connection),
          await receive(connection)?["type"] as? String == "auth_required",
          await send(["type": "auth", "access_token": "performance-test"], through: connection),
          await receive(connection)?["type"] as? String == "auth_ok",
          await send(["type": "subscribe_trigger", "id": 1,
                      "trigger": ["platform": "state", "entity_id": ["light.performance_test"]]],
                     through: connection),
          let result = await receive(connection),
          result["type"] as? String == "result", result["success"] as? Bool == true else { return false }
    _ = await receive(connection)
    return true
}

@main
struct NetworkWebSocketProbe {
    static func main() async throws {
        guard CommandLine.arguments.count >= 3,
              let port = UInt16(CommandLine.arguments[1]),
              let count = Int(CommandLine.arguments[2]), count > 0 else {
            fputs("Usage: NetworkWebSocketProbe <port> <connection-count> [--fallback] [--tls] [--test-ca <DER file>]\n", stderr)
            exit(2)
        }
        let fallbackEnabled = CommandLine.arguments.dropFirst(3).contains("--fallback")
        let tls = CommandLine.arguments.dropFirst(3).contains("--tls")
        var testCA: SecCertificate?
        if let index = CommandLine.arguments.firstIndex(of: "--test-ca") {
            guard tls, index + 1 < CommandLine.arguments.count,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[index + 1])),
                  let certificate = SecCertificateCreateWithData(nil, data as CFData) else {
                fputs("A DER test certificate and --tls are required.\n", stderr)
                exit(2)
            }
            testCA = certificate
        }
        let scheme = tls ? "wss" : "ws"
        guard let url = URL(string: "\(scheme)://127.0.0.1:\(port)/api/websocket") else { exit(2) }
        let fallbackSession = URLSession(configuration: .ephemeral)
        var fallbackCount = 0
        for index in 0..<count {
            if !(await networkConnection(url: url, tls: tls, testCA: testCA)) {
                guard fallbackEnabled, await fallbackConnection(fallbackSession, url: url) else {
                    fputs("Handshake failed at connection \(index + 1)\n", stderr)
                    exit(1)
                }
                fallbackCount += 1
            }
        }
        print("Established \(count) connections (fallback: \(fallbackCount)). PID: \(getpid())")
        print("Measure with: footprint \(getpid())")
        fflush(stdout)
        try await Task.sleep(for: .seconds(120))
    }
}
