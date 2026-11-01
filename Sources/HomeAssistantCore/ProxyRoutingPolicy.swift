import CFNetwork
import Foundation

/// Select the direct transport only when CFNetwork reports
/// exactly one direct route. Unknown, proxy and PAC results use URLSession.
enum ProxyRoutingPolicy {
    static func useDirectTransport(for url: URL, settings: CFDictionary?) -> Bool {
        guard let settings, let values = settings as? [String: Any],
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased() else { return false }
        // Automatic discovery may appear as a direct route until discovery
        // finishes. Preserve URLSession's proxy handling in that case.
        for key in ["ProxyAutoDiscoveryEnable", "ProxyAutoConfigEnable"] {
            if let enabled = values[key] as? NSNumber, enabled.boolValue { return false }
            if values[key] != nil && !(values[key] is NSNumber) { return false }
        }
        switch scheme {
        case "wss": components.scheme = "https"
        case "ws": components.scheme = "http"
        default: return false
        }
        guard let lookupURL = components.url,
              let routes = CFNetworkCopyProxiesForURL(lookupURL as CFURL, settings).takeRetainedValue() as? [[String: Any]],
              routes.count == 1,
              let type = routes[0][kCFProxyTypeKey as String] as? String else { return false }
        return type == (kCFProxyTypeNone as String)
    }
}
