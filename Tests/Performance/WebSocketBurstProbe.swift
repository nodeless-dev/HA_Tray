import Foundation

@main
struct WebSocketBurstProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 2,
              let port = UInt16(CommandLine.arguments[1]),
              let url = URL(string: "http://127.0.0.1:\(port)") else {
            fatalError("Usage: WebSocketBurstProbe <port>")
        }
        let socket = HomeAssistantWebSocket()
        let stream = await socket.connect(
            baseURL: url,
            token: "performance-test",
            entityIDs: ["light.performance_test"],
            handshakeTimeout: 5
        )
        // Delay consumption so the bounded stream experiences the burst.
        try await Task.sleep(for: .seconds(1))
        var receivedResync = false
        var receivedLatest = false
        do {
            for try await event in stream {
                switch event {
                case .resyncRequired: receivedResync = true
                case .stateChanged(let state):
                    if state.state == "199" { receivedLatest = true }
                default: break
                }
            }
        } catch {
            // The test server closes the connection after its burst.
        }
        await socket.disconnect()
        guard receivedResync, receivedLatest else {
            fatalError("Burst failed: resync=\(receivedResync), latest=\(receivedLatest)")
        }
        print("PASS: bounded stream signalled a resync and retained the latest event")
    }
}
