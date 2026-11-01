import Darwin
import Foundation

@main
struct WebSocketMemoryProbe {
    static func main() async throws {
        let arguments = CommandLine.arguments
        let basePath = ProcessInfo.processInfo.environment["HA_PROBE_BASE_PATH"] ?? ""
        guard arguments.count == 3,
              let port = UInt16(arguments[1]),
              let count = Int(arguments[2]), count > 0,
              let url = URL(string: "http://127.0.0.1:\(port)\(basePath)") else {
            fputs("Usage: WebSocketMemoryProbe <port> <connection-count>\n", stderr)
            exit(2)
        }

        let socket = HomeAssistantWebSocket()
        var connectedCount = 0
        for _ in 0..<count {
            let stream = await socket.connect(
                baseURL: url,
                token: "performance-test",
                entityIDs: ["light.performance_test"],
                handshakeTimeout: 5
            )
            do {
                for try await event in stream {
                    if case .connected = event { connectedCount += 1 }
                }
            } catch {
                // The test server deliberately closes each established connection.
            }
        }
        await socket.disconnect()
        guard connectedCount == count else {
            fputs("Only \(connectedCount) of \(count) connections were established.\n", stderr)
            exit(1)
        }
        print("Established \(connectedCount) connections. PID: \(getpid())")
        print("Measure with: footprint \(getpid())")
        fflush(stdout)
        if ProcessInfo.processInfo.environment["HA_PROBE_NO_WAIT"] != "1" {
            try await Task.sleep(for: .seconds(120))
        }
    }
}
