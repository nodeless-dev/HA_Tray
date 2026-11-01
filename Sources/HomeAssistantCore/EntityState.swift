import Foundation

public struct EntityState: Codable, Hashable, Identifiable, Sendable {
    public let entityID: String
    public let state: String
    public let attributes: [String: JSONValue]
    public let lastChanged: Date?
    public let lastUpdated: Date?

    public var id: String { entityID }

    public init(
        entityID: String,
        state: String,
        attributes: [String: JSONValue] = [:],
        lastChanged: Date? = nil,
        lastUpdated: Date? = nil
    ) {
        self.entityID = entityID
        self.state = state
        self.attributes = attributes
        self.lastChanged = lastChanged
        self.lastUpdated = lastUpdated
    }

    enum CodingKeys: String, CodingKey {
        case entityID = "entity_id"
        case state
        case attributes
        case lastChanged = "last_changed"
        case lastUpdated = "last_updated"
    }

    public var domain: String {
        entityID.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
    }

    public var objectID: String {
        entityID.split(separator: ".", maxSplits: 1).dropFirst().first.map(String.init) ?? entityID
    }

    public var friendlyName: String {
        attributes["friendly_name"]?.stringValue
            ?? objectID.replacingOccurrences(of: "_", with: " ").capitalized
    }

    public var deviceClass: String? {
        attributes["device_class"]?.stringValue
    }

    public var unitOfMeasurement: String? {
        attributes["unit_of_measurement"]?.stringValue
    }

    public var brightness: Double? {
        attributes["brightness"]?.doubleValue
    }

    public var supportedFeatures: Int {
        attributes["supported_features"]?.intValue ?? 0
    }

    public var minimumValue: Double? {
        attributes["min"]?.doubleValue
    }

    public var maximumValue: Double? {
        attributes["max"]?.doubleValue
    }

    public var valueStep: Double? {
        attributes["step"]?.doubleValue
    }

    public var isUnavailable: Bool {
        state == "unavailable" || state == "unknown"
    }

    /// An `unknown` state can still accept a valid service call; only Home
    /// Assistant's explicit `unavailable` state makes commands unavailable.
    public var canReceiveCommands: Bool {
        state != "unavailable"
    }

    public var isOn: Bool {
        switch domain {
        case "lock":
            return ["locked", "locking"].contains(state)
        case "cover", "garage_door", "valve":
            return ["open", "opening"].contains(state)
        case "climate":
            return !["off", "unavailable", "unknown"].contains(state)
        case "media_player":
            return ["on", "playing", "paused", "buffering"].contains(state)
        case "vacuum":
            return ["cleaning", "returning"].contains(state)
        case "timer":
            return ["active", "paused"].contains(state)
        default:
            return ["on", "home", "active", "open", "playing", "heat", "cool"].contains(state)
        }
    }
}

public extension JSONDecoder {
    static var homeAssistant: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(value) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO-8601 date: \(value)"
            )
        }
        return decoder
    }
}
