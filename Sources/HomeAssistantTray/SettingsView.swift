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
    @Environment(AppModel.self) private var model
    @AppStorage(SettingsNavigation.destinationKey)
    private var selectedDestinationRaw = SettingsDestination.shortcuts.rawValue
    @AppStorage(SettingsNavigation.settingsTabKey)
    private var lastSettingsTab = SettingsDestination.connection.rawValue
    @AppStorage(SettingsNavigation.shortcutKey) private var selectedShortcutRaw = ""
    @AppStorage(SettingsNavigation.addShortcutKey) private var showingAddSheet = false
    @State private var hasOpenedConnection = false
    @State private var search = ""
    @State private var shortcutPendingDeletion: EntityShortcut?
    @State private var confirmingWidgetDeletion = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var previousContentDestination: SettingsDestination = .shortcuts

    let updateWindowTitle: (String) -> Void

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 164, ideal: 220)
        } detail: {
            detail
                .navigationTitle(windowTitle)
                .toolbar {
                    if destination.isSettingsTab {
                        ToolbarItem(placement: .navigation) {
                            Button {
                                navigate(to: previousContentDestination)
                            } label: {
                                Label("Retour", systemImage: "chevron.left")
                            }
                            .help("Revenir aux raccourcis")
                        }
                    } else {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                showingAddSheet = true
                            } label: {
                                Label("Ajouter", systemImage: "plus")
                            }
                            .help("Ajouter un widget ou une entité")
                            .keyboardShortcut("n")
                        }
                        if let selectedShortcut, destination == .shortcuts {
                            ToolbarItem(placement: .automatic) {
                                Button {
                                    requestDeleteShortcut(selectedShortcut)
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                                .help("Supprimer le raccourci")
                            }
                        } else if destination == .energy {
                            ToolbarItem(placement: .automatic) {
                                Button {
                                    confirmingWidgetDeletion = true
                                } label: {
                                    Label("Supprimer", systemImage: "trash")
                                }
                                .help("Supprimer le widget Énergie")
                            }
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: 720, idealWidth: 820, minHeight: 540, idealHeight: 560)
        .onChange(of: windowTitle, initial: true) { _, title in updateWindowTitle(title) }
        .task { updateWindowTitle(windowTitle) }
        .onChange(of: destination, initial: true) { _, destination in
            if destination == .connection { hasOpenedConnection = true }
            if destination == .energy { search = "" }
            if destination.isSettingsTab {
                lastSettingsTab = destination.rawValue
                columnVisibility = .detailOnly
            } else {
                previousContentDestination = destination
                columnVisibility = .all
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .haDiscardConnectionDraft)) { _ in
            search = ""
        }
        .onChange(of: selectedShortcutRaw) { _, newValue in
            if let id = UUID(uuidString: newValue),
               model.shortcuts.contains(where: { $0.id == id }),
               !visibleShortcuts.contains(where: { $0.id == id }) {
                search = ""
            }
        }
        .sheet(isPresented: $showingAddSheet, onDismiss: { updateWindowTitle(windowTitle) }) {
            AddShortcutView()
        }
        .confirmationDialog(
            "Supprimer ce raccourci ?",
            isPresented: deletionConfirmationBinding,
            presenting: shortcutPendingDeletion
        ) { shortcut in
            Button("Supprimer", role: .destructive) {
                deleteShortcut(shortcut, from: visibleShortcuts, selectedID: selectedShortcut?.id)
            }
            Button("Annuler", role: .cancel) {}
        } message: { shortcut in
            Text("« \(shortcutDisplayName(shortcut)) » sera retiré de la barre des menus.")
        }
        .alert("Supprimer le widget Énergie ?", isPresented: $confirmingWidgetDeletion) {
            Button("Supprimer", role: .destructive) {
                var widget = model.configuration.energyWidget
                widget.isEnabled = false
                model.updateEnergyWidget(widget)
                navigate(to: .shortcuts)
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Le widget sera retiré de la barre des menus.")
        }
    }

    private var sidebar: some View {
        sidebarList
            .listStyle(.sidebar)
            .searchable(text: $search, placement: .sidebar, prompt: "Rechercher")
            .onDeleteCommand {
                if destination == .energy {
                    confirmingWidgetDeletion = true
                } else if destination == .shortcuts, let selectedShortcut {
                    requestDeleteShortcut(selectedShortcut)
                }
            }
            .safeAreaInset(edge: .bottom, alignment: HorizontalAlignment.leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        moveButton(destination == .shortcuts ? selectedShortcut : nil, direction: -1)
                        moveButton(destination == .shortcuts ? selectedShortcut : nil, direction: 1)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)

                    SidebarFooter(
                        isInSettings: destination.isSettingsTab,
                        openSettings: { navigate(to: lastSettingsDestination) }
                    )
                }
            }
    }

    private var sidebarList: some View {
        let primaryID = model.configuration.showStateInMenuBar ? model.primaryShortcut?.id : nil
        return List(selection: Binding<SidebarSelection?>(
            get: {
                switch destination {
                case .energy: .energy
                case .shortcuts: selectedShortcut.map { .shortcut($0.id) }
                default: nil
                }
            },
            set: { selection in
                switch selection {
                case .energy:
                    navigate(to: .energy)
                case .shortcut(let id):
                    selectedShortcutRaw = id.uuidString
                    navigate(to: .shortcuts)
                case nil: break
                }
            }
        )) {
            if model.configuration.energyWidget.isEnabled,
               query.isEmpty || "Énergie".localizedStandardContains(query) {
                Section("Widgets") {
                    Label("Énergie", systemImage: "bolt.circle")
                        .tag(SidebarSelection.energy)
                        .contextMenu {
                            Button(role: .destructive) {
                                confirmingWidgetDeletion = true
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                }
            }
            Section("Raccourcis") {
                ForEach(visibleShortcuts) { shortcut in
                    ShortcutListLabel(shortcut: shortcut, isPrimary: shortcut.id == primaryID)
                        .tag(SidebarSelection.shortcut(shortcut.id))
                        .moveDisabled(!query.isEmpty)
                        .contextMenu {
                            moveButton(shortcut, direction: -1)
                            moveButton(shortcut, direction: 1)
                            Divider()
                            Button(role: .destructive) {
                                requestDeleteShortcut(shortcut)
                            } label: {
                                Label("Supprimer", systemImage: "trash")
                            }
                        }
                }
                .onMove { source, destination in
                    guard query.isEmpty else { return }
                    model.moveShortcuts(from: source, to: destination)
                }
            }
        }
    }

    private var detail: some View {
        VStack(spacing: 0) {
            if destination.isSettingsTab {
                settingsTabs
                    .padding(12)
                Divider()
            }
            ZStack {
                // Keep an unfinished connection draft while navigating.
                if destination == .connection || hasOpenedConnection {
                    ConnectionSettingsView()
                        .opacity(destination == .connection ? 1 : 0)
                        .disabled(destination != .connection)
                        .accessibilityHidden(destination != .connection)
                }
                switch destination {
                case .shortcuts:
                    if let selectedShortcut {
                        ShortcutEditorView(shortcut: selectedShortcut)
                            .id(selectedShortcut.id)
                    } else if model.shortcuts.isEmpty {
                        ContentUnavailableView {
                            Label("Aucun raccourci", systemImage: "square.grid.2x2")
                        } description: {
                            Text("Ajoutez un widget ou une entité à la barre des menus.")
                        } actions: {
                            Button("Ajouter…") { showingAddSheet = true }
                                .modifier(WindowActionButtonStyle(prominent: true))
                        }
                    } else {
                        ContentUnavailableView.search(text: search)
                    }
                case .connection: EmptyView()
                case .general: GeneralSettingsView()
                case .energy: EnergyWidgetEditorView()
                case .about: AboutView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var selectedShortcut: EntityShortcut? {
        let shortcuts = visibleShortcuts
        let savedSelection = UUID(uuidString: selectedShortcutRaw)
        return shortcuts.first(where: { $0.id == savedSelection }) ?? shortcuts.first
    }

    private var windowTitle: String {
        switch destination {
        case .shortcuts: selectedShortcut.map(shortcutDisplayName) ?? "Raccourcis"
        case .energy: "Énergie"
        case .connection, .general, .about: "Réglages"
        }
    }

    private var destination: SettingsDestination {
        if selectedDestinationRaw == "updates" { return .about }
        let destination = SettingsDestination(rawValue: selectedDestinationRaw) ?? .shortcuts
        if destination == .energy && !model.configuration.energyWidget.isEnabled { return .shortcuts }
        return destination
    }

    private var lastSettingsDestination: SettingsDestination {
        guard let saved = SettingsDestination(rawValue: lastSettingsTab), saved.isSettingsTab else {
            return .connection
        }
        return saved
    }

    private func navigate(to destination: SettingsDestination) {
        selectedDestinationRaw = destination.rawValue
    }

    private var settingsTabs: some View {
        Picker("Rubrique des réglages", selection: Binding(get: { destination }, set: navigate)) {
            Text("Connexion").tag(SettingsDestination.connection)
            Text("Général").tag(SettingsDestination.general)
            Text("À propos").tag(SettingsDestination.about)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }

    private var query: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var visibleShortcuts: [EntityShortcut] {
        let query = query
        guard !query.isEmpty else { return model.shortcuts }
        return model.shortcuts.filter {
            $0.entityID.localizedStandardContains(query)
                || shortcutDisplayName($0).localizedStandardContains(query)
        }
    }

    private func moveButton(_ shortcut: EntityShortcut?, direction: Int) -> some View {
        let title = direction < 0 ? "Monter le raccourci" : "Descendre le raccourci"
        let index = shortcut.flatMap { model.shortcuts.firstIndex(of: $0) }
        let canMove = query.isEmpty && index.map { model.shortcuts.indices.contains($0 + direction) } == true
        return Button {
            if let shortcut { model.moveShortcut(id: shortcut.id, direction: direction) }
        } label: {
            Label(title, systemImage: direction < 0 ? "arrow.up" : "arrow.down")
        }
        .disabled(!canMove)
        .help(query.isEmpty ? title : "Effacez la recherche pour réordonner les raccourcis")
        .accessibilityLabel(title)
    }

    private var deletionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { shortcutPendingDeletion != nil },
            set: { if !$0 { shortcutPendingDeletion = nil } }
        )
    }

    private func requestDeleteShortcut(_ shortcut: EntityShortcut) {
        shortcutPendingDeletion = shortcut
    }

    private func shortcutDisplayName(_ shortcut: EntityShortcut) -> String {
        shortcut.trimmedName ?? model.state(for: shortcut.entityID)?.friendlyName ?? shortcut.entityID
    }

    private func deleteShortcut(_ shortcut: EntityShortcut, from visible: [EntityShortcut], selectedID: UUID?) {
        shortcutPendingDeletion = nil
        guard let index = visible.firstIndex(where: { $0.id == shortcut.id }) else { return }
        if selectedID == shortcut.id {
            let nextIndex = index + 1 < visible.count ? index + 1 : index - 1
            selectedShortcutRaw = visible.indices.contains(nextIndex) ? visible[nextIndex].id.uuidString : ""
        }
        model.removeShortcut(id: shortcut.id)
    }
}

private enum SidebarSelection: Hashable {
    case shortcut(UUID)
    case energy
}

enum SettingsDestination: String {
    case shortcuts, connection, general, energy, about

    var isSettingsTab: Bool {
        switch self {
        case .connection, .general, .about: true
        case .shortcuts, .energy: false
        }
    }
}

enum SettingsNavigation {
    static let destinationKey = "settings.selectedDestination"
    static let settingsTabKey = "settings.lastTab"
    static let shortcutKey = "settings.selectedShortcut"
    static let addShortcutKey = "settings.addShortcutPresented"

    static func show(_ destination: SettingsDestination, shortcutID: UUID? = nil) {
        if let shortcutID {
            UserDefaults.standard.set(shortcutID.uuidString, forKey: shortcutKey)
        }
        UserDefaults.standard.set(destination.rawValue, forKey: destinationKey)
    }

    static func showAddShortcut() {
        show(.shortcuts)
        UserDefaults.standard.set(true, forKey: addShortcutKey)
    }
}

private struct SidebarFooter: View {
    @Environment(AppModel.self) private var model
    let isInSettings: Bool
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            preferencesButton
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                Circle()
                    .fill(model.connectionStatus.isConnected ? Color.green : Color.red)
                    .frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text(model.connectionStatus.isConnected ? "Connecté" : "Déconnecté")
                    .font(.caption)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(.primary)
            .help(model.connectionStatus.title)
            .accessibilityElement(children: .combine)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var preferencesButton: some View {
        let button = Button(action: openSettings) {
            Label("Réglages", systemImage: "gearshape")
        }
        .labelStyle(.iconOnly)
        .controlSize(.large)
        .buttonBorderShape(.circle)
        .keyboardShortcut(",")
        .help("Réglages (⌘,)")
        .accessibilityLabel("Réglages")
        .accessibilityAddTraits(isInSettings ? .isSelected : [])

        if #available(macOS 26.0, *) {
            button.buttonStyle(.glass(.regular.tint(isInSettings ? Color.accentColor.opacity(0.18) : nil)))
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

private struct WindowActionButtonStyle: ViewModifier {
    var prominent = false
    var selected = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else if selected {
                content.buttonStyle(.glass(.regular.tint(Color.accentColor.opacity(0.18))))
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else if selected {
            content.buttonStyle(.bordered)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

private struct ConnectionSettingsView: View {
    @Environment(AppModel.self) private var model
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
            Section("Serveur") {
                Picker("Connexion", selection: $draft.connectionMode) {
                    ForEach(ConnectionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                if draft.connectionMode != .remoteOnly {
                    TextField("Adresse locale", text: $draft.localURL, prompt: Text("http://homeassistant.local:8123"))
                        .textContentType(.URL)
                }
                if draft.connectionMode != .localOnly {
                    TextField("Adresse distante", text: $draft.remoteURL, prompt: Text("https://…"))
                        .textContentType(.URL)
                }
                if draft.connectionMode != .localOnly,
                   let remote = draft.normalizedRemoteURL, remote.scheme != "https" {
                    Label("Utilisez une adresse HTTPS pour l’accès distant.", systemImage: "exclamationmark.triangle.fill")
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

            if draft.connectionMode != .remoteOnly && draft.normalizedLocalURL?.scheme == "http" {
                Section("Accès local en HTTP") {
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
                    Label(localHTTPNotice, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                DisclosureGroup("Options avancées") {
                    Picker("Délai de réponse maximal", selection: $draft.requestTimeout) {
                        ForEach([3.0, 5, 10, 15], id: \.self) { seconds in
                            Text("\(Int(seconds)) secondes").tag(seconds)
                        }
                    }
                    if let url = model.activeURL {
                        LabeledContent("Adresse active", value: url.absoluteString)
                    }
                    if let updated = model.lastSuccessfulUpdateTitle {
                        LabeledContent("Dernière mise à jour", value: updated)
                    }
                    Button("Reconnecter Home Assistant") { model.reconnect() }
                        .disabled(!model.isConfigured || model.connectionStatus == .connecting)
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
        var merged = model.configuration
        merged.connectionMode = draft.connectionMode
        merged.localURL = draft.localURL
        merged.remoteURL = draft.remoteURL
        merged.requestTimeout = draft.requestTimeout
        merged.allowInsecureLocalHTTP = draft.allowInsecureLocalHTTP
        merged.trustedWiFiName = draft.trustedWiFiName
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
        if !draft.allowInsecureLocalHTTP || draft.trustedWiFiName.isEmpty {
            return "Pour utiliser cette adresse, indiquez le Wi-Fi sur lequel Home Assistant est joignable."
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
                Text("Tester la connexion")
            }
        }
        .modifier(WindowActionButtonStyle())
        .disabled(model.isTestingConnection || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var saveButton: some View {
        Button("Enregistrer") {
            saveConfiguration()
        }
        .modifier(WindowActionButtonStyle(prominent: true))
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

private struct ShortcutCategoryManagerView: View {
    @Environment(AppModel.self) private var model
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
    @Environment(AppModel.self) private var model
    let shortcut: EntityShortcut
    let isPrimary: Bool

    var body: some View {
        let state = model.state(for: shortcut.entityID)
        let name = shortcut.trimmedName ?? state?.friendlyName ?? shortcut.entityID
        Group {
            if shortcut.showsIcon {
                Label(name, systemImage: validatedSymbol(EntityPresentation.symbol(for: state, shortcut: shortcut)))
            } else {
                Text(name)
            }
        }
        .lineLimit(1)
        .help(name)
        .accessibilityValue(isPrimary ? "Utilisé dans la barre des menus" : "")
    }
}

private struct ShortcutEditorView: View {
    @Environment(AppModel.self) private var model
    @State private var draft: EntityShortcut
    init(shortcut: EntityShortcut) {
        _draft = State(initialValue: shortcut)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Identifiant") {
                    Text(draft.entityID)
                        .textSelection(.enabled)
                }
                TextField("Nom affiché", text: $draft.customName, prompt: Text(entityState?.friendlyName ?? draft.entityID))
                Toggle("Épingler dans la barre des menus", isOn: pinBinding)
            }

            Section("Contrôle") {
                Picker("Mode", selection: $draft.displayMode) {
                    ForEach(displayedDisplayModes) { mode in
                        Text(displayModeTitle(mode) + (supportedDisplayModes.contains(mode) ? "" : " — à vérifier"))
                            .tag(mode)
                    }
                }
                .disabled(capabilitiesArePending || hasIncompleteCustomService)
                if isLightEntity, draft.displayMode != .statusOnly,
                   !draft.hasCustomService, !lightExplicitlyHasNoColor {
                    Toggle(
                        "Afficher le contrôle de couleur",
                        isOn: lightColorControlBinding
                    )
                    .help(lightColorControlHelp)
                }

                if capabilitiesArePending {
                    Label("Capacités en attente de Home Assistant", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Apparence") {
                Picker("Icône", selection: $draft.iconMode) {
                    ForEach(ShortcutIconMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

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
            }

            Section {
                DisclosureGroup("Options avancées") {
                    if isNumericState {
                        Picker("Chiffres après la virgule", selection: decimalPlacesBinding) {
                            Text("Automatique").tag(Int?.none)
                            ForEach(0...6, id: \.self) { places in
                                Text(places == 0 ? "Aucun" : "\(places)").tag(Int?.some(places))
                            }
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
            }
        }
        .formStyle(.grouped)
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

    private var pinBinding: Binding<Bool> {
        Binding(
            get: { isPinnedInMenuBar },
            set: { pinned in
                if pinned {
                    model.showShortcutInMenuBar(draft.id)
                } else if isPinnedInMenuBar {
                    model.setPrimaryShortcut(nil)
                }
            }
        )
    }

    private var previewSymbol: String {
        if let icon = draft.trimmedIcon { return icon }
        return EntityPresentation.symbol(for: model.state(for: draft.entityID), shortcut: draft)
    }

    private var isPinnedInMenuBar: Bool {
        model.primaryShortcutID == draft.id
    }

    private var entityState: EntityState? {
        model.state(for: draft.entityID)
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

    private var isNumericState: Bool {
        guard let raw = model.state(for: draft.entityID)?.state,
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
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var manualEntityID = ""
    @State private var manualMessage: String?
    @State private var manualMessageIsError = false
    @State private var availableEntities: [EntityCatalogItem] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Widgets") {
                    Button {
                        var widget = model.configuration.energyWidget
                        widget.isEnabled = true
                        model.updateEnergyWidget(widget)
                        SettingsNavigation.show(.energy)
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bolt.circle")
                                .frame(width: 22)
                                .foregroundStyle(.tint)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Énergie")
                                Text("Production solaire, consommation et batterie")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if model.configuration.energyWidget.isEnabled {
                                Text("Configurer")
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "plus.circle")
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.configuration.energyWidget.isEnabled
                        ? "Configurer le widget Énergie" : "Ajouter le widget Énergie")
                }

                Section("Entités") {
                    if model.isLoadingEntityCatalog && model.allEntities.isEmpty {
                        ProgressView("Chargement des entités…")
                            .controlSize(.small)
                            .padding(.vertical, 8)
                    } else if availableEntities.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(emptyCatalogTitle, systemImage: emptyCatalogSymbol)
                                .font(.headline)
                            Text(emptyCatalogMessage)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    } else {
                        if let error = model.entityCatalogError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(availableEntities) { entity in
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
            .navigationTitle("Ajouter")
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
    @Environment(AppModel.self) private var model
    @State private var showsFooterPicker = false

    var body: some View {
        Form {
            Section("Démarrage") {
                Toggle("Ouvrir HA Tray à l’ouverture de session", isOn: launchAtLoginBinding)
            }

            Section {
                Toggle("Afficher l’état du raccourci dans la barre des menus", isOn: menuBarStateBinding)
            } header: {
                Text("Icône de la barre des menus")
            }

            Section {
                Toggle("Regrouper les raccourcis par pièce et par type", isOn: categoryBinding)
                if model.configuration.categoryViewEnabled {
                    LabeledContent("Température et humidité par pièce") {
                        HStack(spacing: 10) {
                            let count = model.configuration.categoryFooterSensorEntityIDs.count
                            if count > 0 {
                                Text("\(count) sélectionnés")
                                    .foregroundStyle(.secondary)
                            }
                            Button("Choisir…") { showsFooterPicker = true }
                        }
                    }
                }
            } header: {
                Text("Panneau du menu")
            }

            Section {
                DisclosureGroup("Fréquence d’actualisation") {
                    Picker("Mode", selection: updateModeBinding) {
                        ForEach(StateUpdateMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if model.configuration.stateUpdateMode == .periodic {
                        Picker("Intervalle", selection: updateIntervalBinding) {
                            timeOptions([5, 10, 30, 60, 300], current: model.configuration.stateUpdateInterval)
                        }
                    } else {
                        Picker("Délai maximal de reconnexion", selection: fallbackIntervalBinding) {
                            timeOptions([30, 60, 120, 300], current: model.configuration.fallbackRefreshInterval)
                        }
                    }
                }
            } header: {
                Text("Synchronisation")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
        .sheet(isPresented: $showsFooterPicker) {
            SettingsSensorPicker(mode: .roomFooters, selection: model.configuration.categoryFooterSensorEntityIDs) {
                model.updateCategoryFooterSensorEntityIDs($0)
            }
        }
    }

    private func timeOptions(_ values: [Double], current: Double) -> some View {
        let options = values.contains(current) ? values : (values + [current]).sorted()
        return ForEach(options, id: \.self) { seconds in
            Text(Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide)))
                .tag(seconds)
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { model.configuration.launchAtLogin }, set: { model.updateLaunchAtLoginPreference($0) })
    }

    private var menuBarStateBinding: Binding<Bool> {
        Binding(get: { model.configuration.showStateInMenuBar }, set: {
            model.updateInterfacePreference(\.showStateInMenuBar, value: $0)
        })
    }

    private var categoryBinding: Binding<Bool> {
        Binding(get: { model.configuration.categoryViewEnabled }, set: { model.updateCategoryViewEnabled($0) })
    }

    private var fallbackIntervalBinding: Binding<Double> {
        Binding(get: { model.configuration.fallbackRefreshInterval }, set: { model.updateFallbackRefreshInterval($0) })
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
}

private struct AboutView: View {
    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("HA Tray")
                            .font(.title2.weight(.semibold))
                        Text("macOS 14 ou ultérieur · Apple silicon")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link("Code source", destination: GitHubReleases.releasesURL.deletingLastPathComponent())
                }
                .padding(.vertical, 4)
            }

            UpdateSettingsSections()

            Section {
                Link("Documentation Home Assistant", destination: URL(string: "https://www.home-assistant.io/")!)
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }
}
