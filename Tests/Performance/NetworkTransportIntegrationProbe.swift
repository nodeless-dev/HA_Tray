import Darwin
import Foundation

@main
struct NetworkTransportIntegrationProbe {
    static func main() async throws {
        let basePath = ProcessInfo.processInfo.environment["HA_PROBE_BASE_PATH"] ?? ""
        guard CommandLine.arguments.count == 4,
              let port = UInt16(CommandLine.arguments[1]),
              let count = Int(CommandLine.arguments[2]), count > 0,
              let url = URL(string: "ws://127.0.0.1:\(port)\(basePath)/api/websocket") else {
            fputs("Usage: NetworkTransportIntegrationProbe <port> <count> <handshake|cancel|ping|race|timeout|auth-invalid|oversize>\n", stderr)
            exit(2)
        }
        let mode = CommandLine.arguments[3]
        guard ["handshake", "cancel", "ping", "race", "timeout", "auth-invalid", "oversize"].contains(mode) else { exit(2) }
        let began = ContinuousClock.now
        for index in 0..<count {
            let transport = try NetworkWebSocketTransport(url: url)
            if mode == "race" {
                let pending = Task { try await transport.start() }
                pending.cancel()
                do { try await pending.value } catch is CancellationError {} catch { exit(1) }
                transport.cancel()
                continue
            }
            try await transport.start()
            let greeting = try JSONSerialization.jsonObject(with: await transport.receive()) as? [String: Any]
            guard greeting?["type"] as? String == "auth_required" else {
                fputs("Invalid greeting on connection \(index + 1).\n", stderr)
                exit(1)
            }
            if mode == "timeout" {
                do {
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { _ = try await transport.receive() }
                        group.addTask {
                            try await Task.sleep(for: .milliseconds(20))
                            throw HomeAssistantError.websocket("délai de test dépassé")
                        }
                        try await group.next()
                        group.cancelAll()
                    }
                    fputs("A stalled read unexpectedly completed.\n", stderr)
                    exit(1)
                } catch let error as HomeAssistantError {
                    guard error == .websocket("délai de test dépassé") else { throw error }
                }
            } else if mode == "cancel" {
                let pending = Task { try await transport.receive() }
                try await Task.sleep(for: .milliseconds(10))
                pending.cancel()
                do {
                    _ = try await pending.value
                    fputs("Cancelled read returned a value.\n", stderr)
                    exit(1)
                } catch is CancellationError {
                } catch {
                    fputs("Cancelled read returned another error: \(error)\n", stderr)
                    exit(1)
                }
            } else {
                let auth = try JSONSerialization.data(withJSONObject: ["type": "auth", "access_token": "performance-test"])
                try await transport.send(auth)
                let accepted = try JSONSerialization.jsonObject(with: await transport.receive()) as? [String: Any]
                if mode == "auth-invalid" {
                    guard accepted?["type"] as? String == "auth_invalid" else { exit(1) }
                    transport.cancel()
                    continue
                }
                guard accepted?["type"] as? String == "auth_ok" else { exit(1) }
                let subscription = try JSONSerialization.data(withJSONObject: [
                    "type": "subscribe_trigger", "id": 1,
                    "trigger": ["platform": "state", "entity_id": ["light.performance_test"]]
                ])
                try await transport.send(subscription)
                let response = try JSONSerialization.jsonObject(with: await transport.receive()) as? [String: Any]
                guard response?["type"] as? String == "result", response?["success"] as? Bool == true else { exit(1) }
                if mode == "oversize" {
                    do {
                        _ = try await transport.receive()
                        fputs("Oversized message was accepted.\n", stderr)
                        exit(1)
                    } catch {}
                } else if mode == "ping" {
                    let pendingRead = Task { try? await transport.receive() }
                    defer { pendingRead.cancel() }
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask { try await transport.ping() }
                        group.addTask {
                            try await Task.sleep(for: .seconds(2))
                            throw HomeAssistantError.websocket("pong absent")
                        }
                        try await group.next()
                        group.cancelAll()
                    }
                } else {
                    do { _ = try await transport.receive() } catch {}
                }
            }
            transport.cancel()
        }
        print("PASS: \(count) \(mode) operations in \(began.duration(to: .now)); PID: \(getpid())")
        fflush(stdout)
        if ProcessInfo.processInfo.environment["HA_PROBE_NO_WAIT"] != "1" {
            try await Task.sleep(for: .seconds(120))
        }
    }
}
