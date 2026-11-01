import Foundation
@testable import HomeAssistantCore
import Testing

@Suite("Préférences des contrôles de lumière")
struct LightControlPreferenceTests {
    @Test("Les anciens raccourcis conservent la détection automatique")
    func legacyShortcutDefaultsToAutomatic() throws {
        let legacy = #"{"entityID":"light.bureau"}"#
        let shortcut = try JSONDecoder().decode(EntityShortcut.self, from: Data(legacy.utf8))

        #expect(shortcut.lightControlPreference == .automatic)
    }

    @Test("La préférence de lumière est persistée")
    func preferenceRoundTrips() throws {
        let shortcut = EntityShortcut(
            entityID: "light.bureau",
            lightControlPreference: .whiteTemperatureOnly
        )

        let data = try JSONEncoder().encode(shortcut)
        let decoded = try JSONDecoder().decode(EntityShortcut.self, from: data)

        #expect(decoded.lightControlPreference == .whiteTemperatureOnly)
    }

    @Test("Une valeur future retombe sur le mode automatique")
    func unknownPreferenceFallsBackToAutomatic() throws {
        let future = #"{"entityID":"light.bureau","lightControlPreference":"future_mode"}"#
        let shortcut = try JSONDecoder().decode(EntityShortcut.self, from: Data(future.utf8))

        #expect(shortcut.lightControlPreference == .automatic)
    }

    @Test("Le mode batterie est rétrocompatible et persisté")
    func batteryDisplayModeMigratesAndRoundTrips() throws {
        let legacy = #"{"entityID":"binary_sensor.fenetre"}"#
        let migrated = try JSONDecoder().decode(EntityShortcut.self, from: Data(legacy.utf8))
        #expect(migrated.batteryDisplayMode == .automatic)

        var customized = migrated
        customized.batteryDisplayMode = .hidden
        let data = try JSONEncoder().encode(customized)
        let decoded = try JSONDecoder().decode(EntityShortcut.self, from: data)
        #expect(decoded.batteryDisplayMode == .hidden)
    }

    @Test("Les niveaux de batterie usuels sont détectés et bornés")
    func batteryLevelsAreDetectedAndClamped() {
        let attributed = EntityState(
            entityID: "binary_sensor.fenetre",
            state: "off",
            attributes: ["battery_level": .number(83)]
        )
        let batterySensor = EntityState(
            entityID: "sensor.batterie_fenetre",
            state: "37.5",
            attributes: ["device_class": .string("battery"), "unit_of_measurement": .string("%")]
        )
        let excessive = EntityState(
            entityID: "sensor.batterie_test",
            state: "120",
            attributes: ["device_class": .string("battery")]
        )
        let humidity = EntityState(
            entityID: "sensor.humidite",
            state: "63",
            attributes: ["device_class": .string("humidity"), "unit_of_measurement": .string("%")]
        )

        #expect(EntityPresentation.batteryLevel(for: attributed) == 83)
        #expect(EntityPresentation.batteryLevel(for: batterySensor) == 37.5)
        #expect(EntityPresentation.batteryLevel(for: excessive) == 100)
        #expect(EntityPresentation.batteryLevel(for: humidity) == nil)
    }
}
