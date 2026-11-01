import Foundation
@testable import HomeAssistantCore
import Testing

@Suite("Catégories de raccourcis")
struct ShortcutCategoryTests {
    @Test("Un ancien raccourci reste sans catégorie")
    func legacyShortcutRemainsAtRoot() throws {
        let json = #"{"entityID":"sensor.temperature","customName":"Salon"}"#
        let shortcut = try JSONDecoder().decode(EntityShortcut.self, from: Data(json.utf8))

        #expect(shortcut.categoryID == nil)
        #expect(shortcut.lightControlPreference == .automatic)
        #expect(shortcut.batteryDisplayMode == .automatic)
    }

    @Test("La catégorie et les préférences récentes survivent au stockage")
    func categoryAssignmentRoundTripsWithRecentPreferences() throws {
        let categoryID = UUID()
        let shortcut = EntityShortcut(
            entityID: "light.bureau",
            categoryID: categoryID,
            lightControlPreference: .whiteTemperatureOnly,
            batteryDisplayMode: .hidden
        )

        let data = try JSONEncoder().encode(shortcut)
        let decoded = try JSONDecoder().decode(EntityShortcut.self, from: data)

        #expect(decoded.categoryID == categoryID)
        #expect(decoded.lightControlPreference == .whiteTemperatureOnly)
        #expect(decoded.batteryDisplayMode == .hidden)
    }

    @Test("Les catégories sont ordonnées, nettoyées et dédupliquées")
    func categoriesNormalizeDeterministically() {
        let sharedID = UUID()
        let categories = [
            ShortcutCategory(id: UUID(), name: "  Étage  ", icon: "house", order: 8),
            ShortcutCategory(id: sharedID, name: "Salon", icon: "sofa", order: 2),
            ShortcutCategory(id: sharedID, name: "Doublon", icon: "folder", order: 9),
            ShortcutCategory(id: UUID(), name: "", icon: "", order: 2),
        ]

        let normalized = ShortcutCategory.normalized(categories)

        #expect(normalized.count == 3)
        #expect(normalized.map(\.order) == [0, 1, 2])
        #expect(normalized[0].id == sharedID)
        #expect(normalized[0].name == "Salon")
        #expect(normalized[1].name == "Catégorie")
        #expect(normalized[1].icon == "folder")
        #expect(normalized[2].name == "Étage")
    }

    @Test("Une référence orpheline revient à la racine")
    func orphanedCategoryReferenceIsRepaired() {
        let existing = ShortcutCategory(name: "Maison", order: 0)
        let valid = EntityShortcut(entityID: "light.salon", categoryID: existing.id)
        let orphan = EntityShortcut(entityID: "sensor.temperature", categoryID: UUID())
        let root = EntityShortcut(entityID: "switch.prise")

        let repaired = ShortcutCategory.repairingOrphanedReferences(
            in: [valid, orphan, root],
            categories: [existing]
        )

        #expect(repaired[0].categoryID == existing.id)
        #expect(repaired[1].categoryID == nil)
        #expect(repaired[2].categoryID == nil)
    }

    @Test("Le décodage d’une ancienne catégorie fournit les valeurs manquantes")
    func categoryDecodingMigratesMissingFields() throws {
        let json = #"{"name":"Pièces"}"#
        let category = try JSONDecoder().decode(ShortcutCategory.self, from: Data(json.utf8))

        #expect(category.name == "Pièces")
        #expect(category.icon == "folder")
        #expect(category.order == 0)
    }
}
