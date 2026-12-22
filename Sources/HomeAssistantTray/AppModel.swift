import AppKit
import Foundation
import HomeAssistantCore
import Observation
import ServiceManagement
import SwiftUI

/// Lightweight, presentation-ready data kept for the entity picker.
///
/// Home Assistant states can contain very large attribute dictionaries (media
/// metadata, forecasts, maps, option lists, and so on). The picker only needs
/// four strings, so retaining complete `EntityState` values after loading the
/// catalog wastes a substantial amount of memory on larger installations.
struct EntityCatalogItem: Identifiable, Equatable, Sendable {
    let entityID: String
    let friendlyName: String
    let symbol: String
    let formattedState: String
    let domain: String
    let deviceClass: String?
    let unitOfMeasurement: String?

    var id: String { entityID }

    init(state: EntityState) {
        entityID = state.entityID
        friendlyName = state.friendlyName
        symbol = EntityPresentation.symbol(for: state)
        formattedState = EntityPresentation.formattedState(state)
        domain = state.domain
        deviceClass = state.deviceClass
        unitOfMeasurement = state.unitOfMeasurement
    }
}

private struct PreparedEntityCatalog: Sendable {
    var items: [EntityCatalogItem]
    var trackedStates: [EntityState]
}

@MainActor
@Observable
private final class TrackedEntityState {
    // A view that reads one entity should only be invalidated by that entity.
    var value: EntityState?
}

@MainActor
@Observable
final class AppModel {
    enum ConnectionStatus: Equatable {
        case unconfigured
        case connecting
        case connected(route: ActiveRoute, realtime: Bool)
        case idle(route: ActiveRoute)
        case offline
        case unauthorized

        var title: String {
            switch self {
            case .unconfigured: "À configurer"
            case .connecting: "Connexion…"
            case .connected(let route, let realtime):
                "\(route.title) · \(realtime ? "temps réel" : "actualisation périodique")"
            case .idle(let route):
                "\(route.title) · en attente d’entités"
            case .offline: "Hors ligne"
            case .unauthorized: "Jeton refusé"
            }
        }

        var isConnected: Bool {
            switch self {
            case .connected, .idle: true
            default: false
            }
        }
    }

    enum ActiveRoute: Equatable {
        case local
        case remote

        var title: String { self == .local ? "Réseau local" : "Accès distant" }
        var symbol: String { self == .local ? "house.fill" : "network" }
    }

    struct TestResult: Equatable {
        let success: Bool
        let message: String
    }

    var configuration: AppConfiguration
    private(set) var shortcuts: [EntityShortcut]
    private(set) var categories: [ShortcutCategory]
    private(set) var automaticMenuCategories: AutomaticMenuCategories = .empty
    private var entityStates: [String: TrackedEntityState] = [:]
    private(set) var allEntities: [EntityCatalogItem] = []
    private(set) var isLoadingEntityCatalog = false
    private(set) var entityCatalogError: String?
    private(set) var connectionStatus: ConnectionStatus = .unconfigured
    private(set) var activeURL: URL?
    private(set) var busyEntityIDs: Set<String> = []
    private var lastSuccessfulUpdate: Date? = nil
    var primaryShortcutID: UUID?
    var lastError: String?
    var testResult: TestResult?
    var isTestingConnection = false

    private(set) var token: String

    private let api = HomeAssistantAPI()
    private let webSocket = HomeAssistantWebSocket()
    private let networkObserver = NetworkPathObserver()
    private let wifiTrustReader = WiFiTrustReader()
    private let defaults: UserDefaults
    private let keychain: KeychainStore

    @ObservationIgnored private var connectionTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var connectionTestTask: Task<Void, Never>?
    @ObservationIgnored private var catalogFetchTask: Task<[EntityState], Error>?
    @ObservationIgnored private var catalogSortTask: Task<PreparedEntityCatalog, Never>?
    @ObservationIgnored private var catalogReleaseTask: Task<Void, Never>?
    @ObservationIgnored private var connectionTestID: UUID?
    @ObservationIgnored private var networkTask: Task<Void, Never>?
    @ObservationIgnored private var systemReconnectTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var sleepObserver: NSObjectProtocol?
    @ObservationIgnored private var isSystemSleeping = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var temporarilyExcludedEndpoints: [URL: ContinuousClock.Instant] = [:]
    @ObservationIgnored private var connectionGeneration: UInt64 = 0
    @ObservationIgnored private var pendingActions: [String: PendingAction] = [:]
    @ObservationIgnored private var queuedServiceCalls: [String: QueuedServiceCall] = [:]
    @ObservationIgnored private var catalogLoadID: UUID?
    @ObservationIgnored private var catalogEndpoint: URL?
    @ObservationIgnored private var catalogLoadedAt: ContinuousClock.Instant?
    @ObservationIgnored private var automaticMenuMetadata: HomeAssistantMenuMetadata?
    @ObservationIgnored private var automaticMenuMetadataEndpoint: URL?
    @ObservationIgnored private var automaticMenuMetadataLoadedAt: ContinuousClock.Instant?
    private var automaticAreaIDsByEntityID: [String: String] = [:]
    @ObservationIgnored private var automaticMenuMetadataTask: Task<Void, Never>?
    @ObservationIgnored private var trackedEntityIDs: Set<String> = []
    private let monotonicClock = ContinuousClock()

    private struct PendingAction {
        let id: UUID
        let task: Task<Void, Never>
    }

    private struct QueuedServiceCall {
        let call: ServiceCall
        let shortcut: EntityShortcut
    }

