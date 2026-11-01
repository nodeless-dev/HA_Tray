import Foundation

public enum ShortcutDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case toggle
    case button
    case statusOnly

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var title: String {
        switch self {
        case .automatic: "Selon l’entité"
        case .toggle: "Interrupteur"
        case .button: "Bouton d’action"
        case .statusOnly: "État uniquement"
        }
    }
}

public enum ShortcutTint: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case blue
    case green
    case orange
    case red
    case purple
    case pink
    case yellow
    case gray

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var title: String {
        switch self {
        case .automatic: "Automatique"
        case .blue: "Bleu"
        case .green: "Vert"
        case .orange: "Orange"
        case .red: "Rouge"
        case .purple: "Violet"
        case .pink: "Rose"
        case .yellow: "Jaune"
        case .gray: "Gris"
        }
    }
}

public enum ShortcutIconMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case custom
    case none

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var title: String {
        switch self {
        case .automatic: "Automatique"
        case .custom: "Personnalisée"
        case .none: "Aucune"
        }
    }
}

/// Lets users correct overly optimistic light capabilities reported by an
/// integration without changing the Home Assistant entity itself.
public enum LightControlPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case whiteTemperatureOnly
    case brightnessOnly
    case switchOnly

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var title: String {
        switch self {
        case .automatic: "Automatique"
        case .whiteTemperatureOnly: "Blanc uniquement"
        case .brightnessOnly: "Luminosité uniquement"
        case .switchOnly: "Interrupteur uniquement"
        }
    }
}

public enum BatteryDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic
    case shown
    case hidden

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: rawValue) ?? .automatic
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var title: String {
        switch self {
        case .automatic: "Automatique"
        case .shown: "Affichée"
        case .hidden: "Masquée"
        }
    }
}

public struct EntityShortcut: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var entityID: String
    public var customName: String
    public var customIcon: String
    public var iconMode: ShortcutIconMode
    public var tint: ShortcutTint
    public var decimalPlaces: Int?
    public var displayMode: ShortcutDisplayMode
    public var categoryID: UUID?
    public var lightControlPreference: LightControlPreference
    public var batteryDisplayMode: BatteryDisplayMode
    public var serviceDomain: String
    public var serviceName: String
    public var serviceData: [String: JSONValue]

    public init(
        id: UUID = UUID(),
        entityID: String,
        customName: String = "",
        customIcon: String = "",
        iconMode: ShortcutIconMode = .automatic,
        tint: ShortcutTint = .automatic,
        decimalPlaces: Int? = nil,
        displayMode: ShortcutDisplayMode = .automatic,
        categoryID: UUID? = nil,
        lightControlPreference: LightControlPreference = .automatic,
        batteryDisplayMode: BatteryDisplayMode = .automatic,
        serviceDomain: String = "",
        serviceName: String = "",
        serviceData: [String: JSONValue] = [:]
    ) {
        self.id = id
        self.entityID = entityID
        self.customName = customName
        self.customIcon = customIcon
        self.iconMode = iconMode
        self.tint = tint
        self.decimalPlaces = decimalPlaces.map { min(max($0, 0), 6) }
        self.displayMode = displayMode
        self.categoryID = categoryID
        self.lightControlPreference = lightControlPreference
        self.batteryDisplayMode = batteryDisplayMode
        self.serviceDomain = serviceDomain
        self.serviceName = serviceName
        self.serviceData = serviceData
    }

    public var trimmedName: String? {
        let value = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public var trimmedIcon: String? {
        guard iconMode == .custom else { return nil }
        let value = customIcon.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    public var showsIcon: Bool { iconMode != .none }

    public var hasCustomService: Bool {
        !serviceDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !serviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }


    public static func isValidEntityID(_ value: String) -> Bool {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 2 else { return false }
        let allowed = CharacterSet.lowercaseLetters
            .union(.decimalDigits)
            .union(CharacterSet(charactersIn: "_"))
        return components.allSatisfy { component in
            !component.isEmpty
                && component.unicodeScalars.allSatisfy { allowed.contains($0) }
                && component.first != "_"
                && component.last != "_"
        }
        && !components[0].contains("__")
    }

    enum CodingKeys: String, CodingKey {
        case id
        case entityID
        case customName
        case customIcon
        case iconMode
        case tint
        case decimalPlaces
        case displayMode
        case categoryID
        case lightControlPreference
        case batteryDisplayMode
        case serviceDomain
        case serviceName
        case serviceData
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let customIcon = try container.decodeIfPresent(String.self, forKey: .customIcon) ?? ""
        let migratedIconMode = customIcon.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ShortcutIconMode.automatic
            : .custom

        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            entityID: try container.decode(String.self, forKey: .entityID),
            customName: try container.decodeIfPresent(String.self, forKey: .customName) ?? "",
            customIcon: customIcon,
            iconMode: try container.decodeIfPresent(ShortcutIconMode.self, forKey: .iconMode)
                ?? migratedIconMode,
            tint: try container.decodeIfPresent(ShortcutTint.self, forKey: .tint) ?? .automatic,
            decimalPlaces: try container.decodeIfPresent(Int.self, forKey: .decimalPlaces),
            displayMode: try container.decodeIfPresent(ShortcutDisplayMode.self, forKey: .displayMode)
                ?? .automatic,
            categoryID: try container.decodeIfPresent(UUID.self, forKey: .categoryID),
            lightControlPreference: try container.decodeIfPresent(
                LightControlPreference.self,
                forKey: .lightControlPreference
            ) ?? .automatic,
            batteryDisplayMode: try container.decodeIfPresent(
                BatteryDisplayMode.self,
                forKey: .batteryDisplayMode
            ) ?? .automatic,
            serviceDomain: try container.decodeIfPresent(String.self, forKey: .serviceDomain) ?? "",
            serviceName: try container.decodeIfPresent(String.self, forKey: .serviceName) ?? "",
            serviceData: try container.decodeIfPresent([String: JSONValue].self, forKey: .serviceData) ?? [:]
        )
    }
}
