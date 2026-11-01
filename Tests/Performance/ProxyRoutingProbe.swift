import CFNetwork
import Foundation

@main
struct ProxyRoutingProbe {
    static func main() {
        let secure = URL(string: "wss://ha.example.test/api/websocket")!
        let insecure = URL(string: "ws://ha.example.test/api/websocket")!
        let direct: [String: Any] = [:]
        let http: [String: Any] = ["HTTPEnable": 1, "HTTPProxy": "proxy.example.test", "HTTPPort": 8080]
        let https: [String: Any] = ["HTTPSEnable": 1, "HTTPSProxy": "proxy.example.test", "HTTPSPort": 8080]
        let socks: [String: Any] = ["SOCKSEnable": 1, "SOCKSProxy": "proxy.example.test", "SOCKSPort": 1080]
        let automatic: [String: Any] = ["ProxyAutoConfigEnable": 1, "ProxyAutoConfigURLString": "https://proxy.example.test/proxy.pac"]
        let discovery: [String: Any] = ["ProxyAutoDiscoveryEnable": 1]
        let malformed: [String: Any] = ["ProxyAutoDiscoveryEnable": "unknown"]
        let bypass: [String: Any] = ["HTTPSEnable": 1, "HTTPSProxy": "proxy.example.test", "HTTPSPort": 8080, "ExceptionsList": ["ha.example.test"]]
        let cases: [(String, URL, [String: Any]?, Bool)] = [
            ("direct HTTPS", secure, direct, true),
            ("direct HTTP", insecure, direct, true),
            ("HTTP proxy", insecure, http, false),
            ("HTTPS proxy", secure, https, false),
            ("SOCKS proxy", secure, socks, false),
            ("automatic proxy", secure, automatic, false),
            ("automatic discovery", secure, discovery, false),
            ("malformed discovery", secure, malformed, false),
            ("proxy bypass", secure, bypass, true),
            ("unknown settings", secure, nil, false),
        ]
        for (name, url, settings, expected) in cases {
            let observed = ProxyRoutingPolicy.useDirectTransport(for: url, settings: settings.map { $0 as CFDictionary })
            guard observed == expected else {
                fputs("FAIL: \(name): expected \(expected), got \(observed)\n", stderr)
                exit(1)
            }
            print("PASS: \(name)")
        }
    }
}
