import Foundation
@testable import HomeAssistantCore
import Testing

@Suite("Régressions et migrations")
struct RegressionTests {
    @Test("Un futur mode de contrôle ne supprime pas les raccourcis")
    func unknownDisplayModeFallsBackWithoutDroppingArray() throws {
        let json = #"""
        [
          {
            "id": "00000000-0000-0000-0000-000000000001",
            "entityID": "light.salon",
            "displayMode": "toggle"
          },
          {
            "id": "00000000-0000-0000-0000-000000000002",
            "entityID": "sensor.temperature",
            "displayMode": "future_mode"
          }
        ]
        """#

        let shortcuts = try JSONDecoder().decode([EntityShortcut].self, from: Data(json.utf8))
        #expect(shortcuts.count == 2)
        #expect(shortcuts[0].displayMode == .toggle)
        #expect(shortcuts[1].displayMode == .automatic)
    }

    @Test("Un état inconnu reste commandable, un état indisponible non")
    func unknownStateCanStillReceiveCommands() {
        #expect(EntityState(entityID: "button.sonner", state: "unknown").canReceiveCommands)
        #expect(!EntityState(entityID: "button.sonner", state: "unavailable").canReceiveCommands)
    }
}
