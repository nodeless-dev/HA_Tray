import Foundation
@testable import HomeAssistantCore
import Testing

@Suite("Contrôle des lumières")
struct LightControlTests {
    @Test("Détection stricte des capacités modernes")
    func modernCapabilitiesAreTyped() throws {
        let state = EntityState(
            entityID: "light.bureau",
            state: "on",
            attributes: [
                "supported_color_modes": .array([
                    .string("brightness"),
                    .string("color_temp"),
                    .string("hs"),
                    .string("hs"),
                    .string("future_mode")
                ]),
                "color_mode": .string("hs"),
                "brightness": .number(128),
                "color_temp_kelvin": .number(2_700),
                "min_color_temp_kelvin": .number(2_000),
                "max_color_temp_kelvin": .number(6_500),
                "hs_color": .array([.number(32), .number(74)]),
                // Legacy COLOR must not add RGB/XY to modern declarations.
                "supported_features": .number(16)
            ]
        )

        let light = try #require(LightControlState(state))
        #expect(light.entityID == "light.bureau")
        #expect(light.isOn)
        #expect(light.colorMode == .hs)
        #expect(light.supportedColorModes == [.brightness, .colorTemperature, .hs])
        #expect(light.supportsBrightness)
        #expect(light.supportsColorTemperature)
        #expect(light.supportsHSColor)
        #expect(light.supportsColor)
        #expect(!light.supportsRGBColor)
        #expect(!light.supportsXYColor)
        #expect(light.brightnessPercent == 50.2)
        #expect(light.colorTemperatureKelvin == 2_700)
        #expect(light.minimumColorTemperatureKelvin == 2_000)
        #expect(light.maximumColorTemperatureKelvin == 6_500)
        #expect(light.hsColor == LightHSColor(hue: 32, saturation: 74))
    }

    @Test("L’attribut moderne même malformé empêche les capacités inventées")
    func malformedModernCapabilitiesDoNotFallBackToLegacy() throws {
        let state = EntityState(
            entityID: "light.simple",
            state: "off",
            attributes: [
                "supported_color_modes": .string("hs"),
                "supported_features": .number(19)
            ]
        )

        let light = try #require(LightControlState(state))
        #expect(light.supportedColorModes.isEmpty)
        #expect(!light.supportsBrightness)
        #expect(!light.supportsColorTemperature)
        #expect(!light.supportsHSColor)
        #expect(!light.supportsColor)
        #expect(light.turnOn()?.data == ["entity_id": .string("light.simple")])
    }

    @Test("Compatibilité avec les anciennes capacités lumière")
    func legacyCapabilitiesRemainSupported() throws {
        let state = EntityState(
            entityID: "light.ancienne",
            state: "on",
            attributes: [
                "supported_features": .number(19),
                "color_temp": .number(250),
                "min_mireds": .number(153),
                "max_mireds": .number(500)
            ]
        )

        let light = try #require(LightControlState(state))
        #expect(light.supportedColorModes == [.brightness, .colorTemperature, .hs])
        #expect(light.supportsBrightness)
        #expect(light.supportsColorTemperature)
        #expect(light.supportsHSColor)
        #expect(light.supportsColor)
        #expect(!light.supportsRGBColor)
        #expect(!light.supportsXYColor)
        #expect(light.colorTemperatureKelvin == 4_000)
        #expect(light.minimumColorTemperatureKelvin == 2_000)
        #expect((light.maximumColorTemperatureKelvin ?? 0) > 6_535)
    }

