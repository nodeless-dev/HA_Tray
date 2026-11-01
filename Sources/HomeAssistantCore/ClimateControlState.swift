import Foundation

/// Typed view of the capabilities exposed by a Home Assistant climate entity.
public struct ClimateControlState: Equatable, Sendable {
    public let entityID: String
    public let hvacMode: String
    public let hvacAction: String?
    public let hvacModes: [String]

    public let currentTemperature: Double?
    public let targetTemperature: Double?
    public let targetTemperatureLow: Double?
    public let targetTemperatureHigh: Double?
    public let minimumTemperature: Double
    public let maximumTemperature: Double
    public let temperatureStep: Double
    public let temperatureUnit: String?

    public let currentHumidity: Double?
    public let targetHumidity: Double?
    public let minimumHumidity: Double
    public let maximumHumidity: Double
    public let humidityStep: Double

    public let presetMode: String?
    public let presetModes: [String]
    public let fanMode: String?
    public let fanModes: [String]
    public let swingMode: String?
    public let swingModes: [String]
    public let horizontalSwingMode: String?
    public let horizontalSwingModes: [String]
    public let supportedFeatures: Int

    public init?(_ state: EntityState) {
        guard state.domain == "climate" else { return nil }

        entityID = state.entityID
        hvacMode = state.state
        hvacAction = state.attributes["hvac_action"]?.stringValue
        hvacModes = Self.uniqueStrings(state.attributes["hvac_modes"]?.stringArrayValue ?? [])

        currentTemperature = state.attributes["current_temperature"]?.doubleValue
        targetTemperature = state.attributes["temperature"]?.doubleValue
        targetTemperatureLow = state.attributes["target_temp_low"]?.doubleValue
        targetTemperatureHigh = state.attributes["target_temp_high"]?.doubleValue

        let rawMinimumTemperature = state.attributes["min_temp"]?.doubleValue ?? 7
        let rawMaximumTemperature = state.attributes["max_temp"]?.doubleValue ?? 35
        minimumTemperature = min(rawMinimumTemperature, rawMaximumTemperature)
        maximumTemperature = max(rawMinimumTemperature, rawMaximumTemperature)
        temperatureStep = Self.positiveStep(
            state.attributes["target_temp_step"]?.doubleValue
                ?? state.attributes["target_temperature_step"]?.doubleValue,
            fallback: 0.5
        )
        temperatureUnit = state.attributes["temperature_unit"]?.stringValue
            ?? state.unitOfMeasurement

        currentHumidity = state.attributes["current_humidity"]?.doubleValue
        targetHumidity = state.attributes["humidity"]?.doubleValue
        let rawMinimumHumidity = state.attributes["min_humidity"]?.doubleValue ?? 30
        let rawMaximumHumidity = state.attributes["max_humidity"]?.doubleValue ?? 99
        minimumHumidity = min(rawMinimumHumidity, rawMaximumHumidity)
        maximumHumidity = max(rawMinimumHumidity, rawMaximumHumidity)
        humidityStep = Self.positiveStep(
            state.attributes["target_humidity_step"]?.doubleValue,
            fallback: 1
        )

        presetMode = state.attributes["preset_mode"]?.stringValue
        presetModes = Self.uniqueStrings(state.attributes["preset_modes"]?.stringArrayValue ?? [])
        fanMode = state.attributes["fan_mode"]?.stringValue
        fanModes = Self.uniqueStrings(state.attributes["fan_modes"]?.stringArrayValue ?? [])
        swingMode = state.attributes["swing_mode"]?.stringValue
        swingModes = Self.uniqueStrings(state.attributes["swing_modes"]?.stringArrayValue ?? [])
        horizontalSwingMode = state.attributes["swing_horizontal_mode"]?.stringValue
        horizontalSwingModes = Self.uniqueStrings(
            state.attributes["swing_horizontal_modes"]?.stringArrayValue ?? []
        )
        supportedFeatures = state.attributes["supported_features"]?.intValue ?? 0
    }

    public var supportsTargetTemperature: Bool {
        hasFeature(.targetTemperature)
    }

    public var supportsTargetTemperatureRange: Bool {
        hasFeature(.targetTemperatureRange)
    }

    public var supportsTargetHumidity: Bool {
        hasFeature(.targetHumidity)
    }

    public var supportsFanMode: Bool {
        !fanModes.isEmpty && hasFeature(.fanMode)
    }

    public var supportsPresetMode: Bool {
        !presetModes.isEmpty && hasFeature(.presetMode)
    }

