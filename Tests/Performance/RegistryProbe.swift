import Foundation

@main
struct RegistryProbe {
    static func main() async throws {
        guard CommandLine.arguments.count == 2,
              let port = UInt16(CommandLine.arguments[1]),
              let url = URL(string: "http://127.0.0.1:\(port)") else { exit(2) }
        let socket = HomeAssistantWebSocket()
        let metadata = try await socket.fetchMenuMetadata(
            baseURL: url, token: "performance-test", handshakeTimeout: 3
        )
        guard metadata.areas.count == 1,
              metadata.devices.count == 1,
              metadata.entities.count == 1,
              metadata.resolvedAreaIDsByEntityID()["light.performance_test"] == "test_area" else {
            fputs("Registry result was incomplete.\n", stderr)
            exit(1)
        }
        print("PASS: all registries decoded and the entity resolved to its area")
    }
}
