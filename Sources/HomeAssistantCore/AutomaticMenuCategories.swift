import Foundation

/// Compact subset of Home Assistant's area registry used by the menu.
public struct HomeAssistantAreaRegistryEntry: Codable, Equatable, Sendable {
    public let areaID: String
    public let name: String

    public init(areaID: String, name: String) {
        self.areaID = areaID
        self.name = name
    }

    enum CodingKeys: String, CodingKey {
        case areaID = "area_id"
        case name
    }
}

/// Compact subset of Home Assistant's device registry used to inherit an
/// area's identity when an entity has no explicit area override.
public struct HomeAssistantDeviceRegistryEntry: Codable, Equatable, Sendable {
    public let deviceID: String
    public let areaID: String?

    public init(deviceID: String, areaID: String?) {
        self.deviceID = deviceID
        self.areaID = areaID
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "id"
        case areaID = "area_id"
    }
}

/// Compact subset of Home Assistant's entity registry. Entity-level area
/// assignments deliberately take precedence over the parent device's area.
public struct HomeAssistantEntityRegistryEntry: Codable, Equatable, Sendable {
    public let entityID: String
    public let deviceID: String?
    public let areaID: String?

    public init(entityID: String, deviceID: String?, areaID: String?) {
        self.entityID = entityID
        self.deviceID = deviceID
        self.areaID = areaID
    }

    enum CodingKeys: String, CodingKey {
        case entityID = "entity_id"
        case deviceID = "device_id"
        case areaID = "area_id"
    }
}

/// A single immutable registry snapshot. AppModel caches it so opening menu
/// subpanels never performs network work and retains only the three fields per
/// registry entry that the hierarchy actually needs.
public struct HomeAssistantMenuMetadata: Equatable, Sendable {
    public let areas: [HomeAssistantAreaRegistryEntry]
    public let devices: [HomeAssistantDeviceRegistryEntry]
    public let entities: [HomeAssistantEntityRegistryEntry]

    public init(
        areas: [HomeAssistantAreaRegistryEntry],
        devices: [HomeAssistantDeviceRegistryEntry],
        entities: [HomeAssistantEntityRegistryEntry]
    ) {
        self.areas = areas
        self.devices = devices
        self.entities = entities
    }

