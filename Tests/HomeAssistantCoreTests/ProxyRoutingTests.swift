import CFNetwork
import Foundation
import Testing
@testable import HomeAssistantCore

@Suite("Sélection du transport WebSocket")
struct ProxyRoutingTests {
    @Test("Une route directe est requise et la découverte automatique reste protégée")
    func routes() {
        let secure = URL(string: "wss://ha.example.test/api/websocket")!
        let insecure = URL(string: "ws://ha.example.test/api/websocket")!
        let cases: [(URL, [String: Any]?, Bool)] = [
            (secure, [:], true),
            (insecure, [:], true),
            (insecure, ["HTTPEnable": 1, "HTTPProxy": "proxy.example.test", "HTTPPort": 8080], false),
            (secure, ["HTTPSEnable": 1, "HTTPSProxy": "proxy.example.test", "HTTPSPort": 8080], false),
            (secure, ["SOCKSEnable": 1, "SOCKSProxy": "proxy.example.test", "SOCKSPort": 1080], false),
            (secure, ["ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "https://proxy.example.test/proxy.pac"], false),
            (secure, ["ProxyAutoDiscoveryEnable": 1], false),
            (secure, ["ProxyAutoDiscoveryEnable": "unknown"], false),
            (secure, ["HTTPSEnable": 1, "HTTPSProxy": "proxy.example.test", "HTTPSPort": 8080, "ExceptionsList": ["ha.example.test"]], true),
            (secure, nil, false),
        ]
        for (url, settings, expected) in cases {
            #expect(ProxyRoutingPolicy.useDirectTransport(for: url, settings: settings.map { $0 as CFDictionary }) == expected)
        }
    }
}
