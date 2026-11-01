import Foundation

@main
struct AuthRejectionProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 2,
              let port = UInt16(CommandLine.arguments[1]),
              let url = URL(string: "http://127.0.0.1:\(port)") else { exit(2) }
        let socket = HomeAssistantWebSocket()
        let stream = await socket.connect(
            baseURL: url,
            token: "performance-test",
            entityIDs: ["light.performance_test"],
            handshakeTimeout: 3
        )
        do {
            for try await _ in stream {}
            fputs("Authentication unexpectedly succeeded.\n", stderr)
            exit(1)
        } catch HomeAssistantError.unauthorized {
            print("PASS: authentication rejection propagated")
        }
        await socket.disconnect()
    }
}
