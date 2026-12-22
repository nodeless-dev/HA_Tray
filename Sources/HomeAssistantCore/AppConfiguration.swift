import Foundation
import Network

public enum ConnectionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case localOnly
    case remoteOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "Automatique"
        case .localOnly: "Locale uniquement"
        case .remoteOnly: "Distante uniquement"
        }
    }
}

public enum StateUpdateMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case stateChanges
    case periodic

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stateChanges: "Temps réel"
        case .periodic: "À intervalle régulier"
        }
    }
}

public struct AppConfiguration: Codable, Equatable, Sendable {
    public var localURL: String
    public var remoteURL: String
    public var connectionMode: ConnectionMode
    public var requestTimeout: Double
    public var fallbackRefreshInterval: Double
    public var stateUpdateMode: StateUpdateMode
    public var stateUpdateInterval: Double
    public var showStateInMenuBar: Bool
    public var launchAtLogin: Bool
    public var allowInsecureLocalHTTP: Bool
    public var trustedWiFiName: String
    /// Enables the automatically generated menu hierarchy (Home Assistant
    /// areas first, then entity domains). Kept off by default so existing
    /// installations retain their flat shortcut menu after an update.
    public var categoryViewEnabled: Bool
    /// Sensors displayed in the compact footer of every automatic category.
    /// Values are normalized at the persistence boundary to keep the live
    /// subscription free of duplicates and malformed entity identifiers.
    public var categoryFooterSensorEntityIDs: [String]
    public var energyWidget: EnergyWidgetConfiguration

    public init(
        localURL: String = "http://homeassistant.local:8123",
        remoteURL: String = "",
        connectionMode: ConnectionMode = .automatic,
        requestTimeout: Double = 5,
        fallbackRefreshInterval: Double = 60,
        stateUpdateMode: StateUpdateMode = .stateChanges,
        stateUpdateInterval: Double = 30,
        showStateInMenuBar: Bool = true,
        launchAtLogin: Bool = false,
        allowInsecureLocalHTTP: Bool = false,
        trustedWiFiName: String = "",
        categoryViewEnabled: Bool = false,
        categoryFooterSensorEntityIDs: [String] = [],
        energyWidget: EnergyWidgetConfiguration = EnergyWidgetConfiguration()
    ) {
        self.localURL = localURL
        self.remoteURL = remoteURL
        self.connectionMode = connectionMode
        self.requestTimeout = requestTimeout
        self.fallbackRefreshInterval = min(max(fallbackRefreshInterval, 30), 3_600)
        self.stateUpdateMode = stateUpdateMode
        self.stateUpdateInterval = min(max(stateUpdateInterval, 5), 3_600)
        self.showStateInMenuBar = showStateInMenuBar
        self.launchAtLogin = launchAtLogin
        self.allowInsecureLocalHTTP = allowInsecureLocalHTTP
        self.trustedWiFiName = trustedWiFiName
        self.categoryViewEnabled = categoryViewEnabled
        self.categoryFooterSensorEntityIDs = Self.normalizedEntityIDs(categoryFooterSensorEntityIDs)
        self.energyWidget = energyWidget
    }

    public var isConfigured: Bool {
        switch connectionMode {
        case .automatic:
            return allowedLocalURL != nil || allowedRemoteURL != nil
        case .localOnly:
            return allowedLocalURL != nil
        case .remoteOnly:
            return allowedRemoteURL != nil
        }
    }

    public var normalizedLocalURL: URL? { Self.normalizeURL(localURL) }
    public var normalizedRemoteURL: URL? { Self.normalizeURL(remoteURL) }

    public var allowedLocalURL: URL? {
        guard let url = normalizedLocalURL else { return nil }
        if url.scheme == "https" { return url }
        let trustedName = trustedWiFiName.trimmingCharacters(in: .whitespacesAndNewlines)
        return allowInsecureLocalHTTP
            && !trustedName.isEmpty
            && Self.isPlausiblyLocalHost(url.host(percentEncoded: false)) ? url : nil
    }

    public var allowedRemoteURL: URL? {
        guard let url = normalizedRemoteURL, url.scheme == "https" else { return nil }
        return url
    }

    public var candidateURLs: [URL] {
        switch connectionMode {
        case .automatic:
            return [allowedLocalURL, allowedRemoteURL].compactMap { $0 }.uniqued()
        case .localOnly:
            return [allowedLocalURL].compactMap { $0 }
        case .remoteOnly:
            return [allowedRemoteURL].compactMap { $0 }
        }
    }