    @Test("Appels de service adaptés à chaque représentation de couleur")
    func colorServiceCallsMatchAdvertisedModes() throws {
        let state = EntityState(
            entityID: "light.ruban",
            state: "on",
            attributes: [
                "supported_color_modes": .array([
                    .string("color_temp"), .string("hs"), .string("rgb"), .string("xy")
                ]),
                "min_color_temp_kelvin": .number(2_200),
                "max_color_temp_kelvin": .number(6_000)
            ]
        )
        let light = try #require(LightControlState(state))

        let temperature = try #require(light.setColorTemperature(8_000, brightnessPercent: 42))
        #expect(temperature.domain == "light")
        #expect(temperature.service == "turn_on")
        #expect(temperature.data["entity_id"] == .string("light.ruban"))
        #expect(temperature.data["brightness_pct"] == .number(42))
        #expect(temperature.data["color_temp_kelvin"] == .number(6_000))

        let hs = try #require(light.setHSColor(.init(hue: 400, saturation: -4)))
        #expect(hs.data["hs_color"] == .array([.number(360), .number(0)]))

        let rgb = try #require(light.setRGBColor(.init(red: -1, green: 128, blue: 300)))
        #expect(rgb.data["rgb_color"] == .array([.number(0), .number(128), .number(255)]))

        let xy = try #require(light.setXYColor(.init(x: -0.2, y: 1.4)))
        #expect(xy.data["xy_color"] == .array([.number(0), .number(1)]))
        #expect(light.turnOff().service == "turn_off")

        let hsOnly = try #require(LightControlState(EntityState(
            entityID: "light.hs_seule",
            state: "on",
            attributes: ["supported_color_modes": .array([.string("hs")])]
        )))
        #expect(hsOnly.supportsColor)
        #expect(!hsOnly.supportsRGBColor)
        #expect(hsOnly.setRGBColor(.init(red: 12, green: 34, blue: 56)) != nil)
    }

    @Test("Aucun paramètre incompatible ou ambigu n’est envoyé")
    func unsupportedAndConflictingControlsAreRejected() throws {
        let state = EntityState(
            entityID: "light.blanc",
            state: "on",
            attributes: [
                "supported_color_modes": .array([.string("color_temp")]),
                "min_color_temp_kelvin": .number(2_000),
                "max_color_temp_kelvin": .number(6_500)
            ]
        )
        let light = try #require(LightControlState(state))

        #expect(light.supportsBrightness)
        #expect(light.supportsColorTemperature)
        #expect(!light.supportsHSColor)
        #expect(!light.supportsColor)
        #expect(light.setHSColor(.init(hue: 10, saturation: 20)) == nil)
        #expect(light.setRGBColor(.init(red: 1, green: 2, blue: 3)) == nil)
        #expect(light.setXYColor(.init(x: 0.3, y: 0.3)) == nil)
        #expect(light.turnOn(brightnessPercent: .nan) == nil)
        #expect(light.turnOn(
            colorTemperatureKelvin: 3_000,
            hsColor: .init(hue: 10, saturation: 20)
        ) == nil)
    }

    @Test("L’allumage et la couleur préservent la luminosité courante")
    func nonBrightnessCommandsDoNotInjectAStaleBrightness() throws {
        let state = EntityState(
            entityID: "light.bureau",
            state: "on",
            attributes: [
                "supported_color_modes": .array([
                    .string("brightness"), .string("color_temp"), .string("hs")
                ]),
                "brightness": .number(64),
                "min_color_temp_kelvin": .number(2_000),
                "max_color_temp_kelvin": .number(6_500)
            ]
        )
        let light = try #require(LightControlState(state))

        // Home Assistant restores the lamp's last brightness when no
        // brightness is supplied. A UI draft must never be injected here:
        // it may still contain the previous/default slider value while an
        // asynchronous turn-on command is completing.
        let turnOn = try #require(light.turnOn())
        #expect(turnOn.data == ["entity_id": .string("light.bureau")])

        let color = try #require(light.setRGBColor(.init(red: 255, green: 128, blue: 32)))
        #expect(color.data["brightness_pct"] == nil)

        let temperature = try #require(light.setColorTemperature(3_200))
        #expect(temperature.data["brightness_pct"] == nil)

        let explicitBrightness = try #require(light.setBrightness(25.4))
        #expect(explicitBrightness.data["brightness_pct"] == .number(25))
    }

    @Test("La luminosité Home Assistant couvre exactement zéro à cent pour cent")
    func brightnessNormalizationUsesHomeAssistantScale() throws {
        func percentage(for rawBrightness: Double) throws -> Double? {
            let state = EntityState(
                entityID: "light.test",
                state: "on",
                attributes: [
                    "supported_color_modes": .array([.string("brightness")]),
                    "brightness": .number(rawBrightness)
                ]
            )
            return try #require(LightControlState(state)).brightnessPercent
        }

        #expect(try percentage(for: 0) == 0)
        #expect(try percentage(for: 1) == 0.4)
        #expect(try percentage(for: 128) == 50.2)
        #expect(try percentage(for: 255) == 100)
        #expect(try percentage(for: 300) == 100)
    }

    @Test("Le mode automatique expose le contrôleur lumière")
    func automaticPresentationUsesLightControl() throws {
        let state = EntityState(
            entityID: "light.salon",
            state: "on",
            attributes: ["supported_color_modes": .array([.string("brightness")])]
        )
        let shortcut = EntityShortcut(entityID: state.entityID)

        guard case .light(let light) = EntityPresentation.controlKind(
            for: state,
            shortcut: shortcut
        ) else {
            Issue.record("Le contrôle lumière spécialisé était attendu")
            return
        }
        #expect(light.supportsBrightness)
        #expect(EntityPresentation.action(
            for: false,
            state: state,
            shortcut: shortcut
        ) == light.turnOff())

        var forcedToggle = shortcut
        forcedToggle.displayMode = .toggle
        #expect(EntityPresentation.controlKind(for: state, shortcut: forcedToggle) == .toggle)
    }

    @Test("Une entité non lumière ne crée pas de contrôleur lumière")
    func nonLightEntityIsRejected() {
        #expect(LightControlState(EntityState(entityID: "switch.salon", state: "on")) == nil)
    }
}
