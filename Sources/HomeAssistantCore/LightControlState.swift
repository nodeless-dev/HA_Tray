import Foundation

/// Color modes advertised by Home Assistant's `light` integration.
public enum LightColorMode: String, CaseIterable, Hashable, Sendable {
    case onOff = "onoff"
    case brightness
    case colorTemperature = "color_temp"
    case hs
    case xy
    case rgb
    case rgbw
    case rgbww
    case white
}

public struct LightHSColor: Equatable, Sendable {
    public let hue: Double
    public let saturation: Double

    public init(hue: Double, saturation: Double) {
        self.hue = hue
        self.saturation = saturation
    }
}

public struct LightRGBColor: Equatable, Sendable {
    public let red: Int
    public let green: Int
    public let blue: Int

    public init(red: Int, green: Int, blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

public struct LightXYColor: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Typed view of the controls that a Home Assistant light explicitly exposes.
///
/// `supported_color_modes` is authoritative for modern entities. The legacy
/// `supported_features` flags are only used when that attribute is absent, so
/// the UI never offers a color representation that conflicts with a modern
/// integration's declared capabilities.
public struct LightControlState: Equatable, Sendable {
    public let entityID: String
    public let isOn: Bool
    public let colorMode: LightColorMode?
    public let supportedColorModes: [LightColorMode]

    public let brightnessPercent: Double?
    public let colorTemperatureKelvin: Double?
    public let minimumColorTemperatureKelvin: Double?
    public let maximumColorTemperatureKelvin: Double?
    public let hsColor: LightHSColor?
    public let rgbColor: LightRGBColor?
    public let xyColor: LightXYColor?

    private let usesLegacyCapabilities: Bool
    private let legacySupportedFeatures: Int

    public init?(_ state: EntityState) {
        guard state.domain == "light" else { return nil }

        entityID = state.entityID
        isOn = state.isOn
        colorMode = state.attributes["color_mode"]?.stringValue
            .flatMap(LightColorMode.init(rawValue:))

        if let advertisedModes = state.attributes["supported_color_modes"] {
            supportedColorModes = Self.uniqueColorModes(advertisedModes.arrayValue ?? [])
            usesLegacyCapabilities = false
        } else {
            supportedColorModes = Self.legacyColorModes(
                supportedFeatures: state.supportedFeatures
            )
            usesLegacyCapabilities = true
        }
        legacySupportedFeatures = state.supportedFeatures

        brightnessPercent = Self.brightnessPercent(state.brightness)
        colorTemperatureKelvin = Self.colorTemperatureKelvin(from: state.attributes)

        let temperatureBounds = Self.colorTemperatureBounds(from: state.attributes)
        minimumColorTemperatureKelvin = temperatureBounds?.minimum
        maximumColorTemperatureKelvin = temperatureBounds?.maximum

        hsColor = Self.hsColor(state.attributes["hs_color"])
        rgbColor = Self.rgbColor(state.attributes["rgb_color"])
        xyColor = Self.xyColor(state.attributes["xy_color"])
    }

    public var supportsBrightness: Bool {
        if usesLegacyCapabilities {
            return legacySupportedFeatures & LegacyFeature.brightness != 0
        }
        return supportedColorModes.contains { Self.brightnessColorModes.contains($0) }
    }

    public var supportsColorTemperature: Bool {
        if usesLegacyCapabilities {
            return legacySupportedFeatures & LegacyFeature.colorTemperature != 0
        }
        return supportedColorModes.contains(.colorTemperature)
    }

    public var supportsHSColor: Bool {
        if usesLegacyCapabilities {
            return legacySupportedFeatures & LegacyFeature.color != 0
        }
        return supportedColorModes.contains(.hs)
    }

    public var supportsRGBColor: Bool {
        supportedColorModes.contains(.rgb)
    }

    public var supportsXYColor: Bool {
        supportedColorModes.contains(.xy)
    }

    /// Whether Home Assistant can translate a generic color request to one of
    /// the entity's advertised color modes. This is the capability a platform
    /// color picker should use; the HS/RGB/XY properties above remain the exact
    /// raw modes reported by the integration.
    public var supportsColor: Bool {
        if usesLegacyCapabilities {
            return legacySupportedFeatures & LegacyFeature.color != 0
        }
        return supportedColorModes.contains { Self.fullColorModes.contains($0) }
    }

    /// Builds a single `light.turn_on` request while rejecting color controls
    /// that the entity does not advertise. At most one color representation may
    /// be sent at a time, matching Home Assistant's service semantics.
    public func turnOn(
        brightnessPercent: Double? = nil,
        colorTemperatureKelvin: Double? = nil,
        hsColor: LightHSColor? = nil,
        rgbColor: LightRGBColor? = nil,
        xyColor: LightXYColor? = nil
    ) -> ServiceCall? {
        let requestedColors = [
            colorTemperatureKelvin != nil,
            hsColor != nil,
            rgbColor != nil,
            xyColor != nil
        ].filter { $0 }.count
        guard requestedColors <= 1 else { return nil }

        var data: [String: JSONValue] = ["entity_id": .string(entityID)]

        if let brightnessPercent {
            guard supportsBrightness, brightnessPercent.isFinite else { return nil }
            data["brightness_pct"] = .number(Self.clamped(brightnessPercent, 0...100).rounded())
        }

        if let colorTemperatureKelvin {
            guard supportsColorTemperature, colorTemperatureKelvin.isFinite else { return nil }
            data["color_temp_kelvin"] = .number(normalizedColorTemperature(colorTemperatureKelvin))
        }

        if let hsColor {
            guard supportsHSColor, hsColor.hue.isFinite, hsColor.saturation.isFinite else {
                return nil
            }
            data["hs_color"] = .array([
                .number(Self.clamped(hsColor.hue, 0...360)),
                .number(Self.clamped(hsColor.saturation, 0...100))
            ])
        }

        if let rgbColor {
            // `rgb_color` is Home Assistant's portable service representation:
            // HA translates it to HS, XY, RGBW or RGBWW when necessary.
            guard supportsColor else { return nil }
            data["rgb_color"] = .array([
                .number(Double(Self.clamped(rgbColor.red, 0...255))),
                .number(Double(Self.clamped(rgbColor.green, 0...255))),
                .number(Double(Self.clamped(rgbColor.blue, 0...255)))
            ])
        }

        if let xyColor {
            guard supportsXYColor, xyColor.x.isFinite, xyColor.y.isFinite else { return nil }
            data["xy_color"] = .array([
                .number(Self.clamped(xyColor.x, 0...1)),
                .number(Self.clamped(xyColor.y, 0...1))
            ])
        }

        return ServiceCall(domain: "light", service: "turn_on", data: data)
    }

    public func turnOff() -> ServiceCall {
        ServiceCall(domain: "light", service: "turn_off", entityID: entityID)
    }

    public func setBrightness(_ percent: Double) -> ServiceCall? {
        turnOn(brightnessPercent: percent)
    }

    public func setColorTemperature(
        _ kelvin: Double,
        brightnessPercent: Double? = nil
    ) -> ServiceCall? {
        turnOn(
            brightnessPercent: brightnessPercent,
            colorTemperatureKelvin: kelvin
        )
    }

    public func setHSColor(
        _ color: LightHSColor,
        brightnessPercent: Double? = nil
    ) -> ServiceCall? {
        turnOn(brightnessPercent: brightnessPercent, hsColor: color)
    }

    public func setRGBColor(
        _ color: LightRGBColor,
        brightnessPercent: Double? = nil
    ) -> ServiceCall? {
        turnOn(brightnessPercent: brightnessPercent, rgbColor: color)
    }

    public func setXYColor(
        _ color: LightXYColor,
        brightnessPercent: Double? = nil
    ) -> ServiceCall? {
        turnOn(brightnessPercent: brightnessPercent, xyColor: color)
    }

    private func normalizedColorTemperature(_ value: Double) -> Double {
        let lower = minimumColorTemperatureKelvin ?? 2_000
        let upper = maximumColorTemperatureKelvin ?? 6_535
        return Self.clamped(value, lower...upper).rounded()
    }

    private static let brightnessColorModes: Set<LightColorMode> = [
        .brightness, .colorTemperature, .hs, .xy, .rgb, .rgbw, .rgbww, .white
    ]

    private static let fullColorModes: Set<LightColorMode> = [
        .hs, .xy, .rgb, .rgbw, .rgbww
    ]

    private static func uniqueColorModes(_ values: [JSONValue]) -> [LightColorMode] {
        var result: [LightColorMode] = []
        var seen = Set<LightColorMode>()
        for value in values {
            guard case .string(let rawMode) = value,
                  let mode = LightColorMode(rawValue: rawMode.lowercased()),
                  seen.insert(mode).inserted else { continue }
            result.append(mode)
        }
        return result
    }

    private static func legacyColorModes(supportedFeatures: Int) -> [LightColorMode] {
        var modes: [LightColorMode] = []
        if supportedFeatures & LegacyFeature.brightness != 0 {
            modes.append(.brightness)
        }
        if supportedFeatures & LegacyFeature.colorTemperature != 0 {
            modes.append(.colorTemperature)
        }
        if supportedFeatures & LegacyFeature.color != 0 {
            modes.append(.hs)
        }
        return modes.isEmpty ? [.onOff] : modes
    }

    private static func brightnessPercent(_ brightness: Double?) -> Double? {
        guard let brightness, brightness.isFinite else { return nil }
        return (clamped(brightness, 0...255) / 255 * 1000).rounded() / 10
    }

    private static func colorTemperatureKelvin(
        from attributes: [String: JSONValue]
    ) -> Double? {
        if let kelvin = attributes["color_temp_kelvin"]?.doubleValue,
           kelvin.isFinite,
           kelvin > 0 {
            return kelvin
        }
        if let mired = attributes["color_temp"]?.doubleValue,
           mired.isFinite,
           mired > 0 {
            return 1_000_000 / mired
        }
        return nil
    }

    private static func colorTemperatureBounds(
        from attributes: [String: JSONValue]
    ) -> (minimum: Double, maximum: Double)? {
        if let minimum = attributes["min_color_temp_kelvin"]?.doubleValue,
           let maximum = attributes["max_color_temp_kelvin"]?.doubleValue,
           minimum.isFinite,
           maximum.isFinite,
           minimum > 0,
           maximum > 0 {
            return (min(minimum, maximum), max(minimum, maximum))
        }

        if let minimumMired = attributes["min_mireds"]?.doubleValue,
           let maximumMired = attributes["max_mireds"]?.doubleValue,
           minimumMired.isFinite,
           maximumMired.isFinite,
           minimumMired > 0,
           maximumMired > 0 {
            let first = 1_000_000 / minimumMired
            let second = 1_000_000 / maximumMired
            return (min(first, second), max(first, second))
        }
        return nil
    }

    private static func hsColor(_ value: JSONValue?) -> LightHSColor? {
        guard let values = value?.arrayValue,
              values.count == 2,
              let hue = values[0].doubleValue,
              let saturation = values[1].doubleValue,
              hue.isFinite,
              saturation.isFinite else { return nil }
        return LightHSColor(
            hue: clamped(hue, 0...360),
            saturation: clamped(saturation, 0...100)
        )
    }

    private static func rgbColor(_ value: JSONValue?) -> LightRGBColor? {
        guard let values = value?.arrayValue,
              values.count == 3,
              let rawRed = values[0].doubleValue,
              let rawGreen = values[1].doubleValue,
              let rawBlue = values[2].doubleValue,
              rawRed.isFinite,
              rawGreen.isFinite,
              rawBlue.isFinite else { return nil }
        return LightRGBColor(
            red: Int(clamped(rawRed.rounded(), 0...255)),
            green: Int(clamped(rawGreen.rounded(), 0...255)),
            blue: Int(clamped(rawBlue.rounded(), 0...255))
        )
    }

    private static func xyColor(_ value: JSONValue?) -> LightXYColor? {
        guard let values = value?.arrayValue,
              values.count == 2,
              let x = values[0].doubleValue,
              let y = values[1].doubleValue,
              x.isFinite,
              y.isFinite else { return nil }
        return LightXYColor(x: clamped(x, 0...1), y: clamped(y, 0...1))
    }

    private static func clamped<T: Comparable>(_ value: T, _ range: ClosedRange<T>) -> T {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

private enum LegacyFeature {
    static let brightness = 1
    static let colorTemperature = 2
    static let color = 16
}
