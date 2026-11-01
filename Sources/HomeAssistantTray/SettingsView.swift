import AppKit
import HomeAssistantCore
import SwiftUI

@MainActor
private func announceForAccessibility(
    _ message: String,
    priority: NSAccessibilityPriorityLevel = .medium
) {
    NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [
            .announcement: message,
            .priority: priority.rawValue
        ]
    )
}

struct SettingsView: View {
    @AppStorage(SettingsNavigation.destinationKey)
    private var selectedDestinationRaw = SettingsDestination.connection.rawValue
    let titleAction: (String) -> Void

    init(titleAction: @escaping (String) -> Void = { _ in }) {
        self.titleAction = titleAction
    }

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(selection: selectionBinding)
                .navigationSplitViewColumnWidth(min: 200, ideal: 226, max: 270)
        } detail: {
            SettingsDetail(destination: selectedDestination, titleAction: titleAction)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 800, idealWidth: 980, minHeight: 580, idealHeight: 680)
        .onChange(of: selectedDestination, initial: true) { _, destination in
            titleAction("\(destination.title) — HA Tray")
        }
    }

    private var selectedDestination: SettingsDestination {
        SettingsDestination(rawValue: selectedDestinationRaw) ?? .connection
    }

    private var selectionBinding: Binding<SettingsDestination?> {
        Binding(
            get: { selectedDestination },
            set: { selectedDestinationRaw = ($0 ?? .connection).rawValue }
        )
    }
}

private struct SettingsPaneTitle: View {
    let destination: SettingsDestination

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(destination.title)
                .font(.title2.weight(.semibold))
            Text(destination.subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

enum SettingsDestination: String, CaseIterable, Identifiable {
    case connection
    case shortcuts
    case general
    case about

    var id: Self { self }

    var title: String {
        switch self {
        case .connection: "Connexion"
        case .shortcuts: "Raccourcis"
        case .general: "Général"
        case .about: "À propos"
        }
    }

    var subtitle: String {
        switch self {
        case .connection: "Adresses, authentification et routage"
        case .shortcuts: "Entités du panneau et de la barre des menus"
        case .general: "Affichage, actualisation et démarrage"
        case .about: "Informations sur HA Tray"
        }
    }

    var symbol: String {
        switch self {
        case .connection: "network"
        case .shortcuts: "square.grid.2x2"
        case .general: "gearshape"
        case .about: "info.circle"
        }
    }

}

enum SettingsNavigation {
    static let destinationKey = "settings.selectedDestination"
    static let shortcutKey = "settings.selectedShortcut"
    static let addShortcutKey = "settings.addShortcutPresented"

    static func show(_ destination: SettingsDestination, shortcutID: UUID? = nil) {
        UserDefaults.standard.set(destination.rawValue, forKey: destinationKey)
        if let shortcutID {
            UserDefaults.standard.set(shortcutID.uuidString, forKey: shortcutKey)
        }
    }

    static func showAddShortcut() {
        show(.shortcuts)
        UserDefaults.standard.set(true, forKey: addShortcutKey)
    }
}

private struct SettingsSidebar: View {
    @Binding var selection: SettingsDestination?

    var body: some View {
        List(selection: $selection) {
            Section("Configuration") {
                destinationRow(.connection)
                destinationRow(.shortcuts)
            }

            Section("Application") {
                destinationRow(.general)
                destinationRow(.about)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                SidebarConnectionSummary()
                    .padding(12)
            }
        }
    }

    private func destinationRow(_ destination: SettingsDestination) -> some View {
        Label(destination.title, systemImage: destination.symbol)
        .padding(.vertical, 3)
        .tag(destination)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: "Affiche les réglages \(destination.title.lowercased())"))
    }
}

