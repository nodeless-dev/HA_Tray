import Foundation

/// An optional user-created group used to organize shortcuts in the quick menu.
///
/// Categories are deliberately independent from Home Assistant areas: creating
/// one never changes the flat behavior of existing shortcuts, and shortcuts
/// whose `categoryID` is `nil` remain at the root of the menu.
public struct ShortcutCategory: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var icon: String
    public var order: Int

    public init(
        id: UUID = UUID(),
        name: String,
        icon: String = "folder",
        order: Int = 0
    ) {
        self.id = id
        self.name = Self.normalizedName(name)
        self.icon = Self.normalizedIcon(icon)
        self.order = max(order, 0)
    }

    /// Returns a deterministic, duplicate-free list and rewrites its order to
    /// contiguous values. This also repairs hand-edited or older persisted data.
    public static func normalized(_ categories: [ShortcutCategory]) -> [ShortcutCategory] {
        let sorted = categories.enumerated().sorted { left, right in
            if left.element.order != right.element.order {
                return left.element.order < right.element.order
            }
            return left.offset < right.offset
        }

        var seen = Set<UUID>()
        var result: [ShortcutCategory] = []
        result.reserveCapacity(categories.count)
        for entry in sorted where seen.insert(entry.element.id).inserted {
            var category = entry.element
            category.name = normalizedName(category.name)
            category.icon = normalizedIcon(category.icon)
            category.order = result.count
            result.append(category)
        }
        return result
    }

    /// Keeps shortcuts visible at the root when their persisted category was
    /// deleted, failed to decode, or came from a partially restored profile.
    public static func repairingOrphanedReferences(
        in shortcuts: [EntityShortcut],
        categories: [ShortcutCategory]
    ) -> [EntityShortcut] {
        let validCategoryIDs = Set(categories.map(\.id))
        return shortcuts.map { shortcut in
            guard let categoryID = shortcut.categoryID,
                  !validCategoryIDs.contains(categoryID) else { return shortcut }
            var repaired = shortcut
            repaired.categoryID = nil
            return repaired
        }
    }

    private static func normalizedName(_ name: String) -> String {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Catégorie" : value
    }

    private static func normalizedIcon(_ icon: String) -> String {
        let value = icon.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "folder" : value
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case icon
        case order
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            name: try container.decodeIfPresent(String.self, forKey: .name) ?? "Catégorie",
            icon: try container.decodeIfPresent(String.self, forKey: .icon) ?? "folder",
            order: try container.decodeIfPresent(Int.self, forKey: .order) ?? 0
        )
    }
}