    public var supportsSwingMode: Bool {
        !swingModes.isEmpty && hasFeature(.swingMode)
    }

    public var supportsHorizontalSwingMode: Bool {
        !horizontalSwingModes.isEmpty
            && hasFeature(.horizontalSwingMode)
    }

    public var supportsTurnOff: Bool { hasFeature(.turnOff) }
    public var supportsTurnOn: Bool { hasFeature(.turnOn) }

    public func setHVACMode(_ mode: String) -> ServiceCall? {
        guard hvacModes.contains(mode) else { return nil }
        return service("set_hvac_mode", ["hvac_mode": .string(mode)])
    }

    public func setTargetTemperature(_ value: Double) -> ServiceCall? {
        guard supportsTargetTemperature, !supportsTargetTemperatureRange else { return nil }
        return service(
            "set_temperature",
            ["temperature": .number(normalizedTemperature(value))]
        )
    }

    public func setTargetTemperatureRange(low: Double, high: Double) -> ServiceCall? {
        guard supportsTargetTemperatureRange, low <= high else { return nil }
        let normalizedLow = normalizedTemperature(low)
        let normalizedHigh = normalizedTemperature(high)
        return service(
            "set_temperature",
            [
                "target_temp_low": .number(min(normalizedLow, normalizedHigh)),
                "target_temp_high": .number(max(normalizedLow, normalizedHigh))
            ]
        )
    }

    public func setTargetHumidity(_ value: Double) -> ServiceCall? {
        guard supportsTargetHumidity else { return nil }
        return service("set_humidity", ["humidity": .number(normalizedHumidity(value))])
    }

    public func setPresetMode(_ mode: String) -> ServiceCall? {
        guard supportsPresetMode, presetModes.contains(mode) else { return nil }
        return service("set_preset_mode", ["preset_mode": .string(mode)])
    }

    public func setFanMode(_ mode: String) -> ServiceCall? {
        guard supportsFanMode, fanModes.contains(mode) else { return nil }
        return service("set_fan_mode", ["fan_mode": .string(mode)])
    }

    public func setSwingMode(_ mode: String) -> ServiceCall? {
        guard supportsSwingMode, swingModes.contains(mode) else { return nil }
        return service("set_swing_mode", ["swing_mode": .string(mode)])
    }

    public func setHorizontalSwingMode(_ mode: String) -> ServiceCall? {
        guard supportsHorizontalSwingMode, horizontalSwingModes.contains(mode) else { return nil }
        return service(
            "set_swing_horizontal_mode",
            ["swing_horizontal_mode": .string(mode)]
        )
    }

    public func turnOn() -> ServiceCall? {
        guard supportsTurnOn else { return nil }
        return service("turn_on")
    }

    public func turnOff() -> ServiceCall? {
        guard supportsTurnOff else { return nil }
        return service("turn_off")
    }

    private func hasFeature(_ feature: ClimateFeature) -> Bool {
        supportedFeatures & feature.rawValue != 0
    }

    private func normalizedTemperature(_ value: Double) -> Double {
        Self.normalized(
            value,
            minimum: minimumTemperature,
            maximum: maximumTemperature,
            step: temperatureStep
        )
    }

    private func normalizedHumidity(_ value: Double) -> Double {
        Self.normalized(
            value,
            minimum: minimumHumidity,
            maximum: maximumHumidity,
            step: humidityStep
        )
    }

    private func service(
        _ name: String,
        _ additionalData: [String: JSONValue] = [:]
    ) -> ServiceCall {
        var data = additionalData
        data["entity_id"] = .string(entityID)
        return ServiceCall(domain: "climate", service: name, data: data)
    }

    private static func positiveStep(_ value: Double?, fallback: Double) -> Double {
        guard let value, value.isFinite, value > 0 else { return fallback }
        return value
    }

    private static func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func normalized(
        _ value: Double,
        minimum: Double,
        maximum: Double,
        step: Double
    ) -> Double {
        guard value.isFinite else { return minimum }
        let clamped = min(max(value, minimum), maximum)
        let snapped = minimum + ((clamped - minimum) / step).rounded() * step
        let bounded = min(max(snapped, minimum), maximum)
        return (bounded * 1_000_000).rounded() / 1_000_000
    }
}

private enum ClimateFeature: Int, Sendable {
    case targetTemperature = 1
    case targetTemperatureRange = 2
    case targetHumidity = 4
    case fanMode = 8
    case presetMode = 16
    case swingMode = 32
    case turnOff = 128
    case turnOn = 256
    case horizontalSwingMode = 512
}