    private static let configurationKey = "configuration.v1"
    private static let shortcutsKey = "shortcuts.v1"
    private static let categoriesKey = "shortcutCategories.v1"
    private static let primaryShortcutKey = "primaryShortcut.v1"
    private static let menuBarStateVisibilityMigrationKey = "menuBarStateVisibilityMigration.0.5.7"
    private static let tokenAccount = "home-assistant-token"

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = .shared) {
        self.defaults = defaults
        self.keychain = keychain
        self.configuration = Self.decode(AppConfiguration.self, forKey: Self.configurationKey, defaults: defaults)
            ?? AppConfiguration()
        let loadedCategories = ShortcutCategory.normalized(
            Self.decode([ShortcutCategory].self, forKey: Self.categoriesKey, defaults: defaults) ?? []
        )
        let loadedShortcuts = Self.decode(
            [EntityShortcut].self,
            forKey: Self.shortcutsKey,
            defaults: defaults
        ) ?? []
        let repairedShortcuts = ShortcutCategory.repairingOrphanedReferences(
            in: loadedShortcuts,
            categories: loadedCategories
        )
        self.categories = loadedCategories
        self.shortcuts = repairedShortcuts
        self.primaryShortcutID = defaults.string(forKey: Self.primaryShortcutKey).flatMap(UUID.init(uuidString:))
        self.token = (try? keychain.load(account: Self.tokenAccount)) ?? ""
        rebuildTrackedEntityIDs()

        if repairedShortcuts != loadedShortcuts {
            Self.encode(repairedShortcuts, forKey: Self.shortcutsKey, defaults: defaults)
        }

        // Earlier releases defaulted this preference to icon-only, while the
        // shortcut action promised to put the entity in the menu bar. Repair
        // that mismatch once for existing profiles; later manual changes are
        // never overridden.
        if !defaults.bool(forKey: Self.menuBarStateVisibilityMigrationKey) {
            defaults.set(true, forKey: Self.menuBarStateVisibilityMigrationKey)
            if !shortcuts.isEmpty && !configuration.showStateInMenuBar {
                configuration.showStateInMenuBar = true
                Self.encode(configuration, forKey: Self.configurationKey, defaults: defaults)
            }
        }

        if token.isEmpty || !configuration.isConfigured {
            connectionStatus = .unconfigured
        }
    }

    var isConfigured: Bool {
        configuration.isConfigured && !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var primaryShortcut: EntityShortcut? {
        if let primaryShortcutID,
           let selected = shortcuts.first(where: { $0.id == primaryShortcutID }) {
            return selected
        }
        return shortcuts.first
    }

    func state(for entityID: String) -> EntityState? {
        entityStates[entityID]?.value
    }

    /// Returns only the selected footer sensors belonging to a room. Domain
    /// categories intentionally have no room footer, preventing unrelated
    /// temperatures from being repeated below “Toutes les lumières”, etc.
    func footerSensorStates(for category: AutomaticMenuCategory) -> [EntityState] {
        guard case .area(let areaID) = category.kind else { return [] }
        return configuration.categoryFooterSensorEntityIDs.compactMap { entityID in
            guard automaticAreaIDsByEntityID[entityID] == areaID else { return nil }
            return state(for: entityID)
        }
    }

    var menuBarSymbol: String {
        guard let shortcut = primaryShortcut else { return "house" }
        return EntityPresentation.symbol(for: state(for: shortcut.entityID), shortcut: shortcut)
    }

    var menuBarState: String? {
        guard configuration.showStateInMenuBar,
              let shortcut = primaryShortcut else { return nil }
        return EntityPresentation.formattedState(
            state(for: shortcut.entityID),
            decimalPlaces: shortcut.decimalPlaces
        )
    }

    var updateStatusTitle: String {
        switch configuration.stateUpdateMode {
        case .stateChanges: "À chaque changement"
        case .periodic: "Toutes les \(Int(configuration.stateUpdateInterval)) s"
        }
    }

    var lastSuccessfulUpdateTitle: String? {
        guard let lastSuccessfulUpdate else { return nil }
        return lastSuccessfulUpdate.formatted(date: .omitted, time: .standard)
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        networkTask = Task { [weak self] in
            guard let self else { return }
            for await isAvailable in networkObserver.updates() {
                if Task.isCancelled { break }
                if isAvailable {
                    self.scheduleSystemReconnect()
                } else {
                    self.systemReconnectTask?.cancel()
                    self.systemReconnectTask = nil
                    let generation = self.invalidateCurrentConnection()
                    self.activeURL = nil
                    self.connectionStatus = self.isConfigured ? .offline : .unconfigured
                    await self.webSocket.disconnect()
                    guard self.connectionGeneration == generation else { continue }
                }
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemSleeping = false
                self.scheduleSystemReconnect()
            }
        }

        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.isSystemSleeping = true
                self.systemReconnectTask?.cancel()
                self.systemReconnectTask = nil
                _ = self.invalidateCurrentConnection()
                self.activeURL = nil
                self.connectionStatus = self.isConfigured ? .offline : .unconfigured
                await self.webSocket.disconnect()
            }
        }

        scheduleSystemReconnect()
    }

    func reconnect() {
        guard !isSystemSleeping else { return }
        systemReconnectTask?.cancel()
        systemReconnectTask = nil
        let generation = invalidateCurrentConnection()
        temporarilyExcludedEndpoints.removeAll()
        activeURL = nil
        if isConfigured { connectionStatus = .connecting }

        guard isConfigured else {
            connectionStatus = .unconfigured
            activeURL = nil
            connectionTask = Task { [weak self] in
                guard let self, self.connectionGeneration == generation else { return }
                await self.webSocket.disconnect()
            }
            return
        }

        let configuration = configuration
        let token = token
        let entityIDs = trackedEntityIDs.sorted()
        if !configuration.categoryViewEnabled {
            automaticMenuCategories = .empty
        }
        connectionTask = Task { [weak self] in
            guard let self else { return }
            await self.webSocket.disconnect()
            guard self.connectionGeneration == generation else { return }
            await self.connectionLoop(
                generation: generation,
                configuration: configuration,
                token: token,
                entityIDs: entityIDs
            )
        }
    }

    func refresh() {
        guard !trackedEntityIDs.isEmpty else {
            reconnect()
            return
        }
        guard let activeURL else {
            reconnect()
            return
        }

        refreshTask?.cancel()
        let generation = connectionGeneration
        let token = token
        let timeout = configuration.requestTimeout
        refreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.refreshTrackedStates(
                    from: activeURL,
                    token: token,
                    timeout: timeout,
                    generation: generation,
                    entityIDs: self.trackedEntityIDs.sorted()
                )
                guard self.connectionGeneration == generation else { return }
                guard self.activeURL == activeURL else { return }
                self.lastError = nil
            } catch is CancellationError {
                return
            } catch {
                guard self.connectionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                self.reconnect()
            }
        }
    }

    func loadEntityCatalog(force: Bool = false) async {
        catalogReleaseTask?.cancel()
        catalogReleaseTask = nil
        guard let endpoint = activeURL, connectionStatus.isConnected else {
            entityCatalogError = "Connectez Home Assistant pour charger les entités."
            return
        }
        if !force,
           catalogEndpoint == endpoint,
           let catalogLoadedAt,
           catalogLoadedAt.duration(to: monotonicClock.now) < .seconds(300) {
            entityCatalogError = nil
            return
        }

        let loadID = UUID()
        cancelEntityCatalogWork()
        catalogLoadID = loadID
        isLoadingEntityCatalog = true
        entityCatalogError = nil
        defer {
            if catalogLoadID == loadID {
                catalogLoadID = nil
                catalogFetchTask = nil
                catalogSortTask = nil
                isLoadingEntityCatalog = false
            }
        }

        let generation = connectionGeneration
        do {
            let fetchTask = Task { [api, token, timeout = configuration.requestTimeout] in
                try await api.fetchStates(baseURL: endpoint, token: token, timeout: timeout)
            }
            catalogFetchTask = fetchTask
            let fetched = try await withTaskCancellationHandler {
                try await fetchTask.value
            } onCancel: {
                fetchTask.cancel()
            }
            try Task.checkCancellation()
            guard catalogLoadID == loadID,
                  connectionGeneration == generation,
                  activeURL == endpoint else { return }

            let trackedEntityIDs = trackedEntityIDs
            let sortTask = Task.detached(priority: .utility) {
                var items: [EntityCatalogItem] = []
                var trackedStates: [EntityState] = []
                items.reserveCapacity(fetched.count)
                trackedStates.reserveCapacity(min(trackedEntityIDs.count, fetched.count))

                for state in fetched {
                    if Task.isCancelled {
                        return PreparedEntityCatalog(items: [], trackedStates: [])
                    }
                    items.append(EntityCatalogItem(state: state))
                    if trackedEntityIDs.contains(state.entityID) {
                        trackedStates.append(state)
                    }
                }

                items.sort { lhs, rhs in
                    let nameOrder = lhs.friendlyName.localizedStandardCompare(rhs.friendlyName)
                    if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                    return lhs.entityID.localizedStandardCompare(rhs.entityID) == .orderedAscending
                }
                return PreparedEntityCatalog(items: items, trackedStates: trackedStates)
            }
            catalogSortTask = sortTask
            let prepared = await withTaskCancellationHandler {
                await sortTask.value
            } onCancel: {
                sortTask.cancel()
            }
            try Task.checkCancellation()
            guard catalogLoadID == loadID,
                  connectionGeneration == generation,
                  activeURL == endpoint else { return }
            if prepared.items != allEntities { allEntities = prepared.items }
            catalogEndpoint = endpoint
            catalogLoadedAt = monotonicClock.now

            let receivedTrackedIDs = Set(prepared.trackedStates.lazy.map(\.entityID))
            let missingIDs = trackedEntityIDs.subtracting(receivedTrackedIDs)
            if !receive(prepared.trackedStates, removing: missingIDs) {
                markSuccessfulUpdate()
            }
        } catch is CancellationError {
            return
        } catch {
            guard catalogLoadID == loadID,
                  connectionGeneration == generation,
                  activeURL == endpoint else { return }
            entityCatalogError = error.localizedDescription
            if let homeAssistantError = error as? HomeAssistantError {
                switch homeAssistantError {
                case .transport, .unauthorized, .invalidResponse:
                    lastError = homeAssistantError.localizedDescription
                    reconnect()
                case .server, .invalidURL, .malformedData, .websocket:
                    break
                }
            }
        }
    }

    /// Keeps the compact picker cache warm while the add sheet is visible.
    func beginUsingEntityCatalog() {
        catalogReleaseTask?.cancel()
        catalogReleaseTask = nil
    }

    /// Releases even the compact cache after a warm period. Reopening the
    /// picker shortly after dismissal remains instant, while a long-running
    /// menu-bar session eventually returns all catalog memory to the system.
    func endUsingEntityCatalog() {
        cancelEntityCatalogWork()
        catalogReleaseTask?.cancel()
        catalogReleaseTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(30), tolerance: .seconds(3))
            } catch {
                return
            }
            guard let self, !self.isLoadingEntityCatalog else { return }
            self.allEntities.removeAll(keepingCapacity: false)
            self.catalogEndpoint = nil
            self.catalogLoadedAt = nil
            self.catalogReleaseTask = nil
        }
    }

    @discardableResult
    func applyConfiguration(_ newConfiguration: AppConfiguration, token newToken: String) -> Bool {
        cancelConnectionTest()
        let cleanedToken = newToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousLaunchAtLogin = configuration.launchAtLogin
        let tokenChanged = cleanedToken != token
        let shouldInvalidateCatalog = tokenChanged
            || !newConfiguration.hasSameConnectionSettings(as: configuration)
        do {
            if tokenChanged {
                if cleanedToken.isEmpty {
                    try keychain.delete(account: Self.tokenAccount)
                } else {
                    try keychain.save(cleanedToken, account: Self.tokenAccount)
                }
            }
            token = cleanedToken
            configuration = newConfiguration
            rebuildTrackedEntityIDs()
            if shouldInvalidateCatalog {
                for entry in entityStates.values where entry.value != nil { entry.value = nil }
                lastSuccessfulUpdate = nil
                catalogReleaseTask?.cancel()
                catalogReleaseTask = nil
                cancelEntityCatalogWork()
                entityCatalogError = nil
                allEntities = []
                catalogEndpoint = nil
                catalogLoadedAt = nil
                invalidateAutomaticMenuMetadata()
            }
            persistConfiguration()
            lastError = nil
            if newConfiguration.launchAtLogin != previousLaunchAtLogin,
               !applyLaunchAtLoginRegistration(newConfiguration.launchAtLogin) {
                configuration.launchAtLogin = previousLaunchAtLogin
                persistConfiguration()
            }
            reconnect()
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func testConnection(configuration testConfiguration: AppConfiguration, token testToken: String) {
        cancelConnectionTest()
        let testID = UUID()
        connectionTestID = testID
        isTestingConnection = true
        testResult = nil

        connectionTestTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.connectionTestID == testID {
                    self.connectionTestID = nil
                    self.connectionTestTask = nil
                    self.isTestingConnection = false
                }
            }
            let result = await self.resolveEndpoint(
                configuration: testConfiguration,
                token: testToken.trimmingCharacters(in: .whitespacesAndNewlines),
                useExclusions: false
            )
            guard !Task.isCancelled, self.connectionTestID == testID else { return }
            switch result {
            case .success(let resolved):
                self.testResult = TestResult(
                    success: true,
                    message: "Connexion réussie via \(resolved.route.title.lowercased())."
                )
            case .failure(let error):
                self.testResult = TestResult(success: false, message: error.localizedDescription)
            }
        }
    }

    func cancelConnectionTest() {
        connectionTestTask?.cancel()
        connectionTestTask = nil
        connectionTestID = nil
        isTestingConnection = false
        testResult = nil
    }

    func captureCurrentWiFi() async -> String? {
        await wifiTrustReader.currentSSID(requestPermission: true)
    }

    @discardableResult
    func addShortcut(entityID: String) -> UUID? {
        let cleaned = entityID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard EntityShortcut.isValidEntityID(cleaned),
              !shortcuts.contains(where: { $0.entityID == cleaned }) else { return nil }
        let shortcut = EntityShortcut(entityID: cleaned)
        shortcuts.append(shortcut)
        rebuildTrackedEntityIDs()
        rebuildAutomaticMenuCategories()
        persistShortcuts()
        reconnect()
        return shortcut.id
    }

    func updateShortcut(_ shortcut: EntityShortcut) {
        guard let index = shortcuts.firstIndex(where: { $0.id == shortcut.id }) else { return }
        let previous = shortcuts[index]
        var updatedShortcut = shortcut
        if let categoryID = updatedShortcut.categoryID,
           !categories.contains(where: { $0.id == categoryID }) {
            updatedShortcut.categoryID = nil
        }
        guard previous != updatedShortcut else { return }
        shortcuts[index] = updatedShortcut
        if previous.entityID != updatedShortcut.entityID {
            rebuildTrackedEntityIDs()
            rebuildAutomaticMenuCategories()
            persistShortcuts()
            reconnect()
            return
        }
        rebuildAutomaticMenuCategories()
        persistShortcuts()
    }

    func moveShortcuts(from source: IndexSet, to destination: Int) {
        shortcuts.move(fromOffsets: source, toOffset: destination)
        persistShortcuts()
    }

    @discardableResult
    func removeShortcut(id: UUID) -> Bool {
        guard let index = shortcuts.firstIndex(where: { $0.id == id }) else { return false }
        shortcuts.remove(at: index)
        rebuildTrackedEntityIDs()
        rebuildAutomaticMenuCategories()
        if primaryShortcutID == id {
            setPrimaryShortcut(nil)
        }
        persistShortcuts()
        reconnect()
        return true
    }

    func moveShortcut(id: UUID, direction: Int) {
        guard let index = shortcuts.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + direction
        guard shortcuts.indices.contains(destination) else { return }
        shortcuts.swapAt(index, destination)
        persistShortcuts()
    }

    // MARK: - Shortcut categories

    /// Creates the first category only after an explicit user action. Existing
    /// profiles therefore retain the exact flat menu they had before categories
    /// were introduced.
    @discardableResult
    func addCategory(name: String = "", icon: String = "folder") -> UUID {
        let requestedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let category = ShortcutCategory(
            name: requestedName.isEmpty ? nextCategoryName() : requestedName,
            icon: icon,
            order: categories.count
        )
        categories.append(category)
        normalizeCategoryOrder()
        persistCategories()
        return category.id
    }

    @discardableResult
    func updateCategory(_ category: ShortcutCategory) -> Bool {
        guard let index = categories.firstIndex(where: { $0.id == category.id }) else {
            return false
        }
        let updated = ShortcutCategory(
            id: category.id,
            name: category.name,
            icon: category.icon,
            order: categories[index].order
        )
        guard categories[index] != updated else { return false }
        categories[index] = updated
        normalizeCategoryOrder()
        persistCategories()
        return true
    }

    func renameCategory(id: UUID, name: String) {
        guard var category = categories.first(where: { $0.id == id }) else { return }
        category.name = name
        _ = updateCategory(category)
    }

    func updateCategoryIcon(id: UUID, icon: String) {
        guard var category = categories.first(where: { $0.id == id }) else { return }
        category.icon = icon
        _ = updateCategory(category)
    }

    @discardableResult
    func removeCategory(id: UUID) -> Bool {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return false }
        categories.remove(at: index)
        normalizeCategoryOrder()

        var shortcutsChanged = false
        for shortcutIndex in shortcuts.indices where shortcuts[shortcutIndex].categoryID == id {
            shortcuts[shortcutIndex].categoryID = nil
            shortcutsChanged = true
        }

        persistCategories()
        if shortcutsChanged { persistShortcuts() }
        return true
    }

    func moveCategories(from source: IndexSet, to destination: Int) {
        categories.move(fromOffsets: source, toOffset: destination)
        normalizeCategoryOrder()
        persistCategories()
    }

    func moveCategory(id: UUID, direction: Int) {
        guard let index = categories.firstIndex(where: { $0.id == id }) else { return }
        let destination = index + direction
        guard categories.indices.contains(destination) else { return }
        categories.swapAt(index, destination)
        normalizeCategoryOrder()
        persistCategories()
    }

    @discardableResult
    func assignShortcut(id: UUID, toCategory categoryID: UUID?) -> Bool {
        guard categoryID == nil || categories.contains(where: { $0.id == categoryID }),
              let index = shortcuts.firstIndex(where: { $0.id == id }),
              shortcuts[index].categoryID != categoryID else { return false }
        shortcuts[index].categoryID = categoryID
        persistShortcuts()
        return true
    }

    private func normalizeCategoryOrder() {
        // Mutations already place items in their intended visual order. Sorting
        // again by the previous persisted value would undo a drag or arrow move.
        for index in categories.indices {
            categories[index].order = index
        }
    }

    private func nextCategoryName() -> String {
        let existingNames = Set(categories.map { $0.name.localizedLowercase })
        let base = "Nouvelle catégorie"
        guard existingNames.contains(base.localizedLowercase) else { return base }
        var suffix = 2
        while existingNames.contains("\(base) \(suffix)".localizedLowercase) {
            suffix += 1
        }
        return "\(base) \(suffix)"
    }

    func setPrimaryShortcut(_ id: UUID?) {
        guard primaryShortcutID != id else { return }
        primaryShortcutID = id
        if let id {
            defaults.set(id.uuidString, forKey: Self.primaryShortcutKey)
        } else {
            defaults.removeObject(forKey: Self.primaryShortcutKey)
        }
    }

    /// Makes the shortcut the visible menu-bar entity and opts into its state
    /// text. Keeping this separate from `setPrimaryShortcut` lets the General
    /// settings picker change the primary entity without overriding a later,
    /// explicit "icon only" preference.
    func showShortcutInMenuBar(_ id: UUID) {
        setPrimaryShortcut(id)
        updateInterfacePreference(\.showStateInMenuBar, value: true)
    }

    func updateInterfacePreference(
        _ keyPath: WritableKeyPath<AppConfiguration, Bool>,
        value: Bool
    ) {
        guard configuration[keyPath: keyPath] != value else { return }
        configuration[keyPath: keyPath] = value
        persistConfiguration()
    }

    func updateCategoryViewEnabled(_ enabled: Bool) {
        guard configuration.categoryViewEnabled != enabled else { return }
        configuration.categoryViewEnabled = enabled
        rebuildTrackedEntityIDs()
        if enabled {
            rebuildAutomaticMenuCategories()
        } else {
            invalidateAutomaticMenuMetadata()
        }
        persistConfiguration()
        reconnect()
    }

    func updateCategoryFooterSensorEntityIDs(_ entityIDs: [String]) {
        let normalized = AppConfiguration.normalizedEntityIDs(entityIDs)
        guard configuration.categoryFooterSensorEntityIDs != normalized else { return }
        configuration.categoryFooterSensorEntityIDs = normalized
        let trackingChanged = rebuildTrackedEntityIDs()
        rebuildAutomaticMenuCategories()
        persistConfiguration()
        if trackingChanged { reconnect() }
    }

    func updateEnergyWidget(_ widget: EnergyWidgetConfiguration) {
        guard configuration.energyWidget != widget else { return }
        configuration.energyWidget = widget
        let trackingChanged = rebuildTrackedEntityIDs()
        persistConfiguration()
        if trackingChanged { reconnect() }
    }

    func updateFallbackRefreshInterval(_ value: Double) {
        let normalizedValue = min(max(value, 30), 3_600)
        guard configuration.fallbackRefreshInterval != normalizedValue else { return }
        configuration.fallbackRefreshInterval = normalizedValue
        persistConfiguration()
        reconnect()
    }

    func updateLaunchAtLoginPreference(_ enabled: Bool) {
        guard configuration.launchAtLogin != enabled else { return }
        guard applyLaunchAtLoginRegistration(enabled) else { return }
        configuration.launchAtLogin = enabled
        persistConfiguration()
    }

    func updateStateRefresh(mode: StateUpdateMode, interval: Double) {
        let normalizedInterval = min(max(interval, 5), 3_600)
        guard configuration.stateUpdateMode != mode
                || configuration.stateUpdateInterval != normalizedInterval else { return }
        configuration.stateUpdateMode = mode
        configuration.stateUpdateInterval = normalizedInterval
        persistConfiguration()
        reconnect()
    }

    func performAction(for shortcut: EntityShortcut, desiredState: Bool? = nil) {
        guard let entity = state(for: shortcut.entityID),
              let call = EntityPresentation.action(
                for: desiredState,
                state: entity,
                shortcut: shortcut
              ) else { return }
        performServiceCall(call, for: shortcut)
    }

    func performServiceCall(_ call: ServiceCall, for shortcut: EntityShortcut) {
        guard let entity = state(for: shortcut.entityID),
              let activeURL,
              connectionStatus.isConnected,
              entity.canReceiveCommands else { return }

        // Sliders can produce several values while the previous request is
        // still in flight. Keep only the newest one instead of dropping it or
        // flooding Home Assistant with every intermediate value.
        if busyEntityIDs.contains(entity.entityID) {
            queuedServiceCalls[entity.entityID] = QueuedServiceCall(
                call: call,
                shortcut: shortcut
            )
            return
        }

        let generation = connectionGeneration
        let token = token
        let timeout = configuration.requestTimeout
        let actionID = UUID()
        let stateBeforeAction = entity
        busyEntityIDs.insert(entity.entityID)
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.pendingActions[entity.entityID]?.id == actionID {
                    self.pendingActions[entity.entityID] = nil
                    self.busyEntityIDs.remove(entity.entityID)
                    if let queued = self.queuedServiceCalls.removeValue(forKey: entity.entityID) {
                        // Chain synchronously on the main actor. Yielding here
                        // would let a newer user command overtake this queued
                        // value, then be overwritten by the older one.
                        self.performServiceCall(queued.call, for: queued.shortcut)
                    }
                }
            }
            do {
                let changed = try await self.api.callService(
                    call,
                    baseURL: activeURL,
                    token: token,
                    timeout: timeout
                )
                try Task.checkCancellation()
                guard self.connectionGeneration == generation,
                      self.activeURL == activeURL else { return }
                self.receive(changed)
                if changed.isEmpty {
                    try await Task.sleep(for: .milliseconds(250))
                    if self.state(for: entity.entityID) == stateBeforeAction {
                        let refreshed = try await self.api.fetchState(
                            entityID: entity.entityID,
                            baseURL: activeURL,
                            token: token,
                            timeout: timeout
                        )
                        try Task.checkCancellation()
                        guard self.connectionGeneration == generation,
                              self.activeURL == activeURL else { return }
                        self.receive(refreshed)
                    }
                }
                if !shortcut.hasCustomService, call.stateConfirmation(in: stateBeforeAction) != nil {
                    let clock = ContinuousClock()
                    let deadline = clock.now + .seconds(5)
                    // shortcut: wait up to five seconds for cloud state, revisit if integrations routinely take longer.
                    while clock.now < deadline,
                          self.queuedServiceCalls[entity.entityID] == nil,
                          let state = self.state(for: entity.entityID), state.canReceiveCommands,
                          call.stateConfirmation(in: state) == false {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
                self.lastError = nil
            } catch is CancellationError {
                return
            } catch let error as HomeAssistantError {
                guard self.connectionGeneration == generation else { return }
                self.lastError = error.localizedDescription
                switch error {
                case .transport, .unauthorized, .invalidResponse:
                    self.reconnect()
                case .server, .invalidURL, .malformedData, .websocket:
                    break
                }
            } catch {
                guard self.connectionGeneration == generation else { return }
                self.lastError = error.localizedDescription
            }
        }
        pendingActions[entity.entityID] = PendingAction(id: actionID, task: task)
    }

    func quit() {
        if let settingsWindow = NSApplication.shared.windows.first(where: {
            $0.identifier?.rawValue == "HA_Tray_Settings" && $0.isVisible
        }) {
            settingsWindow.performClose(nil)
            guard !settingsWindow.isVisible else { return }
        }
        cancelConnectionTest()
        NSApplication.shared.terminate(nil)
    }

    private func scheduleSystemReconnect() {
        guard !isSystemSleeping else { return }
        systemReconnectTask?.cancel()
        systemReconnectTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, !self.isSystemSleeping else { return }
            self.systemReconnectTask = nil
            self.reconnect()
        }
    }

    private func connectionLoop(
        generation: UInt64,
        configuration: AppConfiguration,
        token: String,
        entityIDs: [String]
    ) async {
        var retryDelay = 1.0

        while !Task.isCancelled, connectionGeneration == generation {
            connectionStatus = .connecting
            let resolution = await resolveEndpoint(configuration: configuration, token: token)
            guard !Task.isCancelled, connectionGeneration == generation else { return }

            switch resolution {
            case .failure(let error):
                activeURL = nil
                if error == .unauthorized {
                    connectionStatus = .unauthorized
                    lastError = error.localizedDescription
                    return
                }
                connectionStatus = .offline
                lastError = error.localizedDescription
                do { try await Task.sleep(for: .seconds(retryDelay)) } catch { return }
                guard connectionGeneration == generation else { return }
                retryDelay = min(retryDelay * 2, 60)

            case .success(let resolved):
                activeURL = resolved.url
                do {
                    guard connectionGeneration == generation else { return }
                    scheduleAutomaticMenuMetadataRefresh(
                        endpoint: resolved.url,
                        configuration: configuration,
                        token: token,
                        generation: generation
                    )
                    lastError = nil
                    retryDelay = 1
                    if entityIDs.isEmpty {
                        connectionStatus = .idle(route: resolved.route)
                        try await idleConnectionLoop(
                            endpoint: resolved,
                            configuration: configuration,
                            token: token,
                            generation: generation
                        )
                        continue
                    }
                    switch configuration.stateUpdateMode {
                    case .stateChanges:
                        try await streamLoop(
                            endpoint: resolved,
                            configuration: configuration,
                            token: token,
                            entityIDs: entityIDs,
                            generation: generation
                        )
                    case .periodic:
                        try await refreshTrackedStates(
                            from: resolved.url,
                            token: token,
                            timeout: configuration.requestTimeout,
                            generation: generation,
                            entityIDs: entityIDs
                        )
                        try await periodicLoop(
                            endpoint: resolved,
                            configuration: configuration,
                            token: token,
                            entityIDs: entityIDs,
                            generation: generation
                        )
                    }
                } catch is CancellationError {
                    return
                } catch let error as HomeAssistantError where error == .unauthorized {
                    guard connectionGeneration == generation else { return }
                    activeURL = nil
                    connectionStatus = .unauthorized
                    lastError = error.localizedDescription
                    return
                } catch {
                    guard connectionGeneration == generation else { return }
                    activeURL = nil
                    temporarilyExcludedEndpoints[resolved.url] = monotonicClock.now.advanced(by: .seconds(30))
                    connectionStatus = .offline
                    lastError = error.localizedDescription
                    do { try await Task.sleep(for: .seconds(retryDelay)) } catch { return }
                    guard connectionGeneration == generation else { return }
                    retryDelay = min(retryDelay * 2, 60)
                }
            }
        }
    }

    private func streamLoop(
        endpoint: ResolvedEndpoint,
        configuration: AppConfiguration,
        token: String,
        entityIDs: [String],
        generation: UInt64
    ) async throws {
        var reconnectDelay = 2.0
        let clock = ContinuousClock()

        while !Task.isCancelled, connectionGeneration == generation {
            var sessionConnectedAt: ContinuousClock.Instant?
            var lastResyncSequence: UInt64 = 0
            do {
                let stream = await webSocket.connect(
                    baseURL: endpoint.url,
                    token: token,
                    entityIDs: entityIDs,
                    handshakeTimeout: configuration.requestTimeout
                )
                for try await event in stream {
                    try Task.checkCancellation()
                    guard connectionGeneration == generation else { throw CancellationError() }
                    switch event {
                    case .connected:
                        sessionConnectedAt = clock.now
                        connectionStatus = .connected(route: endpoint.route, realtime: true)
                        try await refreshTrackedStates(
                            from: endpoint.url,
                            token: token,
                            timeout: configuration.requestTimeout,
                            generation: generation,
                            entityIDs: entityIDs
                        )
                        lastError = nil
                    case .stateChanged(let state):
                        receive(state)
                    case .stateRemoved(let entityID):
                        if removeState(for: entityID) { markSuccessfulUpdate() }
                    case .resyncRequired(let sequence):
                        guard sequence > lastResyncSequence else { break }
                        // One snapshot covers all overflows observed before it starts;
                        // later overflows still need their own snapshot.
                        let latestSequence = await webSocket.latestOverflowSequence()
                        guard connectionGeneration == generation else { throw CancellationError() }
                        lastResyncSequence = max(sequence, latestSequence)
                        if sessionConnectedAt == nil { sessionConnectedAt = clock.now }
                        connectionStatus = .connected(route: endpoint.route, realtime: true)
                        try await refreshTrackedStates(
                            from: endpoint.url,
                            token: token,
                            timeout: configuration.requestTimeout,
                            generation: generation,
                            entityIDs: entityIDs
                        )
                        lastError = nil
                    case .message:
                        break
                    }
                }
                throw HomeAssistantError.websocket("connexion fermée")
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as HomeAssistantError where error == .unauthorized {
                throw error
            } catch {
                guard connectionGeneration == generation else { throw CancellationError() }
                if let sessionConnectedAt,
                   sessionConnectedAt.duration(to: clock.now) >= .seconds(30) {
                    reconnectDelay = 2
                }
                connectionStatus = .connected(route: endpoint.route, realtime: false)
                do { try await Task.sleep(for: .seconds(reconnectDelay)) } catch { throw CancellationError() }
                if sessionConnectedAt == nil {
                    try await refreshTrackedStates(
                        from: endpoint.url,
                        token: token,
                        timeout: configuration.requestTimeout,
                        generation: generation,
                        entityIDs: entityIDs
                    )
                }
                reconnectDelay = min(reconnectDelay * 2, configuration.fallbackRefreshInterval)
            }
        }
        throw CancellationError()
    }

    private func periodicLoop(
        endpoint: ResolvedEndpoint,
        configuration: AppConfiguration,
        token: String,
        entityIDs: [String],
        generation: UInt64
    ) async throws {
        connectionStatus = .connected(route: endpoint.route, realtime: false)
        while !Task.isCancelled, connectionGeneration == generation {
            do {
                try await Task.sleep(
                    for: .seconds(configuration.stateUpdateInterval),
                    tolerance: .seconds(configuration.stateUpdateInterval / 10)
                )
            } catch {
                throw CancellationError()
            }
            try Task.checkCancellation()
            guard connectionGeneration == generation else { throw CancellationError() }

            try await refreshTrackedStates(
                from: endpoint.url,
                token: token,
                timeout: configuration.requestTimeout,
                generation: generation,
                entityIDs: entityIDs
            )
        }
        throw CancellationError()
    }

    private func fetchSelectedStates(
        entityIDs: [String],
        endpoint: URL,
        token: String,
        timeout: TimeInterval
    ) async throws -> [EntityState] {
        try await withThrowingTaskGroup(of: EntityState?.self) { group in
            var iterator = entityIDs.makeIterator()
            for _ in 0..<min(entityIDs.count, 4) {
                guard let entityID = iterator.next() else { break }
                group.addTask { [api] in
                    do {
                        return try await api.fetchState(
                            entityID: entityID,
                            baseURL: endpoint,
                            token: token,
                            timeout: timeout
                        )
                    } catch HomeAssistantError.server(let statusCode, _) where statusCode == 404 {
                        return nil
                    }
                }
            }
            var result: [EntityState] = []
            result.reserveCapacity(entityIDs.count)
            while let state = try await group.next() {
                if let state { result.append(state) }
                guard let entityID = iterator.next() else { continue }
                group.addTask { [api] in
                    do {
                        return try await api.fetchState(
                            entityID: entityID,
                            baseURL: endpoint,
                            token: token,
                            timeout: timeout
                        )
                    } catch HomeAssistantError.server(let statusCode, _) where statusCode == 404 {
                        return nil
                    }
                }
            }
            return result
        }
    }

    private func refreshTrackedStates(
        from endpoint: URL,
        token: String,
        timeout: TimeInterval,
        generation: UInt64,
        entityIDs: [String]
    ) async throws {
        guard !entityIDs.isEmpty else { return }
        let fetched = try await fetchSelectedStates(
            entityIDs: entityIDs,
            endpoint: endpoint,
            token: token,
            timeout: timeout
        )
        try Task.checkCancellation()
        guard connectionGeneration == generation,
              activeURL == endpoint else { throw CancellationError() }
        let fetchedIDs = Set(fetched.map(\.entityID))
        let missingIDs = Set(entityIDs).subtracting(fetchedIDs)
        if !receive(fetched, removing: missingIDs) {
            markSuccessfulUpdate()
        }
    }

    private func idleConnectionLoop(
        endpoint: ResolvedEndpoint,
        configuration: AppConfiguration,
        token: String,
        generation: UInt64
    ) async throws {
        while !Task.isCancelled, connectionGeneration == generation {
            do {
                // With no shortcut there is no useful event stream. A very low
                // frequency probe keeps the displayed route honest and still
                // allows automatic local/remote failover without heartbeats.
                try await Task.sleep(for: .seconds(900), tolerance: .seconds(60))
            } catch {
                throw CancellationError()
            }
            try Task.checkCancellation()
            guard connectionGeneration == generation else { throw CancellationError() }
            let probe = await api.probe(
                baseURL: endpoint.url,
                token: token,
                timeout: min(configuration.requestTimeout, 5)
            )
            try Task.checkCancellation()
            guard connectionGeneration == generation else { throw CancellationError() }
            switch probe {
            case .available:
                connectionStatus = .idle(route: endpoint.route)
                lastError = nil
            case .unauthorized:
                throw HomeAssistantError.unauthorized
            case .unavailable(let message):
                throw HomeAssistantError.transport(message)
            }
        }
        throw CancellationError()
    }

    private func receive(_ state: EntityState) {
        if store(state) { markSuccessfulUpdate() }
    }

    private func store(_ state: EntityState) -> Bool {
        guard let entry = entityStates[state.entityID] else { return false }
        if let existing = entry.value {
            if let existingDate = existing.lastUpdated,
               let incomingDate = state.lastUpdated,
               existingDate > incomingDate {
                return false
            }
            if existing == state { return false }
        }
        entry.value = state
        return true
    }

    private func removeState(for entityID: String) -> Bool {
        guard let entry = entityStates[entityID], entry.value != nil else { return false }
        entry.value = nil
        return true
    }

    @discardableResult
    private func receive(
        _ incoming: [EntityState],
        removing entityIDsToRemove: Set<String> = []
    ) -> Bool {
        var didChange = false
        for entityID in entityIDsToRemove {
            if removeState(for: entityID) { didChange = true }
        }
        for state in incoming {
            if store(state) { didChange = true }
        }
        if didChange { markSuccessfulUpdate() }
        return didChange
    }

    /// The exact state remains real time, but the diagnostic timestamp does
    /// not need to invalidate every SwiftUI hierarchy for every burst event.
    /// Five seconds is below the smallest periodic refresh interval and keeps
    /// the Settings value perceptually current while avoiding duplicate work.
    private func markSuccessfulUpdate() {
        let now = Date()
        if let lastSuccessfulUpdate,
           now.timeIntervalSince(lastSuccessfulUpdate) < 5 {
            return
        }
        lastSuccessfulUpdate = now
    }

    private struct ResolvedEndpoint {
        let url: URL
        let route: ActiveRoute
    }

    private func resolveEndpoint(
        configuration: AppConfiguration,
        token: String,
        useExclusions: Bool = true
    ) async -> Result<ResolvedEndpoint, HomeAssistantError> {
        guard configuration.isConfigured, !token.isEmpty else {
            return .failure(.invalidURL)
        }

        var sawUnauthorized = false
        var sawUnavailable = false
        let now = monotonicClock.now
        for candidate in configuration.candidateURLs {
            if Task.isCancelled { return .failure(.transport("connexion annulée")) }
            if useExclusions,
               let excludedUntil = temporarilyExcludedEndpoints[candidate],
               excludedUntil > now {
                sawUnavailable = true
                continue
            }
            if useExclusions { temporarilyExcludedEndpoints[candidate] = nil }
            let isLocal = candidate == configuration.allowedLocalURL
            if isLocal, candidate.scheme == "http" {
                let expectedWiFi = configuration.trustedWiFiName
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let currentWiFi = await wifiTrustReader.currentSSID(requestPermission: false)
                guard !expectedWiFi.isEmpty, currentWiFi == expectedWiFi else { continue }
            }
            let timeout = isLocal && configuration.connectionMode == .automatic
                ? min(configuration.requestTimeout, 2)
                : configuration.requestTimeout
            let probe = await api.probe(baseURL: candidate, token: token, timeout: timeout)
            if Task.isCancelled { return .failure(.transport("connexion annulée")) }
            switch probe {
            case .available:
                return .success(ResolvedEndpoint(url: candidate, route: isLocal ? .local : .remote))
            case .unauthorized:
                sawUnauthorized = true
            case .unavailable:
                sawUnavailable = true
                continue
            }
        }

        return sawUnauthorized && !sawUnavailable
            ? .failure(.unauthorized)
            : .failure(.transport("aucune adresse configurée n’est joignable"))
    }

    @discardableResult
    private func rebuildTrackedEntityIDs() -> Bool {
        var ids = Set(shortcuts.map(\.entityID)).union(configuration.energyWidget.activeEntityIDs)
        if configuration.categoryViewEnabled {
            ids.formUnion(configuration.categoryFooterSensorEntityIDs)
        }
        guard ids != trackedEntityIDs else { return false }
        var entries = entityStates
        for id in trackedEntityIDs.subtracting(ids) { entries[id] = nil }
        for id in ids.subtracting(trackedEntityIDs) { entries[id] = TrackedEntityState() }
        trackedEntityIDs = ids
        entityStates = entries
        return true
    }

    private func rebuildAutomaticMenuCategories() {
        guard configuration.categoryViewEnabled,
              let metadata = automaticMenuMetadata else {
            automaticMenuCategories = .empty
            return
        }
        automaticMenuCategories = AutomaticMenuCategoryBuilder.build(
            entityIDs: shortcuts.map(\.entityID),
            metadata: metadata,
            excluding: Set(configuration.categoryFooterSensorEntityIDs)
        )
    }

    private func scheduleAutomaticMenuMetadataRefresh(
        endpoint: URL,
        configuration: AppConfiguration,
        token: String,
        generation: UInt64
    ) {
        guard configuration.categoryViewEnabled else {
            automaticMenuCategories = .empty
            return
        }
        if automaticMenuMetadataEndpoint == endpoint,
           let loadedAt = automaticMenuMetadataLoadedAt,
           loadedAt.duration(to: monotonicClock.now) < .seconds(1_800),
           automaticMenuMetadata != nil {
            rebuildAutomaticMenuCategories()
            return
        }

        automaticMenuMetadataTask?.cancel()
        automaticMenuMetadataTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.refreshAutomaticMenuMetadataIfNeeded(
                endpoint: endpoint,
                configuration: configuration,
                token: token,
                generation: generation
            )
            if self.connectionGeneration == generation {
                self.automaticMenuMetadataTask = nil
            }
        }
    }

    private func refreshAutomaticMenuMetadataIfNeeded(
        endpoint: URL,
        configuration: AppConfiguration,
        token: String,
        generation: UInt64
    ) async {
        guard configuration.categoryViewEnabled else {
            automaticMenuCategories = .empty
            return
        }

        if automaticMenuMetadataEndpoint == endpoint,
           let loadedAt = automaticMenuMetadataLoadedAt,
           loadedAt.duration(to: monotonicClock.now) < .seconds(1_800),
           automaticMenuMetadata != nil {
            rebuildAutomaticMenuCategories()
            return
        }

        do {
            let metadata = try await webSocket.fetchMenuMetadata(
                baseURL: endpoint,
                token: token,
                handshakeTimeout: configuration.requestTimeout
            )
            guard !Task.isCancelled,
                  connectionGeneration == generation,
                  activeURL == endpoint else { return }
            automaticMenuMetadata = metadata
            automaticMenuMetadataEndpoint = endpoint
            automaticMenuMetadataLoadedAt = monotonicClock.now
            automaticAreaIDsByEntityID = Self.areaIDsByEntityID(metadata)
            rebuildAutomaticMenuCategories()
        } catch {
            guard connectionGeneration == generation else { return }
            // Registry access is optional. Keep the ordinary flat menu fully
            // usable on older or restricted Home Assistant installations.
            if automaticMenuMetadataEndpoint != endpoint {
                invalidateAutomaticMenuMetadata()
            }
        }
    }

    private func invalidateAutomaticMenuMetadata() {
        automaticMenuMetadataTask?.cancel()
        automaticMenuMetadataTask = nil
        automaticMenuMetadata = nil
        automaticMenuMetadataEndpoint = nil
        automaticMenuMetadataLoadedAt = nil
        automaticAreaIDsByEntityID.removeAll(keepingCapacity: false)
        automaticMenuCategories = .empty
    }

    private static func areaIDsByEntityID(
        _ metadata: HomeAssistantMenuMetadata
    ) -> [String: String] {
        let deviceAreaIDs = Dictionary(
            metadata.devices.compactMap { entry in
                entry.areaID.map { (entry.deviceID, $0) }
            },
            uniquingKeysWith: { first, _ in first }
        )
        var result: [String: String] = [:]
        result.reserveCapacity(metadata.entities.count)
        for entity in metadata.entities {
            if let areaID = entity.areaID
                ?? entity.deviceID.flatMap({ deviceAreaIDs[$0] }) {
                result[entity.entityID] = areaID
            }
        }
        return result
    }

    @discardableResult
    private func invalidateCurrentConnection() -> UInt64 {
        connectionGeneration &+= 1
        connectionTask?.cancel()
        connectionTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        automaticMenuMetadataTask?.cancel()
        automaticMenuMetadataTask = nil
        cancelEntityCatalogWork()
        for pending in pendingActions.values { pending.task.cancel() }
        pendingActions.removeAll()
        queuedServiceCalls.removeAll()
        busyEntityIDs.removeAll()
        return connectionGeneration
    }

    private func cancelEntityCatalogWork() {
        catalogFetchTask?.cancel()
        catalogFetchTask = nil
        catalogSortTask?.cancel()
        catalogSortTask = nil
        catalogLoadID = nil
        isLoadingEntityCatalog = false
    }

    @discardableResult
    private func applyLaunchAtLoginRegistration(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            lastError = "Ouverture de session : \(error.localizedDescription)"
            return false
        }
    }

    private func persistConfiguration() {
        Self.encode(configuration, forKey: Self.configurationKey, defaults: defaults)
    }

    private func persistShortcuts() {
        Self.encode(shortcuts, forKey: Self.shortcutsKey, defaults: defaults)
    }

    private func persistCategories() {
        Self.encode(categories, forKey: Self.categoriesKey, defaults: defaults)
    }

    private static func encode<T: Encodable>(_ value: T, forKey key: String, defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, forKey key: String, defaults: UserDefaults) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
