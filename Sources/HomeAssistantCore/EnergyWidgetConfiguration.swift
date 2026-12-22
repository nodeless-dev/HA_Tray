import Foundation

public struct EnergyWidgetConfiguration: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    private var solar: String?
    private var home: String?
    private var battery: String?

    public init(isEnabled: Bool = false) {
        self.isEnabled = isEnabled
    }

    public subscript(metric: EnergyMetric) -> String? {
        get {
            switch metric {
            case .solar: solar
            case .home: home
            case .battery: battery
            }
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let entityID = EntityShortcut.isValidEntityID(trimmed) ? trimmed : nil
            switch metric {
            case .solar: solar = entityID
            case .home: home = entityID
            case .battery: battery = entityID
            }
        }
    }

    public var activeEntityIDs: Set<String> {
        guard isEnabled else { return [] }
        return Set(EnergyMetric.allCases.compactMap { self[$0] })
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(isEnabled: try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false)
        self[.solar] = try container.decodeIfPresent(String.self, forKey: .solar)
        self[.home] = try container.decodeIfPresent(String.self, forKey: .home)
        self[.battery] = try container.decodeIfPresent(String.self, forKey: .battery)
    }
}

public enum EnergyMetric: String, CaseIterable, Identifiable, Sendable {
    case solar, home, battery

    public var id: Self { self }

    private static let wattsPerUnit: [String: Double] = [
        "mW": 0.001, "W": 1, "kW": 1_000, "MW": 1_000_000,
        "GW": 1_000_000_000, "TW": 1_000_000_000_000,
    ]

    public func accepts(unit: String?) -> Bool {
        guard let unit else { return false }
        return self == .battery ? unit == "%" : Self.wattsPerUnit[unit] != nil
    }

    /// Returns watts for power metrics and a value on the 0–100 scale for charge.
    public func value(from state: EntityState) -> Double? {
        guard let unit = state.unitOfMeasurement,
              let value = Double(state.state), value.isFinite else { return nil }
        if self == .battery {
            return unit == "%" && (0...100).contains(value) ? value : nil
        }
        guard let factor = Self.wattsPerUnit[unit] else { return nil }
        let watts = value * factor
        return watts.isFinite ? watts : nil
    }
}