    /// Resolves Home Assistant's entity-level area override first, then the
    /// parent device area. Building this once also powers category footers
    /// without repeating registry joins from SwiftUI views.
    public func resolvedAreaIDsByEntityID() -> [String: String] {
        let deviceAreasByID = Dictionary(
            devices.lazy.compactMap { entry in
                entry.areaID.map { (entry.deviceID, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [String: String] = [:]
        result.reserveCapacity(entities.count)
        for entity in entities {
            if let areaID = entity.areaID
                ?? entity.deviceID.flatMap({ deviceAreasByID[$0] }) {
                result[entity.entityID] = areaID
            }
        }
        return result
    }
}

public struct AutomaticMenuCategory: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case area(String)
        case entityDomain(String)
    }

    public let id: String
    public let title: String
    public let symbol: String
    public let kind: Kind
    public let entityIDs: [String]

    public init(
        id: String,
        title: String,
        symbol: String,
        kind: Kind,
        entityIDs: [String]
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.entityIDs = entityIDs
    }
}

/// The two sections exposed by the automatic category switch. They remain
/// separate so the UI can preserve the requested hierarchy: rooms first,
/// entity types second.
public struct AutomaticMenuCategories: Equatable, Sendable {
    public let rooms: [AutomaticMenuCategory]
    public let entityTypes: [AutomaticMenuCategory]

    public init(
        rooms: [AutomaticMenuCategory] = [],
        entityTypes: [AutomaticMenuCategory] = []
    ) {
        self.rooms = rooms
        self.entityTypes = entityTypes
    }

    public static let empty = AutomaticMenuCategories()
    public var isEmpty: Bool { rooms.isEmpty && entityTypes.isEmpty }
}

public enum AutomaticMenuCategoryBuilder {
    /// Generates deterministic room and domain groups from only the entities
    /// selected as shortcuts. Footer sensors are excluded to avoid displaying
    /// the same value both in a normal row and in the compact footer.
    public static func build(
        entityIDs: [String],
        metadata: HomeAssistantMenuMetadata,
        excluding excludedEntityIDs: Set<String> = []
    ) -> AutomaticMenuCategories {
        var seenEntityIDs = Set<String>()
        let selectedEntityIDs = entityIDs.filter {
            !excludedEntityIDs.contains($0) && seenEntityIDs.insert($0).inserted
        }
        guard !selectedEntityIDs.isEmpty else { return .empty }

        let areaIDsByEntityID = metadata.resolvedAreaIDsByEntityID()
        let areaNamesByID = Dictionary(
            metadata.areas.lazy.map { ($0.areaID, normalizedAreaName($0.name)) },
            uniquingKeysWith: { first, _ in first }
        )

        var entityIDsByArea: [String: [String]] = [:]
        var entityIDsByDomain: [String: [String]] = [:]

        for entityID in selectedEntityIDs {
            let domain = entityID.split(separator: ".", maxSplits: 1).first.map(String.init) ?? ""
            guard !domain.isEmpty else { continue }
            entityIDsByDomain[domain, default: []].append(entityID)

            guard let areaID = areaIDsByEntityID[entityID],
                  areaNamesByID[areaID] != nil else { continue }
            entityIDsByArea[areaID, default: []].append(entityID)
        }

        let rooms = entityIDsByArea.compactMap { areaID, groupedEntityIDs -> AutomaticMenuCategory? in
            guard let name = areaNamesByID[areaID], !groupedEntityIDs.isEmpty else { return nil }
            return AutomaticMenuCategory(
                id: "area:\(areaID)",
                title: name,
                symbol: "house",
                kind: .area(areaID),
                entityIDs: groupedEntityIDs
            )
        }.sorted(by: categoryTitleOrder)

        let entityTypes = entityIDsByDomain.compactMap { domain, groupedEntityIDs -> AutomaticMenuCategory? in
            guard !groupedEntityIDs.isEmpty else { return nil }
            let presentation = domainPresentation(for: domain)
            return AutomaticMenuCategory(
                id: "domain:\(domain)",
                title: presentation.title,
                symbol: presentation.symbol,
                kind: .entityDomain(domain),
                entityIDs: groupedEntityIDs
            )
        }.sorted { lhs, rhs in
            let lhsPriority = domainPriority(for: lhs.kind)
            let rhsPriority = domainPriority(for: rhs.kind)
            if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
            return categoryTitleOrder(lhs, rhs)
        }

        return AutomaticMenuCategories(rooms: rooms, entityTypes: entityTypes)
    }

    public static func domainPresentation(for domain: String) -> (title: String, symbol: String) {
        let readableDomain = domain.replacingOccurrences(of: "_", with: " ").capitalized
        return switch domain {
        case "light": ("Toutes les lumières", "lightbulb")
        case "climate": ("Toutes les climatisations", "thermometer.medium")
        case "switch": ("Tous les interrupteurs", "power")
        case "sensor": ("Tous les capteurs", "gauge.with.dots.needle.bottom.50percent")
        case "binary_sensor": ("Tous les capteurs binaires", "sensor")
        case "cover": ("Tous les ouvrants", "rectangle.portrait.and.arrow.right")
        case "lock": ("Toutes les serrures", "lock")
        case "fan": ("Tous les ventilateurs", "fan")
        case "media_player": ("Tous les lecteurs multimédias", "play.rectangle")
        case "input_select", "select": ("Tous les sélecteurs", "list.bullet.rectangle")
        case "input_boolean": ("Toutes les options", "switch.2")
        case "button", "input_button": ("Tous les boutons", "button.programmable")
        case "vacuum": ("Tous les aspirateurs", "circle.circle")
        case "scene": ("Toutes les scènes", "sparkles")
        case "script": ("Tous les scripts", "scroll")
        case "automation": ("Toutes les automatisations", "gearshape.2")
        default: ("Toutes les entités · \(readableDomain)", "square.grid.2x2")
        }
    }

    private static func normalizedAreaName(_ name: String) -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Sans nom" : value
    }

    private static func categoryTitleOrder(
        _ lhs: AutomaticMenuCategory,
        _ rhs: AutomaticMenuCategory
    ) -> Bool {
        let comparison = lhs.title.localizedStandardCompare(rhs.title)
        if comparison != .orderedSame { return comparison == .orderedAscending }
        return lhs.id < rhs.id
    }

    private static func domainPriority(for kind: AutomaticMenuCategory.Kind) -> Int {
        guard case .entityDomain(let domain) = kind else { return .max }
        return switch domain {
        case "light": 0
        case "climate": 1
        case "switch": 2
        default: 100
        }
    }
}
