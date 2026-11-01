import Foundation
import HomeAssistantCore
import Testing

@Suite("Catégories automatiques")
struct AutomaticMenuCategoriesTests {
    @Test("Les pièces utilisent l’override d’entité avant l’appareil")
    func areaResolutionAndDomainGroups() {
        let metadata = HomeAssistantMenuMetadata(
            areas: [
                .init(areaID: "salon", name: "Salon"),
                .init(areaID: "bureau", name: "Bureau")
            ],
            devices: [
                .init(deviceID: "device-light", areaID: "salon"),
                .init(deviceID: "device-climate", areaID: "bureau")
            ],
            entities: [
                .init(entityID: "light.lampe", deviceID: "device-light", areaID: "bureau"),
                .init(entityID: "climate.chauffage", deviceID: "device-climate", areaID: nil)
            ]
        )

        let result = AutomaticMenuCategoryBuilder.build(
            entityIDs: ["climate.chauffage", "light.lampe"],
            metadata: metadata
        )

        #expect(result.rooms.map(\.title) == ["Bureau"])
        #expect(result.rooms[0].entityIDs == ["climate.chauffage", "light.lampe"])
        #expect(result.entityTypes.map(\.id) == ["domain:light", "domain:climate"])
    }

    @Test("Les capteurs de pied sont retirés des lignes ordinaires")
    func footerSensorsAreExcluded() {
        let metadata = HomeAssistantMenuMetadata(
            areas: [.init(areaID: "chambre", name: "Chambre")],
            devices: [.init(deviceID: "device", areaID: "chambre")],
            entities: [
                .init(entityID: "sensor.temperature", deviceID: "device", areaID: nil),
                .init(entityID: "light.chevet", deviceID: "device", areaID: nil)
            ]
        )

        let result = AutomaticMenuCategoryBuilder.build(
            entityIDs: ["sensor.temperature", "light.chevet", "light.chevet"],
            metadata: metadata,
            excluding: ["sensor.temperature"]
        )

        #expect(result.rooms.count == 1)
        #expect(result.rooms[0].entityIDs == ["light.chevet"])
        #expect(result.entityTypes.map(\.id) == ["domain:light"])
    }

    @Test("La configuration reste rétrocompatible et normalise les capteurs")
    func configurationCompatibility() throws {
        let legacyJSON = Data("""
        {
          "localURL": "http://homeassistant.local:8123",
          "remoteURL": "",
          "connectionMode": "automatic",
          "requestTimeout": 5,
          "fallbackRefreshInterval": 60,
          "stateUpdateMode": "stateChanges",
          "stateUpdateInterval": 30,
          "showStateInMenuBar": true,
          "launchAtLogin": false,
          "allowInsecureLocalHTTP": false,
          "trustedWiFiName": ""
        }
        """.utf8)
        let legacy = try JSONDecoder().decode(AppConfiguration.self, from: legacyJSON)
        #expect(legacy.categoryViewEnabled == false)
        #expect(legacy.categoryFooterSensorEntityIDs.isEmpty)

        let configured = AppConfiguration(
            categoryViewEnabled: true,
            categoryFooterSensorEntityIDs: [
                " sensor.chambre ", "sensor.chambre", "invalide", "sensor.humidite"
            ]
        )
        #expect(configured.categoryFooterSensorEntityIDs == ["sensor.chambre", "sensor.humidite"])
    }
}