private struct SidebarConnectionSummary: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.appearsActive) private var appearsActive

    var body: some View {
        summaryContent
        .opacity(appearsActive ? 1 : 0.55)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(
            verbatim: "État de Home Assistant, \(model.connectionStatus.title), \(activeHost)"
        ))
    }

    private var summaryContent: some View {
        HStack(spacing: 9) {
            Image(systemName: statusSymbol)
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(statusColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.connectionStatus.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(activeHost)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var activeHost: String {
        guard let url = model.activeURL else { return "Aucune adresse active" }
        return url.host(percentEncoded: false) ?? url.absoluteString
    }

    private var statusColor: Color {
        switch model.connectionStatus {
        case .connected, .idle: .green
        case .connecting: .orange
        case .offline, .unauthorized: .red
        case .unconfigured: .secondary
        }
    }

    private var statusSymbol: String {
        switch model.connectionStatus {
        case .connected(let route, _): route.symbol
        case .idle(let route): route.symbol
        case .connecting: "arrow.triangle.2.circlepath"
        case .offline: "wifi.slash"
        case .unauthorized: "key.slash"
        case .unconfigured: "house"
        }
    }
}

private struct SettingsDetail: View {
    let destination: SettingsDestination
    let titleAction: (String) -> Void
    @State private var visited: Set<SettingsDestination> = []

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SettingsPaneTitle(destination: destination)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)

            Divider()

            ZStack {
                detailLayer(.connection) {
                    ConnectionSettingsView()
                }
                detailLayer(.shortcuts) {
                    ShortcutSettingsView {
                        let selected = UserDefaults.standard.string(forKey: SettingsNavigation.destinationKey)
                            .flatMap(SettingsDestination.init(rawValue:)) ?? .connection
                        titleAction("\(selected.title) — HA Tray")
                    }
                }
                detailLayer(.general) {
                    GeneralSettingsView()
                }
                detailLayer(.about) {
                    AboutView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: destination, initial: true) { _, destination in
            visited.insert(destination)
        }
    }

    @ViewBuilder
    private func detailLayer<Content: View>(
        _ layer: SettingsDestination,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let isSelected = destination == layer
        if isSelected || visited.contains(layer) {
            content()
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(isSelected)
            .disabled(!isSelected)
            .accessibilityHidden(!isSelected)
            .zIndex(isSelected ? 1 : 0)
        }
    }
}

private struct ConnectionActionButtonStyle: ViewModifier {
    var prominent = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct ConnectionSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.reportHASettingsDirty) private var reportDirty
    @State private var draft = AppConfiguration()
    @State private var token = ""
    @State private var didLoad = false
    @State private var isReadingWiFi = false
    @State private var wifiTask: Task<Void, Never>?
    @State private var wifiOperationID: UUID?
    @State private var wifiMessage: String?
    @State private var showsClearTokenConfirmation = false

    var body: some View {
        Form {
            Section("Routage") {
                Picker("Mode de connexion", selection: $draft.connectionMode) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text("En mode automatique, HA Tray essaie brièvement l’adresse locale puis utilise l’adresse distante. La sélection est réévaluée après chaque changement de réseau ou sortie de veille.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Section("Adresses") {
                TextField("Adresse locale", text: $draft.localURL, prompt: Text("http://homeassistant.local:8123"))
                    .textContentType(.URL)
                TextField("Adresse distante", text: $draft.remoteURL, prompt: Text("https://…"))
                    .textContentType(.URL)

                Toggle("Autoriser HTTP uniquement sur ce nom de Wi-Fi", isOn: $draft.allowInsecureLocalHTTP)
                if draft.allowInsecureLocalHTTP {
                    HStack {
                        TextField("Nom exact du Wi-Fi", text: $draft.trustedWiFiName)
                        Button {
                            captureWiFi()
                        } label: {
                            if isReadingWiFi {
                                ProgressView()
                                    .controlSize(.small)
                                    .accessibilityLabel("Lecture du réseau Wi-Fi en cours")
                            } else {
                                Text("Utiliser le Wi-Fi actuel")
                            }
                        }
                        .disabled(isReadingWiFi)
                    }
                    if let wifiMessage {
                        Text(wifiMessage)
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                if draft.normalizedLocalURL?.scheme == "http" {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Image(systemName: draft.connectionMode == .remoteOnly
                              ? "info.circle" : "exclamationmark.triangle.fill")
                            .foregroundStyle(draft.connectionMode == .remoteOnly ? Color.secondary : Color.orange)
                        Text(localHTTPNotice)
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }

                if let remote = draft.normalizedRemoteURL, remote.scheme != "https" {
                    Label("L’accès distant doit utiliser HTTPS pour protéger votre jeton.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("Authentification") {
                SecureField("Jeton d’accès longue durée", text: $token)
                    .textContentType(.password)
                Text("Créez le jeton au bas de votre profil Home Assistant. Il est enregistré uniquement dans le Trousseau macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Link("Documentation", destination: URL(string: "https://www.home-assistant.io/docs/authentication/")!)
                    Spacer()
                    Button("Effacer le jeton…", role: .destructive) {
                        showsClearTokenConfirmation = true
                    }
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Section("Options réseau") {
                Picker("Délai maximal", selection: $draft.requestTimeout) {
                    Text("3 secondes").tag(3.0)
                    Text("5 secondes").tag(5.0)
                    Text("10 secondes").tag(10.0)
                    Text("15 secondes").tag(15.0)
                }

            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                connectionActions
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            .background(.ultraThinMaterial)
        }
        .onAppear {
            guard !didLoad else { return }
            draft = model.configuration
            token = model.token
            didLoad = true
        }
        .onChange(of: draft) { _, _ in
            model.cancelConnectionTest()
        }
        .onChange(of: token) { _, _ in
            model.cancelConnectionTest()
        }
        .onChange(of: isDirty, initial: true) { _, isDirty in
            reportDirty(isDirty)
        }
        .onChange(of: model.testResult) { _, result in
            guard let result else { return }
            announceForAccessibility(
                result.message,
                priority: result.success ? .medium : .high
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .haDiscardConnectionDraft)) { _ in
            resetDraftFromSavedConfiguration()
        }
        .confirmationDialog(
            "Effacer le jeton Home Assistant ?",
            isPresented: $showsClearTokenConfirmation
        ) {
            Button("Effacer le jeton", role: .destructive) {
                clearSavedToken()
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("HA Tray sera déconnecté jusqu’à l’enregistrement d’un nouveau jeton.")
        }
    }

    private var configurationToSave: AppConfiguration {
        var merged = draft
        merged.showStateInMenuBar = model.configuration.showStateInMenuBar
        merged.launchAtLogin = model.configuration.launchAtLogin
        merged.fallbackRefreshInterval = model.configuration.fallbackRefreshInterval
        merged.stateUpdateMode = model.configuration.stateUpdateMode
        merged.stateUpdateInterval = model.configuration.stateUpdateInterval
        return merged
    }

    private var isDirty: Bool {
        didLoad && (
            !draft.hasSameConnectionSettings(as: model.configuration)
                || cleanedToken != model.token
        )
    }

    private var cleanedToken: String {
        token.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var localHTTPNotice: String {
        if draft.connectionMode == .remoteOnly {
            return "L’adresse locale HTTP est ignorée en mode Distante uniquement."
        }
        if !draft.allowInsecureLocalHTTP || draft.trustedWiFiName.isEmpty {
            return "Cette adresse n’est pas utilisée tant que l’accès HTTP local et le Wi-Fi de confiance ne sont pas configurés."
        }
        return "HTTP n’est pas chiffré et un nom de Wi-Fi peut être usurpé. Préférez une adresse HTTPS locale."
    }

    @ViewBuilder
    private var connectionActions: some View {
        HStack(spacing: 10) {
            if let result = model.testResult {
                Label(
                    result.message,
                    systemImage: result.success ? "checkmark.circle.fill" : "xmark.circle.fill"
                )
                .foregroundStyle(result.success ? Color.green : Color.red)
                .font(.callout)
                .lineLimit(2)
            } else if isDirty && !draft.isConfigured {
                Label("Indiquez une adresse utilisable.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .lineLimit(2)
            } else if isDirty && cleanedToken.isEmpty {
                Label("Ajoutez un jeton d’accès.", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .lineLimit(2)
            } else if let error = model.lastError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
                    .lineLimit(2)
            } else if didLoad && !isDirty {
                Label(model.isConfigured ? "Aucune modification" : "À configurer", systemImage: "info.circle")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            }

            Spacer(minLength: 12)
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        testButton
                        saveButton
                    }
                }
            } else {
                HStack(spacing: 8) {
                    testButton
                    saveButton
                }
            }
        }
    }

    private var testButton: some View {
        Button {
            model.testConnection(configuration: draft, token: token)
        } label: {
            if model.isTestingConnection {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Test de connexion en cours")
            } else {
                Text("Tester")
            }
        }
        .modifier(ConnectionActionButtonStyle())
        .disabled(model.isTestingConnection || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var saveButton: some View {
        Button("Enregistrer") {
            saveConfiguration()
        }
        .modifier(ConnectionActionButtonStyle(prominent: true))
        .keyboardShortcut(.defaultAction)
        .disabled(
            isReadingWiFi
                || !isDirty
                || !draft.isConfigured
                || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        )
    }

    private func captureWiFi() {
        cancelWiFiOperation()
        let operationID = UUID()
        wifiOperationID = operationID
        isReadingWiFi = true
        wifiMessage = nil
        wifiTask = Task { @MainActor in
            let name = await model.captureCurrentWiFi()
            guard !Task.isCancelled, wifiOperationID == operationID else { return }
            if let name, !name.isEmpty {
                draft.trustedWiFiName = name
                announceForAccessibility("Wi-Fi actuel utilisé : \(name).")
            } else {
                let message = "Wi-Fi indisponible. Autorisez la localisation dans Réglages Système, puis réessayez."
                wifiMessage = message
                announceForAccessibility(message, priority: .high)
            }
            finishWiFiOperation(operationID)
        }
    }

    private func saveConfiguration() {
        if draft.connectionMode != .remoteOnly,
           draft.allowedLocalURL?.scheme == "http" {
            cancelWiFiOperation()
            let operationID = UUID()
            wifiOperationID = operationID
            isReadingWiFi = true
            wifiTask = Task { @MainActor in
                guard let current = await model.captureCurrentWiFi(),
                      !Task.isCancelled,
                      wifiOperationID == operationID,
                      current == draft.trustedWiFiName.trimmingCharacters(in: .whitespacesAndNewlines) else {
                    if !Task.isCancelled, wifiOperationID == operationID {
                        let message = "Le Wi-Fi actuel ne correspond pas. Capturez-le avant d’enregistrer l’accès HTTP local."
                        wifiMessage = message
                        announceForAccessibility(message, priority: .high)
                        finishWiFiOperation(operationID)
                    }
                    return
                }
                applySavedConfiguration(tokenToSave: token)
                finishWiFiOperation(operationID)
            }
        } else {
            applySavedConfiguration(tokenToSave: token)
        }
    }

    private func applySavedConfiguration(tokenToSave: String) {
        guard model.applyConfiguration(configurationToSave, token: tokenToSave) else {
            if let error = model.lastError {
                announceForAccessibility(error, priority: .high)
            }
            return
        }

        // Resynchronise immediately instead of waiting for a later SwiftUI
        // update. This prevents a close click just after Save from seeing the
        // previous dirty flag and presenting a false warning.
        draft = model.configuration
        token = model.token
        reportDirty(false)
    }

    private func clearSavedToken() {
        guard model.applyConfiguration(model.configuration, token: "") else { return }
        token = model.token
        model.testResult = nil
        reportDirty(isDirty)
    }

    private func resetDraftFromSavedConfiguration() {
        cancelWiFiOperation()
        draft = model.configuration
        token = model.token
        model.cancelConnectionTest()
        wifiMessage = nil
        didLoad = true
        reportDirty(false)
    }

    private func cancelWiFiOperation() {
        wifiTask?.cancel()
        wifiTask = nil
        wifiOperationID = nil
        isReadingWiFi = false
    }

    private func finishWiFiOperation(_ operationID: UUID) {
        guard wifiOperationID == operationID else { return }
        wifiTask = nil
        wifiOperationID = nil
        isReadingWiFi = false
    }
}

private struct ShortcutSettingsView: View {
    @EnvironmentObject private var model: AppModel
    let restoreWindowTitle: () -> Void
    @AppStorage(SettingsNavigation.shortcutKey) private var selectedShortcutRaw = ""
    @AppStorage(SettingsNavigation.addShortcutKey) private var showingAddSheet = false
    @State private var shortcutPendingDeletion: EntityShortcut?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                VStack(spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Entités")
                                .font(.headline)
                            Text(shortcutCountTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Catégories", isOn: categoryViewBinding)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .help("Organiser automatiquement par pièce et type d’entité")
                    }

                    if model.configuration.categoryViewEnabled {
                        HStack {
                            Label("Capteurs en pied", systemImage: "thermometer.medium")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            footerSensorMenu
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                Divider()

                List(selection: selectionBinding) {
                    ForEach(model.shortcuts) { shortcut in
                        ShortcutListLabel(
                            shortcut: shortcut,
                            state: model.states[shortcut.entityID],
                            isPrimary: model.primaryShortcutID == shortcut.id
                        )
                        .tag(shortcut.id)
                        .contextMenu {
                            Button(role: .destructive) {
                                requestDeleteShortcut(id: shortcut.id)
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                    }
                    .onDelete { offsets in
                        guard let index = offsets.first,
                              model.shortcuts.indices.contains(index) else { return }
                        requestDeleteShortcut(id: model.shortcuts[index].id)
                    }
                }
                .onDeleteCommand {
                    if let selectedShortcutID { requestDeleteShortcut(id: selectedShortcutID) }
                }

                Divider()
                HStack(spacing: 12) {
                    Button {
                        showingAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Ajouter")
                    .accessibilityLabel("Ajouter une entité")

                    Button {
                        guard let selectedShortcutID else { return }
                        deleteShortcut(id: selectedShortcutID)
                    } label: {
                        Image(systemName: "minus")
                    }
                    .disabled(selectedShortcutID == nil)
                    .help("Supprimer")
                    .accessibilityLabel("Supprimer le raccourci sélectionné")

                    Spacer()

                    Button {
                        if let selectedShortcutID { model.moveShortcut(id: selectedShortcutID, direction: -1) }
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .disabled(!canMoveUp)
                    .help("Monter")
                    .accessibilityLabel("Monter le raccourci sélectionné")

                    Button {
                        if let selectedShortcutID { model.moveShortcut(id: selectedShortcutID, direction: 1) }
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .disabled(!canMoveDown)
                    .help("Descendre")
                    .accessibilityLabel("Descendre le raccourci sélectionné")
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .padding(10)
            }
            .frame(minWidth: 245, idealWidth: 270, maxWidth: 310)

            Group {
                if let selectedShortcutID,
                   let shortcut = model.shortcuts.first(where: { $0.id == selectedShortcutID }) {
                    ShortcutEditorView(shortcut: shortcut) {
                        requestDeleteShortcut(id: shortcut.id)
                    }
                        .id(shortcut.id)
                } else {
                    ContentUnavailableView {
                        Label("Sélectionnez un raccourci", systemImage: "square.grid.2x2")
                    } description: {
                        Text("Ajoutez une entité puis personnalisez son nom, son icône et son contrôle.")
                    } actions: {
                        Button("Ajouter une entité") { showingAddSheet = true }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: model.shortcuts.map(\.id), initial: true) { _, ids in
            if let selectedShortcutID, ids.contains(selectedShortcutID) { return }
            setSelectedShortcut(ids.first)
        }
        .sheet(isPresented: $showingAddSheet, onDismiss: restoreWindowTitle) {
            AddShortcutView()
                .environmentObject(model)
        }
        .task(id: model.configuration.categoryViewEnabled) {
            if model.configuration.categoryViewEnabled {
                await model.loadEntityCatalog()
            }
        }
        .confirmationDialog(
            "Supprimer ce raccourci ?",
            isPresented: deletionConfirmationBinding,
            presenting: shortcutPendingDeletion
        ) { shortcut in
            Button("Supprimer", role: .destructive) {
                deleteShortcut(id: shortcut.id)
            }
            Button("Annuler", role: .cancel) {}
        } message: { shortcut in
            Text("« \(shortcutDisplayName(shortcut)) » sera retiré de la barre des menus.")
        }
    }

    private var shortcutCountTitle: String {
        let count = model.shortcuts.count
        return count == 1 ? "1 raccourci" : "\(count) raccourcis"
    }

    private var categoryViewBinding: Binding<Bool> {
        Binding(
            get: { model.configuration.categoryViewEnabled },
            set: { model.updateCategoryViewEnabled($0) }
        )
    }

    private var footerSensorCandidates: [EntityCatalogItem] {
        model.allEntities.filter {
            $0.domain == "sensor"
                && ($0.deviceClass == "temperature" || $0.deviceClass == "humidity")
        }
    }

    private var selectedFooterSensorIDs: Set<String> {
        Set(model.configuration.categoryFooterSensorEntityIDs)
    }

    private var footerSensorMenu: some View {
        Menu {
            if model.isLoadingEntityCatalog {
                Text("Chargement…")
            } else if footerSensorCandidates.isEmpty {
                Text("Aucun capteur température ou humidité")
            } else {
                ForEach(footerSensorCandidates) { item in
                    Button {
                        toggleFooterSensor(item.entityID)
                    } label: {
                        if selectedFooterSensorIDs.contains(item.entityID) {
                            Label(item.friendlyName, systemImage: "checkmark")
                        } else {
                            Text(item.friendlyName)
                        }
                    }
                }
            }
        } label: {
            Text(footerSensorSelectionTitle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Choisir les capteurs affichés au bas de leur pièce")
    }

    private var footerSensorSelectionTitle: String {
        let count = model.configuration.categoryFooterSensorEntityIDs.count
        return count == 0 ? "Choisir…" : (count == 1 ? "1 sélectionné" : "\(count) sélectionnés")
    }

    private func toggleFooterSensor(_ entityID: String) {
        var selected = model.configuration.categoryFooterSensorEntityIDs
        if let index = selected.firstIndex(of: entityID) {
            selected.remove(at: index)
        } else {
            selected.append(entityID)
        }
        model.updateCategoryFooterSensorEntityIDs(selected)
    }

    private var selectedIndex: Int? {
        guard let selectedShortcutID else { return nil }
        return model.shortcuts.firstIndex(where: { $0.id == selectedShortcutID })
    }

    private var canMoveUp: Bool { (selectedIndex ?? 0) > 0 }
    private var canMoveDown: Bool {
        guard let selectedIndex else { return false }
        return selectedIndex < model.shortcuts.count - 1
    }

    private var deletionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { shortcutPendingDeletion != nil },
            set: { if !$0 { shortcutPendingDeletion = nil } }
        )
    }

    private func requestDeleteShortcut(id: UUID) {
        shortcutPendingDeletion = model.shortcuts.first(where: { $0.id == id })
    }

    private func shortcutDisplayName(_ shortcut: EntityShortcut) -> String {
        shortcut.trimmedName ?? model.states[shortcut.entityID]?.friendlyName ?? shortcut.entityID
    }

    private func deleteShortcut(id: UUID) {
        shortcutPendingDeletion = nil
        guard let index = model.shortcuts.firstIndex(where: { $0.id == id }) else {
            if selectedShortcutID == id { setSelectedShortcut(nil) }
            return
        }

        let nextSelection: UUID? = if model.shortcuts.count > 1 {
            model.shortcuts[index == model.shortcuts.count - 1 ? index - 1 : index + 1].id
        } else {
            nil
        }

        // List(selection:) can keep a stale row alive if its data disappears
        // before the binding is cleared. Deselect first, then mutate the model.
        setSelectedShortcut(nil)
        guard model.removeShortcut(id: id) else { return }
        setSelectedShortcut(nextSelection)
    }

    private var selectedShortcutID: UUID? {
        UUID(uuidString: selectedShortcutRaw)
    }

    private var selectionBinding: Binding<UUID?> {
        Binding(
            get: { selectedShortcutID },
            set: { setSelectedShortcut($0) }
        )
    }

    private func setSelectedShortcut(_ id: UUID?) {
        selectedShortcutRaw = id?.uuidString ?? ""
    }
}

private struct ShortcutCategoryManagerView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategoryID: UUID?
    @State private var draftName = ""
    @State private var draftIcon = "folder"
    @State private var categoryPendingDeletion: ShortcutCategory?
    @State private var isLoadingDraft = false
    @State private var draftLoadReleaseTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Catégories")
                        .font(.headline)
                    Text("Regroupez uniquement les raccourcis que vous choisissez.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Terminé") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)

            Divider()

            HSplitView {
                categoryList
                    .frame(minWidth: 220, idealWidth: 245, maxWidth: 280)

                categoryEditor
                    .frame(minWidth: 330, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 620, idealWidth: 680, minHeight: 400, idealHeight: 450)
        .onChange(of: model.categories.map(\.id), initial: true) { _, ids in
            if let selectedCategoryID, ids.contains(selectedCategoryID) {
                loadDraft()
                return
            }
            selectedCategoryID = ids.first
            loadDraft()
        }
        .onChange(of: selectedCategoryID) { _, _ in
            loadDraft()
        }
        .onChange(of: draftName) { _, _ in
            autoSaveDraft()
        }
        .onChange(of: draftIcon) { _, _ in
            autoSaveDraft()
        }
        .confirmationDialog(
            "Supprimer cette catégorie ?",
            isPresented: deletionConfirmationBinding,
            presenting: categoryPendingDeletion
        ) { category in
            Button("Supprimer", role: .destructive) {
                deleteCategory(category)
            }
            Button("Annuler", role: .cancel) {}
        } message: { category in
            Text("Les raccourcis de « \(category.name) » resteront disponibles à la racine du menu.")
        }
    }

    private var categoryList: some View {
        VStack(spacing: 0) {
            if model.categories.isEmpty {
                ContentUnavailableView {
                    Label("Aucune catégorie", systemImage: "folder")
                } description: {
                    Text("Les raccourcis restent à la racine.")
                } actions: {
                    Button("Créer une catégorie", action: addCategory)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: $selectedCategoryID) {
                    ForEach(model.categories) { category in
                        HStack(spacing: 9) {
                            Image(systemName: validatedSymbol(category.icon, fallback: "folder"))
                                .frame(width: 20)
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(category.name)
                                    .lineLimit(1)
                                Text(categoryShortcutCountTitle(category.id))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 2)
                        .tag(category.id)
                    }
                }
            }

            Divider()
            HStack(spacing: 12) {
                Button(action: addCategory) {
                    Image(systemName: "plus")
                }
                .help("Créer une catégorie")
                .accessibilityLabel("Créer une catégorie")

                Button {
                    guard let selectedCategory else { return }
                    categoryPendingDeletion = selectedCategory
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(selectedCategory == nil)
                .help("Supprimer la catégorie")
                .accessibilityLabel("Supprimer la catégorie sélectionnée")

                Spacer()

                Button {
                    if let selectedCategoryID {
                        model.moveCategory(id: selectedCategoryID, direction: -1)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                }
                .disabled(!canMoveCategoryUp)
                .help("Monter")
                .accessibilityLabel("Monter la catégorie sélectionnée")

                Button {
                    if let selectedCategoryID {
                        model.moveCategory(id: selectedCategoryID, direction: 1)
                    }
                } label: {
                    Image(systemName: "arrow.down")
                }
                .disabled(!canMoveCategoryDown)
                .help("Descendre")
                .accessibilityLabel("Descendre la catégorie sélectionnée")
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .padding(10)
        }
    }

    @ViewBuilder
    private var categoryEditor: some View {
        if let selectedCategory {
            VStack(spacing: 0) {
                Form {
                    Section("Catégorie") {
                        TextField("Nom", text: $draftName)

                        HStack {
                            TextField("Icône SF Symbol", text: $draftIcon, prompt: Text("folder"))
                            Image(systemName: validatedSymbol(draftIcon, fallback: "folder"))
                                .font(.title2)
                                .frame(width: 34)
                        }

                        if !iconIsValid {
                            Label(
                                "Saisissez un SF Symbol disponible sur ce Mac.",
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.caption)
                            .foregroundStyle(.orange)
                        }

                        LabeledContent(
                            "Raccourcis",
                            value: categoryShortcutCountTitle(selectedCategory.id)
                        )
                    }

                    Section {
                        Text("Une catégorie est facultative. La supprimer ne supprime jamais ses raccourcis : ils reviennent à la racine du menu.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .formStyle(.grouped)

                Divider()
                HStack {
                    Label(
                        hasUnsavedChanges
                            ? "Corrigez la valeur pour l’enregistrer"
                            : "Enregistrement automatique",
                        systemImage: hasUnsavedChanges
                            ? "exclamationmark.triangle"
                            : "checkmark.circle"
                    )
                    .font(.caption)
                    .foregroundStyle(hasUnsavedChanges ? Color.orange : Color.secondary)
                    Spacer()
                }
                .padding(12)
            }
        } else {
            ContentUnavailableView {
                Label("Sélectionnez une catégorie", systemImage: "folder")
            } description: {
                Text("Ou créez-en une avec le bouton +.")
            }
        }
    }

    private var selectedCategory: ShortcutCategory? {
        guard let selectedCategoryID else { return nil }
        return model.categories.first(where: { $0.id == selectedCategoryID })
    }

    private var selectedCategoryIndex: Int? {
        guard let selectedCategoryID else { return nil }
        return model.categories.firstIndex(where: { $0.id == selectedCategoryID })
    }

    private var canMoveCategoryUp: Bool { (selectedCategoryIndex ?? 0) > 0 }

    private var canMoveCategoryDown: Bool {
        guard let selectedCategoryIndex else { return false }
        return selectedCategoryIndex < model.categories.count - 1
    }

    private var normalizedDraftName: String {
        draftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedDraftIcon: String {
        draftIcon.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var iconIsValid: Bool {
        !normalizedDraftIcon.isEmpty
            && !validatedSymbol(normalizedDraftIcon, fallback: "").isEmpty
    }

    private var hasUnsavedChanges: Bool {
        guard let selectedCategory else { return false }
        return normalizedDraftName != selectedCategory.name
            || normalizedDraftIcon != selectedCategory.icon
    }

    private var canSave: Bool {
        !normalizedDraftName.isEmpty && iconIsValid && hasUnsavedChanges
    }

    private var deletionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { categoryPendingDeletion != nil },
            set: { if !$0 { categoryPendingDeletion = nil } }
        )
    }

    private func addCategory() {
        let id = model.addCategory()
        selectedCategoryID = id
        loadDraft()
    }

    private func deleteCategory(_ category: ShortcutCategory) {
        categoryPendingDeletion = nil
        let index = model.categories.firstIndex(where: { $0.id == category.id })
        let nextID: UUID? = if let index, model.categories.count > 1 {
            model.categories[index == model.categories.count - 1 ? index - 1 : index + 1].id
        } else {
            nil
        }
        guard model.removeCategory(id: category.id) else { return }
        selectedCategoryID = nextID
        loadDraft()
    }

    private func loadDraft() {
        draftLoadReleaseTask?.cancel()
        isLoadingDraft = true
        guard let selectedCategory else {
            draftName = ""
            draftIcon = "folder"
            releaseDraftLoadingFlag()
            return
        }
        draftName = selectedCategory.name
        draftIcon = selectedCategory.icon
        releaseDraftLoadingFlag()
    }

    private func autoSaveDraft() {
        guard !isLoadingDraft, let selectedCategory, canSave else { return }
        let updated = ShortcutCategory(
            id: selectedCategory.id,
            name: normalizedDraftName,
            icon: normalizedDraftIcon,
            order: selectedCategory.order
        )
        _ = model.updateCategory(updated)
    }

    private func releaseDraftLoadingFlag() {
        draftLoadReleaseTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            isLoadingDraft = false
            draftLoadReleaseTask = nil
        }
    }

    private func categoryShortcutCountTitle(_ categoryID: UUID) -> String {
        let count = model.shortcuts.lazy.filter { $0.categoryID == categoryID }.count
        return count == 1 ? "1 raccourci" : "\(count) raccourcis"
    }
}

private struct ShortcutListLabel: View {
    let shortcut: EntityShortcut
    let state: EntityState?
    let isPrimary: Bool

    var body: some View {
        HStack(spacing: 9) {
            if shortcut.showsIcon {
                Image(systemName: validatedSymbol(EntityPresentation.symbol(for: state, shortcut: shortcut)))
                    .frame(width: 22)
                    .foregroundStyle(state?.isOn == true ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(shortcut.trimmedName ?? state?.friendlyName ?? shortcut.entityID)
                        .lineLimit(1)
                    if isPrimary {
                        Image(systemName: "menubar.rectangle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                Text(shortcut.entityID)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isPrimary ? "Utilisé dans la barre des menus" : "")
    }
}

private struct ShortcutEditorView: View {
    @EnvironmentObject private var model: AppModel
    @State private var draft: EntityShortcut
    let deleteAction: () -> Void

    init(
        shortcut: EntityShortcut,
        deleteAction: @escaping () -> Void
    ) {
        _draft = State(initialValue: shortcut)
        self.deleteAction = deleteAction
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Entité") {
                    LabeledContent("Identifiant", value: draft.entityID)
                    TextField("Nom personnalisé", text: $draft.customName, prompt: Text("Nom Home Assistant"))
                }

                Section("Apparence") {
                    Picker("Icône", selection: $draft.iconMode) {
                        ForEach(ShortcutIconMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    if draft.iconMode == .custom {
                        HStack {
                            TextField("Nom du SF Symbol", text: $draft.customIcon, prompt: Text("ex. thermometer.medium"))
                            Image(systemName: validatedSymbol(previewSymbol))
                                .font(.title2)
                                .frame(width: 34)
                        }
                        if draft.trimmedIcon == nil {
                            Label("Saisissez le nom d’un SF Symbol.", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if validatedSymbol(draft.trimmedIcon ?? "", fallback: "").isEmpty {
                            Label("Ce SF Symbol n’existe pas sur ce Mac.", systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }

                    Picker("Couleur", selection: $draft.tint) {
                        ForEach(ShortcutTint.allCases) { tint in
                            Text(tint.title).tag(tint)
                        }
                    }
                    .disabled(draft.iconMode == .none)

                    if isNumericState {
                        Picker("Chiffres après la virgule", selection: decimalPlacesBinding) {
                            Text("Automatique").tag(Int?.none)
                            ForEach(0...6, id: \.self) { places in
                                Text(places == 0 ? "Aucun" : "\(places)").tag(Int?.some(places))
                            }
                        }
                        LabeledContent("Aperçu") {
                            Text(EntityPresentation.formattedState(
                                model.states[draft.entityID],
                                decimalPlaces: draft.decimalPlaces
                            ))
                                .monospacedDigit()
                        }
                    }

                    Picker("Batterie", selection: $draft.batteryDisplayMode) {
                        ForEach(BatteryDisplayMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    Text(batteryDisplayHelp)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Interaction") {
                    Picker("Contrôle", selection: $draft.displayMode) {
                        ForEach(displayedDisplayModes) { mode in
                            Text(displayModeTitle(mode) + (supportedDisplayModes.contains(mode) ? "" : " — à vérifier"))
                                .tag(mode)
                        }
                    }
                    .disabled(capabilitiesArePending || hasIncompleteCustomService)
                    LabeledContent("Détection automatique", value: detectedControlKind.title)
                        .foregroundStyle(.secondary)

                    if isLightEntity, draft.displayMode != .statusOnly, !draft.hasCustomService {
                        Toggle(
                            "Afficher le contrôle de couleur",
                            isOn: lightColorControlBinding
                        )
                        .disabled(lightExplicitlyHasNoColor)

                        Text(lightColorControlHelp)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    if capabilitiesArePending {
                        Label("Capacités en attente de Home Assistant", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("HA Tray utilise le domaine, les options, les plages et les capacités annoncées par Home Assistant. Seuls les modes compatibles sont proposés.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                DisclosureGroup("Action Home Assistant personnalisée") {
                    TextField("Domaine du service", text: $draft.serviceDomain, prompt: Text("light"))
                    TextField("Nom du service", text: $draft.serviceName, prompt: Text("turn_on"))
                    Text("L’identifiant de l’entité est automatiquement envoyé dans `entity_id`. Laissez les deux champs vides pour utiliser l’action native.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if hasIncompleteCustomService {
                        Label(
                            "Renseignez le domaine et le nom du service, ou laissez les deux champs vides.",
                            systemImage: "exclamationmark.triangle"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Button(role: .destructive, action: deleteAction) {
                    Label("Supprimer", systemImage: "trash")
                }
                .buttonStyle(.bordered)

                Button {
                    model.showShortcutInMenuBar(draft.id)
                } label: {
                    Label(
                        isVisibleInMenuBar
                            ? "Affichée dans la barre des menus"
                            : "Afficher dans la barre des menus",
                        systemImage: isVisibleInMenuBar ? "checkmark.circle.fill" : "menubar.rectangle"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(isVisibleInMenuBar)

                Spacer()
                if draft != savedShortcut {
                    Label("Enregistrement automatique", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
        }
        .onChange(of: draft) { _, newValue in
            model.updateShortcut(newValue)
        }
        .onChange(of: supportedDisplayModes, initial: true) { _, modes in
            guard !modes.contains(draft.displayMode) else { return }
            guard !hasIncompleteCustomService else { return }
            guard draft.hasCustomService
                    || (entityState.map { !$0.isUnavailable } ?? false) else { return }
            draft.displayMode = .automatic
        }
        .onChange(of: model.categories.map(\.id)) { _, categoryIDs in
            guard let categoryID = draft.categoryID,
                  !categoryIDs.contains(categoryID) else { return }
            draft.categoryID = nil
        }
    }

    private var previewSymbol: String {
        if let icon = draft.trimmedIcon { return icon }
        return EntityPresentation.symbol(for: model.states[draft.entityID], shortcut: draft)
    }

    private var isVisibleInMenuBar: Bool {
        model.primaryShortcutID == draft.id && model.configuration.showStateInMenuBar
    }

    private var entityState: EntityState? {
        model.states[draft.entityID]
    }

    private var detectedControlKind: EntityControlKind {
        var automaticShortcut = draft
        automaticShortcut.displayMode = .automatic
        return EntityPresentation.controlKind(for: entityState, shortcut: automaticShortcut)
    }

    private var supportedDisplayModes: [ShortcutDisplayMode] {
        EntityPresentation.supportedDisplayModes(for: entityState, shortcut: draft)
    }

    private var displayedDisplayModes: [ShortcutDisplayMode] {
        guard !supportedDisplayModes.contains(draft.displayMode) else {
            return supportedDisplayModes
        }
        return [draft.displayMode] + supportedDisplayModes
    }

    private var capabilitiesArePending: Bool {
        !draft.hasCustomService && (entityState == nil || entityState?.isUnavailable == true)
    }

    private var isLightEntity: Bool {
        entityState?.domain == "light" || draft.entityID.hasPrefix("light.")
    }

    private var detectedLightControlState: LightControlState? {
        entityState.flatMap(LightControlState.init)
    }

    private var lightExplicitlyHasNoColor: Bool {
        detectedLightControlState?.supportsColor == false
    }

    private var lightColorControlBinding: Binding<Bool> {
        Binding(
            get: {
                guard !lightExplicitlyHasNoColor else { return false }
                return draft.lightControlPreference == .automatic
            },
            set: { isEnabled in
                draft.lightControlPreference = isEnabled
                    ? .automatic
                    : .whiteTemperatureOnly
            }
        )
    }

    private var lightColorControlHelp: String {
        if lightExplicitlyHasNoColor {
            return "Cette lumière n’annonce aucun mode couleur dans Home Assistant."
        }

        switch draft.lightControlPreference {
        case .automatic:
            return "Affiche la couleur uniquement lorsqu’elle est annoncée par Home Assistant."
        case .whiteTemperatureOnly:
            return "La luminosité et la température du blanc restent disponibles."
        case .brightnessOnly:
            return "Ancien réglage conservé : luminosité uniquement. Activez ce réglage pour rétablir tous les contrôles détectés."
        case .switchOnly:
            return "Ancien réglage conservé : interrupteur uniquement. Activez ce réglage pour rétablir tous les contrôles détectés."
        }
    }

    private var batteryDisplayHelp: String {
        switch draft.batteryDisplayMode {
        case .automatic:
            EntityPresentation.batteryLevel(for: entityState) == nil
                ? "Aucune batterie n’est actuellement annoncée par cette entité."
                : "La batterie est affichée lorsque cette entité fournit un niveau."
        case .shown:
            "Réserve une jauge de batterie, même si sa valeur est momentanément indisponible."
        case .hidden:
            "Masque la batterie pour ce raccourci."
        }
    }

    private func displayModeTitle(_ mode: ShortcutDisplayMode) -> String {
        guard mode == .automatic else { return mode.title }
        return "Automatique — \(detectedControlKind.title)"
    }

    private var savedShortcut: EntityShortcut {
        model.shortcuts.first(where: { $0.id == draft.id }) ?? draft
    }

    private var isNumericState: Bool {
        guard let raw = model.states[draft.entityID]?.state,
              let value = Double(raw) else { return false }
        return value.isFinite
    }

    private var decimalPlacesBinding: Binding<Int?> {
        Binding(get: { draft.decimalPlaces }, set: { draft.decimalPlaces = $0 })
    }

    private var hasIncompleteCustomService: Bool {
        let hasDomain = !draft.serviceDomain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasName = !draft.serviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasDomain != hasName
    }
}

private struct AddShortcutView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var manualEntityID = ""
    @State private var manualMessage: String?
    @State private var manualMessageIsError = false
    @State private var availableEntities: [EntityCatalogItem] = []

    var body: some View {
        NavigationStack {
            Group {
                if model.isLoadingEntityCatalog && model.allEntities.isEmpty {
                    VStack(spacing: 12) {
                        ProgressView()
                            .controlSize(.large)
                            .accessibilityLabel("Chargement des entités Home Assistant")
                        Text("Chargement des entités…")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if availableEntities.isEmpty {
                    ContentUnavailableView {
                        Label(emptyCatalogTitle, systemImage: emptyCatalogSymbol)
                    } description: {
                        Text(emptyCatalogMessage)
                    }
                } else {
                    VStack(spacing: 0) {
                        if let error = model.entityCatalogError {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text(error)
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            Divider()
                        }

                        List(availableEntities) { entity in
                            Button {
                                if let id = model.addShortcut(entityID: entity.entityID) {
                                    SettingsNavigation.show(.shortcuts, shortcutID: id)
                                    let message = "\(entity.friendlyName) ajouté."
                                    manualMessage = message
                                    manualMessageIsError = false
                                    announceForAccessibility(message)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: validatedSymbol(entity.symbol))
                                        .frame(width: 22)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entity.friendlyName)
                                        Text(entity.entityID)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(entity.formattedState)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "plus.circle")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Ajouter \(entity.friendlyName), \(entity.entityID)")
                        }
                    }
                }
            }
            .navigationTitle("Ajouter une entité")
            .navigationSubtitle("Les entités déjà ajoutées sont masquées")
            .searchable(text: $search, prompt: "Nom ou identifiant")
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await model.loadEntityCatalog(force: true) }
                    } label: {
                        if model.isLoadingEntityCatalog {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .help("Actualiser le catalogue")
                    .accessibilityLabel("Actualiser les entités Home Assistant")
                    .disabled(model.isLoadingEntityCatalog || !model.connectionStatus.isConnected)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Terminé") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            TextField("Identifiant manuel (ex. light.salon)", text: $manualEntityID)
                                .onSubmit(addManualShortcut)
                                .onChange(of: manualEntityID) { _, _ in
                                    if manualMessageIsError { manualMessage = nil }
                                }
                            Button("Ajouter") {
                                addManualShortcut()
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(!canAddManualShortcut)
                        }
                        if let manualMessage {
                            Text(manualMessage)
                                .font(.caption)
                                .foregroundStyle(manualMessageIsError ? Color.orange : Color.secondary)
                        } else if !trimmedManualEntityID.isEmpty,
                                  !EntityShortcut.isValidEntityID(trimmedManualEntityID) {
                            Text("Utilisez un identifiant valide, par exemple light.salon.")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    .padding(12)
                }
                .background(.ultraThinMaterial)
            }
        }
        .frame(width: 610, height: 500)
        .onAppear {
            model.beginUsingEntityCatalog()
            refreshAvailableEntities()
        }
        .onDisappear {
            model.endUsingEntityCatalog()
        }
        .task(id: model.connectionStatus.isConnected) {
            guard model.connectionStatus.isConnected else { return }
            await model.loadEntityCatalog()
        }
        .onChange(of: model.allEntities) { _, _ in
            refreshAvailableEntities()
        }
        .onChange(of: model.shortcuts) { _, _ in
            refreshAvailableEntities()
        }
        .onChange(of: search) { _, _ in
            refreshAvailableEntities()
        }
        .onChange(of: model.entityCatalogError) { _, error in
            guard let error else { return }
            announceForAccessibility(error, priority: .high)
        }
    }

    private var emptyCatalogMessage: String {
        if let error = model.entityCatalogError { return error }
        if model.allEntities.isEmpty {
            return "Connectez-vous puis actualisez, ou saisissez directement un identifiant ci-dessous."
        }
        if normalizedSearch.isEmpty {
            return "Tous les éléments du catalogue possèdent déjà un raccourci."
        }
        return "Modifiez votre recherche."
    }

    private var emptyCatalogTitle: String {
        if model.allEntities.isEmpty { return "Catalogue indisponible" }
        return normalizedSearch.isEmpty ? "Toutes les entités sont ajoutées" : "Aucun résultat"
    }

    private var emptyCatalogSymbol: String {
        normalizedSearch.isEmpty && !model.allEntities.isEmpty
            ? "checkmark.circle"
            : "magnifyingglass"
    }

    private var normalizedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedManualEntityID: String {
        manualEntityID.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var manualShortcutAlreadyExists: Bool {
        model.shortcuts.contains(where: { $0.entityID == trimmedManualEntityID })
    }

    private var canAddManualShortcut: Bool {
        EntityShortcut.isValidEntityID(trimmedManualEntityID)
    }

    private func addManualShortcut() {
        guard EntityShortcut.isValidEntityID(trimmedManualEntityID) else {
            setManualMessage("Utilisez un identifiant valide, par exemple light.salon.", isError: true)
            return
        }
        guard !manualShortcutAlreadyExists else {
            setManualMessage("Cette entité possède déjà un raccourci.", isError: true)
            return
        }
        guard let id = model.addShortcut(entityID: trimmedManualEntityID) else {
            setManualMessage("Impossible d’ajouter ce raccourci.", isError: true)
            return
        }
        SettingsNavigation.show(.shortcuts, shortcutID: id)
        manualEntityID = ""
        setManualMessage("Raccourci ajouté.", isError: false)
    }

    private func setManualMessage(_ message: String, isError: Bool) {
        manualMessage = message
        manualMessageIsError = isError
        announceForAccessibility(message, priority: isError ? .high : .medium)
    }

    private func refreshAvailableEntities() {
        let existing = Set(model.shortcuts.map(\.entityID))
        let query = normalizedSearch
        availableEntities = model.allEntities.filter { entity in
            guard !existing.contains(entity.entityID) else { return false }
            guard !query.isEmpty else { return true }
            return entity.friendlyName.localizedCaseInsensitiveContains(query)
                || entity.entityID.localizedCaseInsensitiveContains(query)
        }
    }
}

private struct GeneralSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section("Barre des menus") {
                Toggle("Afficher aussi l’état de l’entité principale", isOn: configurationBinding(\.showStateInMenuBar))

                Picker("Entité principale", selection: primaryBinding) {
                    Text("Première de la liste").tag(UUID?.none)
                    ForEach(model.shortcuts) { shortcut in
                        Text(shortcut.trimmedName ?? model.states[shortcut.entityID]?.friendlyName ?? shortcut.entityID)
                            .tag(UUID?.some(shortcut.id))
                    }
                }
                .disabled(model.shortcuts.isEmpty)

                Text("L’icône de la barre des menus suit le type et l’état de cette entité. Elle reste monochrome pour respecter l’apparence macOS.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Actualisation des états") {
                Picker("Méthode", selection: updateModeBinding) {
                    ForEach(StateUpdateMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(model.configuration.stateUpdateMode.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if model.configuration.stateUpdateMode == .periodic {
                    Picker("Intervalle", selection: updateIntervalBinding) {
                        Text("5 secondes").tag(5.0)
                        Text("10 secondes").tag(10.0)
                        Text("30 secondes").tag(30.0)
                        Text("1 minute").tag(60.0)
                        Text("5 minutes").tag(300.0)
                    }
                    if model.configuration.stateUpdateInterval < 30 {
                        Label(
                            "Un intervalle court augmente le trafic réseau et la consommation d’énergie.",
                            systemImage: "battery.50percent"
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)
                    }
                }
            }

            Section("Système") {
                Toggle("Ouvrir HA Tray à la connexion", isOn: configurationBinding(\.launchAtLogin))

                Picker("Actualisation de secours", selection: refreshIntervalBinding) {
                    Text("30 secondes").tag(30.0)
                    Text("1 minute").tag(60.0)
                    Text("2 minutes").tag(120.0)
                    Text("5 minutes").tag(300.0)
                }
                Text("Ce délai est utilisé uniquement pour ralentir les tentatives lorsque le mode temps réel est temporairement indisponible.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("État") {
                LabeledContent("Connexion", value: model.connectionStatus.title)
                if let url = model.activeURL {
                    LabeledContent("Adresse active", value: url.absoluteString)
                }
                LabeledContent("Raccourcis suivis", value: "\(model.shortcuts.count)")
                LabeledContent("États reçus", value: "\(model.states.count)")
                if !model.allEntities.isEmpty {
                    LabeledContent("Catalogue", value: "\(model.allEntities.count) entités")
                }
                LabeledContent("Mises à jour", value: model.updateStatusTitle)
                if let updated = model.lastSuccessfulUpdateTitle {
                    LabeledContent("Dernière reçue", value: updated)
                }
                Button("Forcer une reconnexion") { model.reconnect() }
                    .buttonStyle(.bordered)

                if let error = model.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    private var primaryBinding: Binding<UUID?> {
        Binding(get: { model.primaryShortcutID }, set: { model.setPrimaryShortcut($0) })
    }

    private var refreshIntervalBinding: Binding<Double> {
        Binding(
            get: { model.configuration.fallbackRefreshInterval },
            set: { model.updateFallbackRefreshInterval($0) }
        )
    }

    private var updateModeBinding: Binding<StateUpdateMode> {
        Binding(
            get: { model.configuration.stateUpdateMode },
            set: { model.updateStateRefresh(mode: $0, interval: model.configuration.stateUpdateInterval) }
        )
    }

    private var updateIntervalBinding: Binding<Double> {
        Binding(
            get: { model.configuration.stateUpdateInterval },
            set: { model.updateStateRefresh(mode: model.configuration.stateUpdateMode, interval: $0) }
        )
    }

    private func configurationBinding(_ keyPath: WritableKeyPath<AppConfiguration, Bool>) -> Binding<Bool> {
        Binding(
            get: { model.configuration[keyPath: keyPath] },
            set: { value in
                if keyPath == \AppConfiguration.launchAtLogin {
                    model.updateLaunchAtLoginPreference(value)
                } else {
                    model.updateInterfacePreference(keyPath, value: value)
                }
            }
        )
    }
}

private struct AboutView: View {
    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                appMark

                VStack(spacing: 4) {
                    Text("HA Tray")
                        .font(.title.bold())
                    Text("Home Assistant dans votre barre des menus")
                        .foregroundStyle(.secondary)
                    Text(versionTitle)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("100 % Swift et SwiftUI natifs", systemImage: "swift")
                        Label("Conçu pour Apple silicon", systemImage: "cpu")
                        Label("Préparé pour macOS Golden Gate", systemImage: "macwindow")
                        Label("Aucune dépendance externe", systemImage: "shippingbox")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
                }
                .frame(maxWidth: 390)

                Text("Le jeton Home Assistant reste dans le Trousseau. HA Tray privilégie le réseau local, bascule automatiquement vers l’accès distant et utilise un unique flux temps réel pour limiter l’énergie consommée.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)

                HStack(spacing: 10) {
                    Link("Home Assistant", destination: URL(string: "https://www.home-assistant.io/")!)
                        .buttonStyle(.bordered)
                    Link("API Home Assistant", destination: URL(string: "https://developers.home-assistant.io/docs/api/")!)
                        .buttonStyle(.bordered)
                }
            }
            .padding(40)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var appMark: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: 96, height: 96)
            .accessibilityLabel("Icône HA Tray")
    }

    private var versionTitle: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
            ?? "—"
        return "Version \(version) (\(build))"
    }
}