    /// Compares only the values edited in the Connection settings pane.
    public func hasSameConnectionSettings(as other: AppConfiguration) -> Bool {
        localURL == other.localURL
            && remoteURL == other.remoteURL
            && connectionMode == other.connectionMode
            && requestTimeout == other.requestTimeout
            && allowInsecureLocalHTTP == other.allowInsecureLocalHTTP
            && trustedWiFiName == other.trustedWiFiName
    }

    public static func normalizeURL(_ input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        let withScheme: String
        if value.contains("://") {
            withScheme = value
        } else {
            withScheme = "http://\(value)"
        }

        guard var components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil else {
            return nil
        }

        components.scheme = scheme
        while components.path.count > 1 && components.path.hasSuffix("/") {
            components.path.removeLast()
        }
        if components.path == "/" { components.path = "" }
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// Trims, validates and de-duplicates entity identifiers while preserving
    /// the order selected by the user.
    public static func normalizedEntityIDs(_ entityIDs: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(entityIDs.count)

        for value in entityIDs {
            let entityID = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard EntityShortcut.isValidEntityID(entityID), seen.insert(entityID).inserted else {
                continue
            }
            result.append(entityID)
        }
        return result
    }

    static func isPlausiblyLocalHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        if host == "localhost" || host.hasSuffix(".local") { return true }

        let ipv4Components = host.split(separator: ".", omittingEmptySubsequences: false)
        let ipv4 = ipv4Components.compactMap { UInt8($0) }
        if ipv4Components.count == 4, ipv4.count == 4 {
            return ipv4[0] == 10
                || (ipv4[0] == 172 && (16...31).contains(ipv4[1]))
                || (ipv4[0] == 192 && ipv4[1] == 168)
                || (ipv4[0] == 169 && ipv4[1] == 254)
                || ipv4[0] == 127
        }

        guard let address = IPv6Address(host) else { return false }
        let bytes = address.rawValue
        let isLoopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        let isUniqueLocal = bytes[0] & 0b1111_1110 == 0b1111_1100
        let isLinkLocal = bytes[0] == 0xfe && bytes[1] & 0b1100_0000 == 0b1000_0000
        return isLoopback || isUniqueLocal || isLinkLocal
    }

    enum CodingKeys: String, CodingKey {
        case localURL
        case remoteURL
        case connectionMode
        case requestTimeout
        case fallbackRefreshInterval
        case stateUpdateMode
        case stateUpdateInterval
        case showStateInMenuBar
        case launchAtLogin
        case allowInsecureLocalHTTP
        case trustedWiFiName
        case categoryViewEnabled
        case categoryFooterSensorEntityIDs
        case energyWidget
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            localURL: try container.decodeIfPresent(String.self, forKey: .localURL)
                ?? "http://homeassistant.local:8123",
            remoteURL: try container.decodeIfPresent(String.self, forKey: .remoteURL) ?? "",
            connectionMode: try container.decodeIfPresent(ConnectionMode.self, forKey: .connectionMode)
                ?? .automatic,
            requestTimeout: try container.decodeIfPresent(Double.self, forKey: .requestTimeout) ?? 5,
            fallbackRefreshInterval: try container.decodeIfPresent(Double.self, forKey: .fallbackRefreshInterval)
                ?? 60,
            stateUpdateMode: try container.decodeIfPresent(StateUpdateMode.self, forKey: .stateUpdateMode)
                ?? .stateChanges,
            stateUpdateInterval: try container.decodeIfPresent(Double.self, forKey: .stateUpdateInterval)
                ?? 30,
            showStateInMenuBar: try container.decodeIfPresent(Bool.self, forKey: .showStateInMenuBar) ?? true,
            launchAtLogin: try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false,
            allowInsecureLocalHTTP: try container.decodeIfPresent(Bool.self, forKey: .allowInsecureLocalHTTP)
                ?? false,
            trustedWiFiName: try container.decodeIfPresent(String.self, forKey: .trustedWiFiName) ?? "",
            categoryViewEnabled: try container.decodeIfPresent(Bool.self, forKey: .categoryViewEnabled) ?? false,
            categoryFooterSensorEntityIDs: try container.decodeIfPresent(
                [String].self,
                forKey: .categoryFooterSensorEntityIDs
            ) ?? [],
            energyWidget: try container.decodeIfPresent(EnergyWidgetConfiguration.self, forKey: .energyWidget)
                ?? EnergyWidgetConfiguration()
        )
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
