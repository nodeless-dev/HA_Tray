import AppKit
import HomeAssistantCore
import SwiftUI

struct MenuBarContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openHASettings) private var openSettings
    @Environment(\.dismiss) private var dismiss
    @State private var shortcutPendingDeletion: EntityShortcut?
    @State private var selectedCategoryID: String?
    @State private var expandedLightShortcutID: UUID?
    @State private var expandedClimateShortcutID: UUID?
    @State private var hoveredCategoryID: String?
    @State private var statusClickMonitor: Any?

    var body: some View {
        // MenuBarExtra(.window) owns the outer material, vibrancy and corner
        // geometry. Keeping this root transparent makes the panel match the
        // native macOS menu-bar surface on every supported appearance.
        panelContent
            .confirmationDialog(
                "Supprimer ce raccourci ?",
                isPresented: deletionConfirmationBinding,
                presenting: shortcutPendingDeletion
            ) { shortcut in
                Button("Supprimer", role: .destructive) {
                    shortcutPendingDeletion = nil
                    model.removeShortcut(id: shortcut.id)
                }
                Button("Annuler", role: .cancel) {}
            } message: { shortcut in
                Text("« \(shortcutDisplayName(shortcut)) » sera retiré de la barre des menus.")
            }
            .onAppear {
                guard statusClickMonitor == nil else { return }
                statusClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    guard StatusItemLocation.shared.containsMouse() else { return event }
                    dismiss()
                    return nil
                }
            }
            .onDisappear {
                if let statusClickMonitor {
                    NSEvent.removeMonitor(statusClickMonitor)
                    self.statusClickMonitor = nil
                }
                // A native submenu always reopens at its root. Mirror that
                // convention when the MenuBarExtra window is dismissed.
                selectedCategoryID = nil
                expandedLightShortcutID = nil
                expandedClimateShortcutID = nil
            }
            .onExitCommand {
                if selectedCategoryID != nil {
                    selectedCategoryID = nil
                } else {
                    dismiss()
                }
            }
            .onChange(of: expandedLightShortcutID) { _, expandedID in
                if expandedID != nil {
                    expandedClimateShortcutID = nil
                }
            }
            .onChange(of: expandedClimateShortcutID) { _, expandedID in
                if expandedID != nil {
                    expandedLightShortcutID = nil
                }
            }
    }

    private var panelContent: some View {
        VStack(spacing: 0) {
            let widget = model.configuration.energyWidget
            if model.isConfigured, widget.isEnabled {
                MenuEnergyWidget(configuration: widget) {
                    SettingsNavigation.show(.energy)
                    presentSettings()
                }

                if !model.shortcuts.isEmpty { sectionDivider }
            }

            Group {
                if !model.isConfigured {
                    onboarding
                } else if model.shortcuts.isEmpty {
                    if !widget.isEnabled { emptyShortcuts }
                } else {
                    shortcutContent
                }
            }

            if let error = model.lastError {
                sectionDivider
                errorBanner(error)
            }

            sectionDivider
            footer
        }
        .frame(width: 260)
        // MenuBarExtra can otherwise retain the largest height previously
        // proposed by a ScrollView. Always publish the current ideal height.
        .fixedSize(horizontal: false, vertical: true)
        .background(MenuContentSizeSynchronizer())
    }

    private var onboarding: some View {
        VStack(spacing: 14) {
            Image(systemName: "house.and.flag.fill")
                .font(.system(size: 36))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.blue)

            VStack(spacing: 5) {
                Text("Connectez Home Assistant")
                    .font(.headline)
                Text("Indiquez vos adresses locale et distante, puis un jeton d’accès longue durée.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                SettingsNavigation.show(.connection)
                presentSettings()
            } label: {
                Label("Ouvrir les réglages", systemImage: "slider.horizontal.3")
            }
            .modifier(MenuProminentButtonStyle())
        }
        .padding(26)
    }

    private var emptyShortcuts: some View {
        VStack(spacing: 12) {
            Image(systemName: "square.grid.2x2")
                .font(.system(size: 32))
                .foregroundStyle(.secondary)
            Text("Aucun raccourci")
                .font(.headline)
            Text("Ajoutez les entités à afficher ou contrôler dans la rubrique Raccourcis.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                SettingsNavigation.showAddShortcut()
                presentSettings()
            } label: {
                Label("Ajouter une entité", systemImage: "plus")
            }
            .modifier(MenuProminentButtonStyle())
        }
        .padding(26)
    }

    private var shortcutContent: some View {
        rootShortcutContent
        .background {
            AdjacentMenuPanelPresenter(
                isPresented: selectedCategory != nil,
                content: AnyView(
                    Group {
                        if selectedCategoryID != nil {
                            selectedCategoryPanelContent
                        }
                    }
                        .frame(width: 260)
                        .fixedSize(horizontal: false, vertical: true)
                        .onExitCommand {
                            selectedCategoryID = nil
                        }
                ),
                onDismiss: {
                    selectedCategoryID = nil
                    expandedLightShortcutID = nil
                    expandedClimateShortcutID = nil
                }
            )
            .frame(width: 0, height: 0)
        }
        .onChange(of: visibleCategories.map(\.id)) { _, categoryIDs in
            if let selectedCategoryID, !categoryIDs.contains(selectedCategoryID) {
                self.selectedCategoryID = nil
            }
        }
        .onChange(of: model.shortcuts) { _, _ in
            if let selectedCategoryID,
               categoryShortcutCount(selectedCategoryID) == 0 {
                self.selectedCategoryID = nil
            }
        }
    }

    private var rootShortcutContent: some View {
        VStack(spacing: 0) {
            if model.configuration.categoryViewEnabled, !visibleCategories.isEmpty {
                categoryRows
            } else {
                shortcutList(model.shortcuts)
            }
        }
    }

    private var categoryRows: some View {
        Group {
            if visibleCategories.count <= ReferenceMenuMetrics.maximumVisibleRows {
                VStack(spacing: 0) {
                    categoryRowItems(model.automaticMenuCategories.rooms)
                    if !model.automaticMenuCategories.rooms.isEmpty,
                       !model.automaticMenuCategories.entityTypes.isEmpty {
                        sectionDivider
                    }
                    categoryRowItems(model.automaticMenuCategories.entityTypes)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        categoryRowItems(visibleCategories)
                    }
                }
                .frame(
                    height: CGFloat(ReferenceMenuMetrics.maximumVisibleRows)
                        * ReferenceMenuMetrics.rowHeight
                )
            }
        }
    }

    @ViewBuilder
    private func categoryRowItems(_ categories: [AutomaticMenuCategory]) -> some View {
        ForEach(categories, id: \.id) { (category: AutomaticMenuCategory) in
            let isSelected = selectedCategoryID == category.id
            let isHovered = hoveredCategoryID == category.id
            let isHighlighted = isSelected || isHovered
            Button {
                selectedCategoryID = category.id
            } label: {
                HStack(spacing: 0) {
                    Group {
                        if let image = ReferenceMenuIcons.image(
                            named: ReferenceMenuIcons.name(for: category)
                        ) {
                            Image(nsImage: image)
                                .resizable()
                                .renderingMode(.template)
                                .scaledToFit()
                        } else {
                            Image(systemName: validatedSymbol(category.symbol))
                                .resizable()
                                .scaledToFit()
                        }
                    }
                    .frame(width: 14, height: 14)

                    Color.clear
                        .frame(width: ReferenceMenuMetrics.contentInset)

                    Text(category.title)
                        .font(.system(size: 13, weight: .regular))
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Group {
                        if let image = ReferenceMenuIcons.image(named: "caret-right") {
                            Image(nsImage: image)
                                .resizable()
                                .renderingMode(.template)
                                .scaledToFit()
                        } else {
                            Image(systemName: "chevron.right")
                                .resizable()
                                .scaledToFit()
                        }
                    }
                        .foregroundStyle(
                            isHighlighted
                                ? Color(nsColor: .selectedMenuItemTextColor)
                                : Color.secondary
                        )
                        .frame(width: 12, height: 12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: ReferenceMenuMetrics.rowHeight)
                .padding(.horizontal, ReferenceMenuMetrics.contentInset)
                .contentShape(Rectangle())
                .foregroundStyle(
                    isHighlighted
                        ? Color(nsColor: .selectedMenuItemTextColor)
                        : Color.primary
                )
                .background {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            isHighlighted
                                ? Color(nsColor: .selectedContentBackgroundColor)
                                : Color.clear
                        )
                }
                .padding(.horizontal, ReferenceMenuMetrics.outerInset)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                if hovering {
                    hoveredCategoryID = category.id
                } else if hoveredCategoryID == category.id {
                    hoveredCategoryID = nil
                }
            }
            .accessibilityLabel("Ouvrir la catégorie \(category.title)")

        }
    }

    @ViewBuilder
    private var selectedCategoryPanelContent: some View {
        if let category = selectedCategory {
            categoryContent(category)
        } else {
            EmptyView()
        }
    }

    private func categoryContent(_ category: AutomaticMenuCategory) -> some View {
        VStack(spacing: 0) {
            let members = categoryShortcuts(category.id)
            let footerStates = model.footerSensorStates(for: category)
            if members.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "square.grid.2x2")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("Aucun raccourci dans cette catégorie")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
            } else {
                shortcutList(members)
            }
            if !footerStates.isEmpty {
                sectionDivider
                CategorySensorSummaryView(states: footerStates)
            }
        }
    }

    private func heroShortcut(_ shortcut: EntityShortcut) -> some View {
        HeroShortcutView(
            shortcut: shortcut,
            state: model.state(for: shortcut.entityID),
            isBusy: model.busyEntityIDs.contains(shortcut.entityID),
            isConnected: model.connectionStatus.isConnected && model.activeURL != nil,
            expandedLightShortcutID: $expandedLightShortcutID,
            expandedClimateShortcutID: $expandedClimateShortcutID,
            action: { desiredState in
                model.performAction(for: shortcut, desiredState: desiredState)
            },
            serviceAction: { call in
                model.performServiceCall(call, for: shortcut)
            }
        )
        .contextMenu { shortcutContextMenu(shortcut, showsMenuBarAction: false) }
    }

    private func shortcutList(_ listedShortcuts: [EntityShortcut]) -> some View {
        Group {
            if listedShortcuts.count <= ReferenceMenuMetrics.maximumVisibleRows {
                VStack(spacing: 0) {
                    shortcutRows(listedShortcuts)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        shortcutRows(listedShortcuts)
                    }
                }
                .frame(
                    height: CGFloat(ReferenceMenuMetrics.maximumVisibleRows)
                        * ReferenceMenuMetrics.rowHeight
                )
            }
        }
    }

    @ViewBuilder
    private func shortcutRows(_ listedShortcuts: [EntityShortcut]) -> some View {
        ForEach(listedShortcuts) { shortcut in
            ShortcutRowView(
                shortcut: shortcut,
                state: model.state(for: shortcut.entityID),
                isBusy: model.busyEntityIDs.contains(shortcut.entityID),
                isConnected: model.connectionStatus.isConnected && model.activeURL != nil,
                expandedLightShortcutID: $expandedLightShortcutID,
                expandedClimateShortcutID: $expandedClimateShortcutID,
                action: { desiredState in
                    model.performAction(for: shortcut, desiredState: desiredState)
                },
                serviceAction: { call in
                    model.performServiceCall(call, for: shortcut)
                }
            )
            .contextMenu { shortcutContextMenu(shortcut, showsMenuBarAction: true) }
        }
    }

    @ViewBuilder
    private func shortcutContextMenu(
        _ shortcut: EntityShortcut,
        showsMenuBarAction: Bool
    ) -> some View {
        Button {
            SettingsNavigation.show(.shortcuts, shortcutID: shortcut.id)
            presentSettings()
        } label: {
            Label("Modifier le raccourci…", systemImage: "slider.horizontal.3")
        }

        if showsMenuBarAction {
            Button {
                model.showShortcutInMenuBar(shortcut.id)
            } label: {
                Label("Afficher dans la barre des menus", systemImage: "menubar.rectangle")
            }
            .disabled(
                model.primaryShortcutID == shortcut.id
                    && model.configuration.showStateInMenuBar
            )
        }

        Divider()

        Button(role: .destructive) {
            shortcutPendingDeletion = shortcut
        } label: {
            Label("Supprimer le raccourci", systemImage: "trash")
        }
    }

    private var selectedCategory: AutomaticMenuCategory? {
        guard let selectedCategoryID else { return nil }
        return visibleCategories.first(where: { $0.id == selectedCategoryID })
    }

    private var visibleCategories: [AutomaticMenuCategory] {
        model.automaticMenuCategories.rooms + model.automaticMenuCategories.entityTypes
    }

    private func categoryShortcuts(_ categoryID: String) -> [EntityShortcut] {
        guard let category = visibleCategories.first(where: { $0.id == categoryID }) else { return [] }
        let memberIDs = Set(category.entityIDs)
        return model.shortcuts.filter { memberIDs.contains($0.entityID) }
    }

    private func categoryShortcutCount(_ categoryID: String) -> Int {
        categoryShortcuts(categoryID).count
    }

    private var deletionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { shortcutPendingDeletion != nil },
            set: { if !$0 { shortcutPendingDeletion = nil } }
        )
    }

    private func shortcutDisplayName(_ shortcut: EntityShortcut) -> String {
        shortcut.trimmedName ?? model.state(for: shortcut.entityID)?.friendlyName ?? shortcut.entityID
    }

    private func presentSettings() {
        // Let the system dismiss the MenuBarExtra window with its native
        // transition. Opening on the next main-actor turn avoids competing
        // AppKit/SwiftUI animations while keeping the settings window instant.
        dismiss()
        Task { @MainActor in
            await Task.yield()
            openSettings()
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.lastError = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fermer le message d’erreur")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.1))
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Button(action: presentSettings) {
                MenuCommandLabel("Réglages…", systemImage: "gearshape")
            }
            .buttonStyle(.plain)
            .help("Ouvrir les réglages")
            .accessibilityLabel("Ouvrir les réglages")

            sectionDivider

            Button {
                model.refresh()
            } label: {
                MenuCommandLabel("Actualiser", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .help("Actualiser")
            .accessibilityLabel("Actualiser les états")
            .disabled(!model.isConfigured || model.connectionStatus == .connecting)

            Button {
                model.quit()
            } label: {
                MenuCommandLabel("Quitter", systemImage: nil)
            }
            .buttonStyle(.plain)
            .help("Quitter HA Tray")
        }
    }

    private var sectionDivider: some View {
        ZStack {
            Divider()
                .padding(.horizontal, 12)
        }
        .frame(height: 9)
    }

}

private struct MenuCommandLabel: View {
    let title: String
    let systemImage: String?
    @State private var isHovered = false

    init(_ title: String, systemImage: String?) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let systemImage {
                    if let image = ReferenceMenuIcons.image(
                        named: systemImage == "gearshape" ? "gear" : "arrows-clockwise"
                    ) {
                        Image(nsImage: image)
                            .resizable()
                            .renderingMode(.template)
                            .scaledToFit()
                    } else {
                        Image(systemName: systemImage)
                            .resizable()
                            .scaledToFit()
                    }
                } else {
                    Color.clear
                }
            }
            .frame(width: 14, height: 14)

            Text(title)
                .font(.system(size: 13, weight: .regular))

            Spacer(minLength: 0)
        }
        .foregroundStyle(
            isHovered
                ? Color(nsColor: .selectedMenuItemTextColor)
                : Color.primary
        )
        .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .leading)
        .padding(.horizontal, ReferenceMenuMetrics.contentInset)
        .contentShape(Rectangle())
        .background {
            if isHovered {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: .selectedContentBackgroundColor))
            }
        }
        .padding(.horizontal, ReferenceMenuMetrics.outerInset)
        .onHover { isHovered = $0 }
    }
}

/// Compact room summary inspired by macOS' Home menus. Only sensors selected
/// in Settings reach this view; unavailable values are ignored.
private struct CategorySensorSummaryView: View {
    let states: [EntityState]

    var body: some View {
        HStack(spacing: 0) {
            if !temperatureValues.isEmpty {
                summary(
                    title: "Température",
                    value: temperatureSummary,
                    symbol: "thermometer.medium"
                )
            }
            if !humidityValues.isEmpty {
                summary(
                    title: "Humidité",
                    value: humiditySummary,
                    symbol: "humidity"
                )
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private func summary(title: String, value: String, symbol: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(width: 25)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var validStates: [EntityState] {
        states.filter { !$0.isUnavailable && Double($0.state)?.isFinite == true }
    }

    private var temperatureStates: [EntityState] {
        validStates.filter { $0.deviceClass == "temperature" }
    }

    private var temperatureValues: [Double] {
        temperatureStates.compactMap { Double($0.state) }.sorted()
    }

    private var humidityValues: [Double] {
        validStates
            .filter { $0.deviceClass == "humidity" }
            .compactMap { Double($0.state) }
            .sorted()
    }

    private var temperatureSummary: String {
        rangeSummary(
            temperatureValues,
            fractionDigits: 1,
            unit: temperatureStates.first?.unitOfMeasurement ?? "°C"
        )
    }

    private var humiditySummary: String {
        rangeSummary(humidityValues, fractionDigits: 0, unit: "%")
    }

    private func rangeSummary(
        _ values: [Double],
        fractionDigits: Int,
        unit: String
    ) -> String {
        guard let minimum = values.first, let maximum = values.last else { return "—" }
        let format: FloatingPointFormatStyle<Double> = .number
            .locale(.current)
            .grouping(.never)
            .precision(.fractionLength(fractionDigits))
        let value = minimum == maximum
            ? minimum.formatted(format)
            : "\(minimum.formatted(format))–\(maximum.formatted(format))"
        return "\(value)\u{00A0}\(unit)"
    }
}

private struct HeroShortcutView: View {
    let shortcut: EntityShortcut
    let state: EntityState?
    let isBusy: Bool
    let isConnected: Bool
    @Binding var expandedLightShortcutID: UUID?
    @Binding var expandedClimateShortcutID: UUID?
    let action: (Bool?) -> Void
    let serviceAction: (ServiceCall) -> Void

    private var tint: Color {
        shortcutTint(shortcut, state: state)
    }

    private var name: String {
        shortcut.trimmedName ?? state?.friendlyName ?? shortcut.entityID
    }

    private var formattedState: String {
        EntityPresentation.formattedState(state, decimalPlaces: shortcut.decimalPlaces)
    }

    @ViewBuilder
    var body: some View {
        if let state, let light = lightControl {
            LightShortcutView(
                shortcut: shortcut,
                state: state,
                light: light,
                isBusy: isBusy,
                isConnected: isConnected,
                tint: tint,
                isProminent: true,
                expandedLightShortcutID: $expandedLightShortcutID,
                serviceAction: serviceAction
            )
        } else if usesCompactPresentation {
            ShortcutRowView(
                shortcut: shortcut,
                state: state,
                isBusy: isBusy,
                isConnected: isConnected,
                expandedLightShortcutID: $expandedLightShortcutID,
                expandedClimateShortcutID: $expandedClimateShortcutID,
                action: action,
                serviceAction: serviceAction
            )
        } else {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 12) {
                    Text(name)
                        .font(.headline)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if showsBatteryBadge {
                        BatteryBadge(level: EntityPresentation.batteryLevel(for: state))
                    }

                    if shortcut.showsIcon {
                        Image(systemName: validatedSymbol(EntityPresentation.symbol(for: state, shortcut: shortcut)))
                            .font(.system(size: 25, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(state?.isUnavailable == true ? Color.secondary : tint)
                            .accessibilityHidden(true)
                    }
                }

                if controlReplacesState {
                    shortcutControl
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if controlKind == .status {
                    heroStateLabel(fixedHorizontal: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 12) {
                            heroStateLabel(fixedHorizontal: true)
                            Spacer(minLength: 0)
                            shortcutControl
                        }

                        VStack(alignment: .leading, spacing: 9) {
                            heroStateLabel(fixedHorizontal: false)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            shortcutControl
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
        }
    }

    private var shortcutControl: some View {
        ShortcutControlView(
            shortcut: shortcut,
            state: state,
            isBusy: isBusy,
            isConnected: isConnected,
            tint: tint,
            isProminent: true,
            isMenuHighlighted: false,
            action: action,
            serviceAction: serviceAction
        )
    }

    private func heroStateLabel(fixedHorizontal: Bool) -> some View {
        Text(formattedState)
            .font(.system(.largeTitle, design: .rounded, weight: .regular))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .help(formattedState)
            .fixedSize(horizontal: fixedHorizontal, vertical: false)
    }

    private var controlReplacesState: Bool {
        if case .selection = controlKind {
            return true
        }
        return false
    }

    private var controlKind: EntityControlKind {
        EntityPresentation.controlKind(for: state, shortcut: shortcut)
    }

    private var lightControl: LightControlState? {
        guard case .light(let light) = controlKind else { return nil }
        return light
    }

    private var usesCompactPresentation: Bool {
        guard let domain = state?.domain else { return false }
        return domain == "climate" || domain == "sensor" || domain == "binary_sensor"
    }

    private var showsBatteryBadge: Bool {
        switch shortcut.batteryDisplayMode {
        case .automatic:
            EntityPresentation.batteryLevel(for: state) != nil
        case .shown:
            true
        case .hidden:
            false
        }
    }
}

private struct ShortcutRowView: View {
    let shortcut: EntityShortcut
    let state: EntityState?
    let isBusy: Bool
    let isConnected: Bool
    @Binding var expandedLightShortcutID: UUID?
    @Binding var expandedClimateShortcutID: UUID?
    let action: (Bool?) -> Void
    let serviceAction: (ServiceCall) -> Void
    @State private var isHovered = false

    private var tint: Color {
        shortcutTint(shortcut, state: state)
    }

    @ViewBuilder
    var body: some View {
        if let state, let light = lightControl {
            LightShortcutView(
                shortcut: shortcut,
                state: state,
                light: light,
                isBusy: isBusy,
                isConnected: isConnected,
                tint: tint,
                isProminent: false,
                expandedLightShortcutID: $expandedLightShortcutID,
                serviceAction: serviceAction
            )
        } else if let state, let climate = climateControl {
            InlineClimateShortcutView(
                shortcut: shortcut,
                state: state,
                climate: climate,
                isBusy: isBusy,
                isConnected: isConnected,
                expandedClimateShortcutID: $expandedClimateShortcutID,
                serviceAction: serviceAction
            )
        } else {
            HStack(spacing: 0) {
                Group {
                    if shortcut.showsIcon {
                        ReferenceEntityIcon(
                            state: state,
                            shortcut: shortcut,
                            color: rowPrimaryForeground
                        )
                    } else {
                        Color.clear
                    }
                }
                .frame(
                    width: ReferenceMenuMetrics.iconSize,
                    height: ReferenceMenuMetrics.iconSize
                )

                Color.clear
                    .frame(width: ReferenceMenuMetrics.contentInset)

                Text(shortcut.trimmedName ?? state?.friendlyName ?? shortcut.entityID)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(rowPrimaryForeground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)

                Spacer(minLength: 4)

                HStack(spacing: ReferenceMenuMetrics.contentInset) {
                    if showsBatteryBadge {
                        BatteryBadge(level: EntityPresentation.batteryLevel(for: state))
                    }

                    if usesTrailingState && !batteryReplacesState {
                        Text(formattedState)
                            .font(.system(size: 11, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(rowSecondaryForeground)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(
                                width: ReferenceMenuMetrics.trailingStateWidth,
                                alignment: .trailing
                            )
                            .help(formattedState)
                    }

                    ShortcutControlView(
                        shortcut: shortcut,
                        state: state,
                        isBusy: isBusy,
                        isConnected: isConnected,
                        tint: tint,
                        isProminent: false,
                        isMenuHighlighted: isHovered,
                        action: action,
                        serviceAction: serviceAction
                    )
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(
                maxWidth: .infinity,
                minHeight: ReferenceMenuMetrics.rowHeight,
                maxHeight: ReferenceMenuMetrics.rowHeight
            )
            .padding(.horizontal, ReferenceMenuMetrics.contentInset)
            .contentShape(Rectangle())
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(nsColor: .selectedContentBackgroundColor))
                }
            }
            .padding(.horizontal, ReferenceMenuMetrics.outerInset)
            .onHover { isHovered = $0 }
            .accessibilityElement(children: .contain)
        }
    }

    private var rowPrimaryForeground: Color {
        if isHovered { return Color(nsColor: .selectedMenuItemTextColor) }
        return state?.isUnavailable == true ? .secondary : .primary
    }

    private var rowSecondaryForeground: Color {
        if isHovered { return Color(nsColor: .selectedMenuItemTextColor) }
        return state?.isUnavailable == true ? .orange : .secondary
    }

    private var formattedState: String {
        EntityPresentation.formattedState(state, decimalPlaces: shortcut.decimalPlaces)
    }

    private var controlReplacesState: Bool {
        if case .selection = EntityPresentation.controlKind(for: state, shortcut: shortcut) {
            return true
        }
        return false
    }

    private var controlKind: EntityControlKind {
        EntityPresentation.controlKind(for: state, shortcut: shortcut)
    }

    private var lightControl: LightControlState? {
        guard case .light(let light) = controlKind else { return nil }
        return light
    }

    private var climateControl: ClimateControlState? {
        guard case .climate = controlKind, let state else { return nil }
        return ClimateControlState(state)
    }

    private var usesTrailingState: Bool {
        if case .status = controlKind { return true }
        return false
    }

    private var isClimate: Bool {
        if case .climate = controlKind { return true }
        return false
    }

    private var showsBatteryBadge: Bool {
        switch shortcut.batteryDisplayMode {
        case .automatic:
            EntityPresentation.batteryLevel(for: state) != nil
        case .shown:
            true
        case .hidden:
            false
        }
    }

    private var batteryReplacesState: Bool {
        showsBatteryBadge && state?.deviceClass == "battery"
    }
}

/// A compact light row matching the interaction model of macOS' own Home
/// controls. Every control owns its hit target: the label is deliberately
/// inert, the switch only changes power, and the temperature well alone opens
/// its compact editor.
private struct LightShortcutView: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let light: LightControlState
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let isProminent: Bool
    @Binding var expandedLightShortcutID: UUID?
    let serviceAction: (ServiceCall) -> Void

    @State private var draftBrightness = 100.0
    @State private var hasKnownBrightness = false
    @State private var draftTemperature = 4_000.0
    @State private var hasKnownTemperature = false
    @State private var draftColor = Color.white
    @State private var hasKnownColor = false
    @State private var pendingSend: Task<Void, Never>?
    @State private var pendingServiceCall: ServiceCall?
    @State private var isHovered = false
    // Keep the accessory controls out of the hierarchy until the latest
    // Home Assistant response has populated their drafts.  In particular,
    // `isOn` can change while the service call is still marked busy; showing
    // the controls at that point used to expose the old 100 %/white defaults
    // for a frame before the authoritative attributes arrived.
    @State private var areInlineControlsReady = false

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if isTemperatureEditorPresented {
                LightTemperatureSlider(
                    value: $draftTemperature,
                    range: temperatureRange,
                    onChange: { sendDebounced(light.setColorTemperature($0)) },
                    onCommit: { sendImmediately(light.setColorTemperature($0)) }
                )
                .frame(width: 216, height: 48)
                .padding(.vertical, 4)
                .disabled(!controlsEnabled)
                .accessibilityLabel("Température du blanc de \(name)")
            }
        }
        .background {
            if isRowHighlighted {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: .selectedContentBackgroundColor))
            }
        }
        .padding(.horizontal, ReferenceMenuMetrics.outerInset)
        .onHover { isHovered = $0 }
        .onAppear {
            synchronize(force: true)
            revealInlineControlsIfReady(animated: false)
        }
        .onChange(of: light) { oldLight, newLight in
            if !newLight.isOn {
                hideInlineControls(animated: oldLight.isOn)
                collapseIfNeeded()
            } else if !areInlineControlsReady {
                // A locally requested turn-on is not considered ready while
                // AppModel is still processing the service response.  An
                // external state change (`isBusy == false`) can be used right
                // away because it is already authoritative.
                revealInlineControlsIfReady(animated: !oldLight.isOn)
            } else {
                synchronize(force: false)
            }
        }
        .onChange(of: isBusy) { _, busy in
            if !busy, pendingSend == nil {
                synchronize(force: false)
                revealInlineControlsIfReady(animated: true)
            }
        }
        .onChange(of: light.entityID) { _, _ in
            discardPendingSend()
            collapseIfNeeded()
            areInlineControlsReady = false
            hasKnownBrightness = false
            hasKnownTemperature = false
            hasKnownColor = false
            synchronize(force: true)
            revealInlineControlsIfReady(animated: false)
        }
        .onDisappear {
            // A menu can be dismissed immediately after a final slider or
            // ColorPicker movement. Commit that newest value instead of losing
            // it with the debounce task.
            flushPendingSend()
            collapseIfNeeded()
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Group {
                if shortcut.showsIcon {
                    ReferenceEntityIcon(
                        state: state,
                        shortcut: shortcut,
                        color: rowForeground
                    )
                } else {
                    Color.clear
                }
            }
            .frame(
                width: ReferenceMenuMetrics.iconSize,
                height: ReferenceMenuMetrics.iconSize
            )

            Color.clear
                .frame(width: ReferenceMenuMetrics.contentInset)

            Text(name)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(rowForeground)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
                .accessibilityLabel(name)
                .accessibilityValue(light.isOn ? "Allumée" : "Éteinte")

            Spacer(minLength: 4)

            if showsBatteryBadge {
                BatteryBadge(level: EntityPresentation.batteryLevel(for: state))
                    .controlSize(.mini)
                Color.clear.frame(width: ReferenceMenuMetrics.contentInset)
            }

            if showsInlineControls {
                HStack(spacing: 4) {
                    if allowsColorTemperature && hasKnownTemperature {
                        temperatureDisclosureButton
                    }

                    if allowsColor && hasKnownColor {
                        colorControl
                    }

                    if allowsBrightness && hasKnownBrightness {
                        brightnessControl
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, ReferenceMenuMetrics.contentInset)
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .offset(x: 6)),
                        removal: .opacity
                    )
                )
            }

            CompactMenuToggle(
                isOn: light.isOn,
                isEnabled: !isBusy && controlsEnabled
            ) { enabled in
                if enabled {
                    // The switch itself remains optimistic, but its dependent
                    // controls wait for Home Assistant's confirmed payload.
                    areInlineControlsReady = false
                } else {
                    hideInlineControls(animated: true)
                    collapseIfNeeded()
                }
                sendImmediately(enabled ? light.turnOn() : light.turnOff())
            }
            .accessibilityLabel("\(light.isOn ? "Éteindre" : "Allumer") \(name)")
        }
        .frame(
            maxWidth: .infinity,
            minHeight: ReferenceMenuMetrics.rowHeight,
            maxHeight: ReferenceMenuMetrics.rowHeight
        )
        .padding(.horizontal, ReferenceMenuMetrics.contentInset)
        .contentShape(Rectangle())
    }

    private var brightnessControl: some View {
        CompactMenuSlider(
            value: Binding(
                get: { draftBrightness },
                set: { value in
                    draftBrightness = value
                }
            ),
            range: 0...100,
            isEnabled: controlsEnabled,
            isHighlighted: isRowHighlighted,
            progressColor: brightnessProgressColor,
            onChange: { value in sendDebounced(light.setBrightness(value)) },
            onCommit: { value in sendImmediately(light.setBrightness(value)) }
        )
        .frame(
            width: ReferenceMenuMetrics.sliderWidth,
            height: ReferenceMenuMetrics.sliderHeight
        )
        .accessibilityLabel("Luminosité de \(name)")
        .accessibilityValue("\(Int(draftBrightness.rounded())) pour cent")
    }

    private var brightnessProgressColor: NSColor {
        if light.colorTemperatureKelvin != nil {
            return NSColor(temperatureIndicatorColor)
        }
        if displayedColor != nil {
            return NSColor(draftColor)
        }
        return ReferenceMenuColors.sliderLight
    }

    private var temperatureDisclosureButton: some View {
        Button {
            expandedLightShortcutID = isTemperatureEditorPresented ? nil : shortcut.id
        } label: {
            temperatureIndicator
                .frame(width: 14, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!controlsEnabled)
        .accessibilityLabel("Température du blanc de \(name)")
        .accessibilityValue("\(Int(draftTemperature.rounded())) kelvins")
        .accessibilityHint(isTemperatureEditorPresented ? "Masquer le réglage" : "Afficher le réglage")
    }

    private var colorControl: some View {
        ColorPicker(
            "Couleur",
            selection: Binding(
                get: { draftColor },
                set: { color in
                    draftColor = color
                    sendDebounced(colorServiceCall(for: color))
                }
            ),
            supportsOpacity: false
        )
        .labelsHidden()
        .controlSize(.mini)
        .frame(width: 14, height: 14)
        .disabled(!controlsEnabled)
        .accessibilityLabel("Couleur de \(name)")
    }

    private var temperatureIndicator: some View {
        Circle()
            .fill(temperatureIndicatorColor)
            .overlay {
                Circle()
                    .strokeBorder(temperatureIndicatorBorder, lineWidth: 0.75)
            }
            .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
            .frame(width: 13, height: 13)
    }

    private var temperatureIndicatorBorder: Color {
        isTemperatureEditorPresented ? .white.opacity(0.8) : .primary.opacity(0.2)
    }

    private var temperatureIndicatorColor: Color {
        let range = temperatureRange
        let progress: Double
        if range.upperBound > range.lowerBound {
            progress = min(max(
                (draftTemperature - range.lowerBound) / (range.upperBound - range.lowerBound),
                0
            ), 1)
        } else {
            progress = 0.5
        }

        if progress <= 0.5 {
            return blendedColor(
                from: (red: 1.0, green: 0.55, blue: 0.19),
                to: (red: 1.0, green: 0.94, blue: 0.82),
                progress: progress * 2
            )
        }
        return blendedColor(
            from: (red: 1.0, green: 0.94, blue: 0.82),
            to: (red: 0.68, green: 0.83, blue: 1.0),
            progress: (progress - 0.5) * 2
        )
    }

    private func blendedColor(
        from start: (red: Double, green: Double, blue: Double),
        to end: (red: Double, green: Double, blue: Double),
        progress: Double
    ) -> Color {
        Color(
            red: start.red + (end.red - start.red) * progress,
            green: start.green + (end.green - start.green) * progress,
            blue: start.blue + (end.blue - start.blue) * progress
        )
    }

    private var rowForeground: Color {
        if isRowHighlighted { return Color(nsColor: .selectedMenuItemTextColor) }
        return state.isUnavailable ? .secondary : .primary
    }

    private var isRowHighlighted: Bool {
        isHovered || isTemperatureEditorPresented
    }

    private var controlsEnabled: Bool {
        isConnected && state.canReceiveCommands
    }

    private var showsInlineControls: Bool {
        light.isOn && areInlineControlsReady && hasDisplayableInlineControl
    }

    private var hasDisplayableInlineControl: Bool {
        (allowsBrightness && hasKnownBrightness)
            || (allowsColorTemperature && hasKnownTemperature)
            || (allowsColor && hasKnownColor)
    }

    private var isTemperatureEditorPresented: Bool {
        light.isOn && expandedLightShortcutID == shortcut.id
    }

    private func collapseIfNeeded() {
        if expandedLightShortcutID == shortcut.id {
            expandedLightShortcutID = nil
        }
    }

    private func revealInlineControlsIfReady(animated: Bool) {
        guard light.isOn, !isBusy, !areInlineControlsReady else { return }

        // Synchronize before changing the visibility flag.  SwiftUI cannot
        // render the accessory HStack until the drafts already contain the
        // values from the same authoritative light snapshot.
        synchronize(force: true)
        guard hasDisplayableInlineControl else { return }

        if animated {
            withAnimation(.easeOut(duration: 0.18)) {
                areInlineControlsReady = true
            }
        } else {
            areInlineControlsReady = true
        }
    }

    private func hideInlineControls(animated: Bool) {
        guard areInlineControlsReady else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.14)) {
                areInlineControlsReady = false
            }
        } else {
            areInlineControlsReady = false
        }
    }

    private var showsBatteryBadge: Bool {
        switch shortcut.batteryDisplayMode {
        case .automatic:
            EntityPresentation.batteryLevel(for: state) != nil
        case .shown:
            true
        case .hidden:
            false
        }
    }

    private var allowsBrightness: Bool {
        guard light.supportsBrightness else { return false }
        return switch shortcut.lightControlPreference {
        case .automatic, .whiteTemperatureOnly, .brightnessOnly: true
        case .switchOnly: false
        }
    }

    private var allowsColorTemperature: Bool {
        guard light.supportsColorTemperature else { return false }
        return switch shortcut.lightControlPreference {
        case .automatic, .whiteTemperatureOnly: true
        case .brightnessOnly, .switchOnly: false
        }
    }

    private var allowsColor: Bool {
        guard shortcut.lightControlPreference == .automatic else { return false }
        return light.supportsColor
    }

    private var temperatureRange: ClosedRange<Double> {
        let minimum = light.minimumColorTemperatureKelvin ?? 2_000
        let maximum = light.maximumColorTemperatureKelvin ?? 6_535
        return min(minimum, maximum)...max(minimum, maximum)
    }

    private func synchronize(force: Bool) {
        guard force || (!isBusy && pendingSend == nil) else { return }
        if let brightness = light.brightnessPercent {
            draftBrightness = min(max(brightness, 0), 100)
            hasKnownBrightness = true
        } else if light.isOn {
            // Never display the default draft as if it came from Home
            // Assistant. An on-state without a brightness attribute has no
            // accurate value to represent yet.
            hasKnownBrightness = false
        }
        if let temperature = light.colorTemperatureKelvin {
            draftTemperature = min(max(temperature, temperatureRange.lowerBound), temperatureRange.upperBound)
            hasKnownTemperature = true
        } else if light.isOn {
            // A few HA integrations publish the power event first, then the
            // detailed color attributes. Do not expose a made-up midpoint for
            // the frame(s) between those two authoritative updates.
            hasKnownTemperature = false
        }
        if let color = displayedColor {
            draftColor = color
            hasKnownColor = true
        } else if light.isOn {
            hasKnownColor = false
        }
    }

    private var displayedColor: Color? {
        if let hs = light.hsColor {
            return Color(
                hue: min(max(hs.hue / 360, 0), 1),
                saturation: min(max(hs.saturation / 100, 0), 1),
                brightness: 1
            )
        }
        if let rgb = light.rgbColor {
            return Color(
                red: Double(rgb.red) / 255,
                green: Double(rgb.green) / 255,
                blue: Double(rgb.blue) / 255
            )
        }
        if let xy = light.xyColor {
            return colorFromXY(x: xy.x, y: xy.y)
        }
        return nil
    }

    private func colorServiceCall(for color: Color) -> ServiceCall? {
        guard let components = colorComponents(color) else { return nil }
        return light.setRGBColor(
            LightRGBColor(
                red: Int((components.red * 255).rounded()),
                green: Int((components.green * 255).rounded()),
                blue: Int((components.blue * 255).rounded())
            ),
            // Color and brightness are independent controls. Forwarding the
            // slider draft here could restore a stale 100 % after turn-on.
            brightnessPercent: nil
        )
    }

    private func sendDebounced(_ call: ServiceCall?) {
        guard let call else { return }
        pendingSend?.cancel()
        pendingServiceCall = call
        pendingSend = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(180))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            pendingSend = nil
            pendingServiceCall = nil
            serviceAction(call)
        }
    }

    private func sendImmediately(_ call: ServiceCall?) {
        guard let call else { return }
        discardPendingSend()
        serviceAction(call)
    }

    private func flushPendingSend() {
        pendingSend?.cancel()
        pendingSend = nil
        guard let call = pendingServiceCall else { return }
        pendingServiceCall = nil
        serviceAction(call)
    }

    private func discardPendingSend() {
        pendingSend?.cancel()
        pendingSend = nil
        pendingServiceCall = nil
    }

    private func colorComponents(
        _ color: Color
    ) -> (hue: Double, saturation: Double, red: Double, green: Double, blue: Double)? {
        guard let converted = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return (
            Double(converted.hueComponent),
            Double(converted.saturationComponent),
            Double(converted.redComponent),
            Double(converted.greenComponent),
            Double(converted.blueComponent)
        )
    }

    private func colorFromXY(x: Double, y: Double) -> Color? {
        guard y > 0 else { return nil }
        let luminance = 1.0
        let bigX = luminance / y * x
        let bigZ = luminance / y * (1 - x - y)
        var red = bigX * 1.656_492 - luminance * 0.354_851 - bigZ * 0.255_038
        var green = -bigX * 0.707_196 + luminance * 1.655_397 + bigZ * 0.036_152
        var blue = bigX * 0.051_713 - luminance * 0.121_364 + bigZ * 1.011_530

        func gammaCorrected(_ component: Double) -> Double {
            component <= 0.003_130_8
                ? 12.92 * component
                : (1.055 * pow(component, 1 / 2.4)) - 0.055
        }

        red = gammaCorrected(max(red, 0))
        green = gammaCorrected(max(green, 0))
        blue = gammaCorrected(max(blue, 0))
        let largest = max(red, green, blue, 1)
        return Color(red: red / largest, green: green / largest, blue: blue / largest)
    }
}

private struct LightTemperatureSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void
    let onCommit: (Double) -> Void

    private let pickerWidth = 200.0
    private let pickerHeight = 32.0
    private let padding = 8.0
    private let knobDiameter = 10.0

    var body: some View {
        GeometryReader { proxy in
            let progress = normalizedProgress
            let indicatorX = padding + progress * pickerWidth

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.55, blue: 0.19),
                                Color(red: 1.0, green: 0.82, blue: 0.57),
                                .white,
                                Color(red: 0.68, green: 0.83, blue: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(.primary.opacity(0.13), lineWidth: 0.5)
                    }
                    .frame(width: pickerWidth, height: pickerHeight)
                    .offset(x: padding)

                Circle()
                    .fill(.black.opacity(0.28))
                    .overlay {
                        Circle()
                            .strokeBorder(.white, lineWidth: 2)
                    }
                    .shadow(color: .black.opacity(0.22), radius: 1.5, y: 0.5)
                    .frame(width: knobDiameter, height: knobDiameter)
                    .offset(x: indicatorX - knobDiameter / 2)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let progress = min(max((gesture.location.x - padding) / pickerWidth, 0), 1)
                        let updated = range.lowerBound + progress * (range.upperBound - range.lowerBound)
                        value = updated
                        onChange(updated)
                    }
                    .onEnded { _ in onCommit(value) }
            )
        }
        .frame(width: pickerWidth + padding * 2, height: pickerHeight + padding * 2)
        .accessibilityElement()
        .accessibilityValue("\(Int(value.rounded())) kelvins")
        .accessibilityAdjustableAction { direction in
            let increment = max((range.upperBound - range.lowerBound) / 20, 50)
            switch direction {
            case .increment:
                value = min(value + increment, range.upperBound)
            case .decrement:
                value = max(value - increment, range.lowerBound)
            @unknown default:
                return
            }
            onCommit(value)
        }
    }

    private var normalizedProgress: Double {
        guard range.upperBound > range.lowerBound else { return 0.5 }
        return min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
    }
}

struct BatteryBadge: View {
    let level: Double?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: validatedSymbol(symbol))
                .symbolRenderingMode(.hierarchical)
            Text(formattedLevel)
                .monospacedDigit()
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(color)
        .fixedSize()
        .help(helpText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(helpText)
    }

    private var symbol: String {
        guard let level else { return "battery.0percent" }
        switch level {
        case ..<12.5: return "battery.0percent"
        case ..<37.5: return "battery.25percent"
        case ..<62.5: return "battery.50percent"
        case ..<87.5: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private var formattedLevel: String {
        guard let level else { return "—" }
        return "\(Int(level.rounded()))\u{00A0}%"
    }

    private var color: Color {
        guard let level else { return .secondary }
        if level <= 10 { return .red }
        if level <= 20 { return .orange }
        return .green
    }

    private var helpText: String {
        guard let level else { return "Niveau de batterie indisponible" }
        return "Batterie : \(Int(level.rounded())) pour cent"
    }
}

private struct ShortcutControlView: View {
    let shortcut: EntityShortcut
    let state: EntityState?
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let isProminent: Bool
    let isMenuHighlighted: Bool
    let action: (Bool?) -> Void
    let serviceAction: (ServiceCall) -> Void

    private var name: String {
        shortcut.trimmedName ?? state?.friendlyName ?? shortcut.entityID
    }

    private var formattedState: String {
        EntityPresentation.formattedState(state, decimalPlaces: shortcut.decimalPlaces)
    }

    @ViewBuilder
    var body: some View {
        HStack(spacing: 6) {
                if isBusy {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Commande en cours pour \(name)")
                }

                switch EntityPresentation.controlKind(for: state, shortcut: shortcut) {
                case .toggle:
                    CompactMenuToggle(
                        isOn: state?.isOn ?? false,
                        isEnabled: !isBusy && isConnected && state?.canReceiveCommands == true,
                        action: { action($0) }
                    )
                    .accessibilityLabel(name)
                    .accessibilityValue(formattedState)

                case .momentary(let label):
                    Button(label) { action(nil) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy || !isConnected || state?.canReceiveCommands != true)
                        .accessibilityLabel("\(label), \(name)")

                case .openClose(let canOpen, let canClose, let canStop, let canSetPosition):
                    HStack(spacing: 4) {
                        Button { action(true) } label: { Image(systemName: "arrow.up") }
                            .help("Ouvrir")
                            .accessibilityLabel("Ouvrir \(name)")
                            .disabled(!canOpen || state?.isOn == true)
                        Button { action(false) } label: { Image(systemName: "arrow.down") }
                            .help("Fermer")
                            .accessibilityLabel("Fermer \(name)")
                            .disabled(!canClose || state?.isOn != true)

                        if canStop, let state {
                            Button { performOpenCloseStop(state: state) } label: {
                                Image(systemName: "stop.fill")
                            }
                            .help("Arrêter")
                            .accessibilityLabel("Arrêter \(name)")
                        }

                        if canSetPosition, let state {
                            OpenClosePositionControlButton(
                                shortcut: shortcut,
                                state: state,
                                isBusy: isBusy,
                                isConnected: isConnected,
                                tint: tint,
                                serviceAction: serviceAction
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isBusy || !isConnected || state?.canReceiveCommands != true)

                case .lockUnlock:
                    Button {
                        action(!(state?.isOn ?? false))
                    } label: {
                        Image(systemName: state?.isOn == true ? "lock.open" : "lock")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(state?.isOn == true ? "Déverrouiller" : "Verrouiller")
                    .accessibilityLabel("\(state?.isOn == true ? "Déverrouiller" : "Verrouiller") \(name)")
                    .disabled(isBusy || !isConnected || state?.canReceiveCommands != true)

                case .selection(let options):
                    Picker(
                        "Option",
                        selection: Binding(
                            get: { state?.state ?? "" },
                            set: { option in
                                guard option != state?.state,
                                      let state,
                                      let call = EntityPresentation.selectionAction(
                                        option: option,
                                        state: state
                                      ) else { return }
                                serviceAction(call)
                            }
                        )
                    ) {
                        if let current = state?.state, !options.contains(current) {
                            Text(current == "unknown" ? "Choisir" : current)
                                .tag(current)
                                .disabled(true)
                        }
                        ForEach(Array(options.enumerated()), id: \.offset) { entry in
                            let option = entry.element
                            let optionLabel = option.isEmpty ? "Option vide" : option
                            Text(optionLabel).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .controlSize(.small)
                    .frame(maxWidth: isProminent ? .infinity : 132)
                    .disabled(isBusy || !isConnected || state?.canReceiveCommands != true)
                    .accessibilityLabel("Choisir une option pour \(name)")
                    .accessibilityValue(state?.state ?? "État inconnu")

                case .number(let control):
                    if let state {
                        NumberControlButton(
                            shortcut: shortcut,
                            state: state,
                            control: control,
                            isBusy: isBusy,
                            isConnected: isConnected,
                            tint: tint,
                            serviceAction: serviceAction
                        )
                    }

                case .text(let control):
                    if let state {
                        TextControlButton(
                            shortcut: shortcut,
                            state: state,
                            control: control,
                            isBusy: isBusy,
                            isConnected: isConnected,
                            tint: tint,
                            serviceAction: serviceAction
                        )
                    }

                case .dateTime(let control):
                    if let state {
                        DateTimeControlButton(
                            shortcut: shortcut,
                            state: state,
                            control: control,
                            isBusy: isBusy,
                            isConnected: isConnected,
                            tint: tint,
                            serviceAction: serviceAction
                        )
                    }

                case .counter:
                    if let state {
                        HStack(spacing: 4) {
                            Button {
                                performCounter(.decrement, state: state)
                            } label: {
                                Image(systemName: "minus")
                            }
                            .help("Décrémenter \(name)")
                            .accessibilityLabel("Décrémenter \(name)")
                            .disabled(counterIsAtMinimum(state))

                            Button {
                                performCounter(.increment, state: state)
                            } label: {
                                Image(systemName: "plus")
                            }
                            .help("Incrémenter \(name)")
                            .accessibilityLabel("Incrémenter \(name)")
                            .disabled(counterIsAtMaximum(state))

                            Button {
                                performCounter(.reset, state: state)
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                            }
                            .help("Réinitialiser \(name)")
                            .accessibilityLabel("Réinitialiser \(name)")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
                    }

                case .timer:
                    if let state {
                        HStack(spacing: 4) {
                            Button {
                                performTimer(state.state == "active" ? .pause : .start, state: state)
                            } label: {
                                Image(systemName: state.state == "active" ? "pause.fill" : "play.fill")
                            }
                            .help(timerPrimaryLabel(for: state, name: name))
                            .accessibilityLabel(timerPrimaryLabel(for: state, name: name))

                            if state.state == "active" || state.state == "paused" {
                                Button {
                                    performTimer(.cancel, state: state)
                                } label: {
                                    Image(systemName: "stop.fill")
                                }
                                .help("Annuler \(name)")
                                .accessibilityLabel("Annuler \(name)")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
                    }

                case .light, .climate, .status:
                    EmptyView()
                }
        }
    }

    private func performCounter(_ command: CounterCommand, state: EntityState) {
        guard let call = EntityPresentation.counterAction(command, state: state) else { return }
        serviceAction(call)
    }

    private func counterIsAtMinimum(_ state: EntityState) -> Bool {
        guard let value = Double(state.state),
              let minimum = state.attributes["minimum"]?.doubleValue else { return false }
        return value <= minimum
    }

    private func counterIsAtMaximum(_ state: EntityState) -> Bool {
        guard let value = Double(state.state),
              let maximum = state.attributes["maximum"]?.doubleValue else { return false }
        return value >= maximum
    }

    private func performOpenCloseStop(state: EntityState) {
        guard let call = EntityPresentation.openCloseStopAction(state: state) else { return }
        serviceAction(call)
    }

    private func performTimer(_ command: TimerCommand, state: EntityState) {
        guard let call = EntityPresentation.timerAction(command, state: state) else { return }
        serviceAction(call)
    }

    private func timerPrimaryLabel(for state: EntityState, name: String) -> String {
        if state.state == "active" { return "Mettre en pause \(name)" }
        if state.state == "paused" { return "Reprendre \(name)" }
        return "Démarrer \(name)"
    }
}

private struct OpenClosePositionControlButton: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let serviceAction: (ServiceCall) -> Void

    @State private var showsControl = false
    @State private var draftPosition = 0.0
    @State private var hasUserEdited = false

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    var body: some View {
        Button {
            draftPosition = currentPosition
            hasUserEdited = false
            showsControl = true
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .help("Régler la position")
        .accessibilityLabel("Régler la position de \(name)")
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(tint)
        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
        .popover(isPresented: $showsControl, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(name)
                        .font(.headline)
                    Spacer()
                    Text(draftPosition.formatted(.number.precision(.fractionLength(0))))
                        .font(.headline)
                        .monospacedDigit()
                    Text("%")
                        .foregroundStyle(.secondary)
                }

                Slider(
                    value: $draftPosition,
                    in: 0...100,
                    step: 1,
                    onEditingChanged: { isEditing in
                        if isEditing { hasUserEdited = true }
                    }
                )
                    .accessibilityLabel("Position de \(name)")
                    .accessibilityValue("\(Int(draftPosition.rounded())) %")

                HStack {
                    Text("Fermé")
                    Spacer()
                    Text("Ouvert")
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Appliquer") { submit() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(
                            isBusy || !isConnected || !state.canReceiveCommands
                                || (!hasKnownPosition && !hasUserEdited)
                        )
                }
            }
            .padding(14)
            .frame(width: 290)
        }
    }

    private var currentPosition: Double {
        if let value = state.attributes["current_position"]?.doubleValue {
            return min(max(value, 0), 100).rounded()
        }
        if state.state == "open" { return 100 }
        if state.state == "closed" { return 0 }
        return 50
    }

    private var hasKnownPosition: Bool {
        state.attributes["current_position"]?.doubleValue != nil
            || state.state == "open"
            || state.state == "closed"
    }

    private func submit() {
        guard let call = EntityPresentation.openClosePositionAction(
            position: draftPosition,
            state: state
        ) else { return }
        serviceAction(call)
        showsControl = false
    }
}

private struct NumberControlButton: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let control: EntityNumberControl
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let serviceAction: (ServiceCall) -> Void

    @State private var showsControl = false
    @State private var draftValue = 0.0
    @State private var hasUserEdited = false

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    var body: some View {
        Button {
            draftValue = normalizedCurrentValue
            hasUserEdited = false
            showsControl = true
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(tint)
        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
        .help("Régler \(name)")
        .accessibilityLabel("Régler \(name)")
        .accessibilityValue(EntityPresentation.formattedState(state, decimalPlaces: shortcut.decimalPlaces))
        .popover(isPresented: $showsControl, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(name)
                        .font(.headline)
                    Spacer()
                    Text(formattedDraftValue)
                        .font(.headline)
                        .monospacedDigit()
                }

                Slider(
                    value: $draftValue,
                    in: control.minimum...control.maximum,
                    step: control.step,
                    onEditingChanged: { isEditing in
                        if isEditing { hasUserEdited = true }
                    }
                )
                .accessibilityLabel("Valeur de \(name)")
                .accessibilityValue(formattedDraftValue)

                HStack {
                    Text(formatted(control.minimum))
                    Spacer()
                    Text(formatted(control.maximum))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

                HStack {
                    Spacer()
                    Button("Appliquer") { submit() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(
                            isBusy || !isConnected || !state.canReceiveCommands
                                || (currentNumericValue == nil && !hasUserEdited)
                        )
                }
            }
            .padding(14)
            .frame(width: 290)
        }
    }

    private var normalizedCurrentValue: Double {
        guard let value = currentNumericValue else {
            return control.minimum + (control.maximum - control.minimum) / 2
        }
        let clamped = min(max(value, control.minimum), control.maximum)
        let steps = ((clamped - control.minimum) / control.step).rounded()
        return min(
            max(control.minimum + steps * control.step, control.minimum),
            control.maximum
        )
    }

    private var currentNumericValue: Double? {
        guard let value = Double(state.state), value.isFinite else { return nil }
        return value
    }

    private var formattedDraftValue: String {
        let value = formatted(draftValue)
        guard let unit = state.unitOfMeasurement, !unit.isEmpty else { return value }
        return "\(value)\u{00A0}\(unit)"
    }

    private func formatted(_ value: Double) -> String {
        let digits = shortcut.decimalPlaces ?? automaticFractionDigits(for: control.step)
        return value.formatted(
            .number
                .locale(.current)
                .grouping(.never)
                .precision(.fractionLength(digits))
        )
    }

    private func submit() {
        guard let call = EntityPresentation.numberAction(value: draftValue, state: state) else { return }
        serviceAction(call)
        showsControl = false
    }
}

private struct TextControlButton: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let control: EntityTextControl
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let serviceAction: (ServiceCall) -> Void

    @State private var showsControl = false
    @State private var draftValue = ""
    @State private var hasUserEdited = false
    @FocusState private var isFieldFocused: Bool

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    var body: some View {
        Button {
            draftValue = control.isSecure || state.state == "unknown" ? "" : state.state
            hasUserEdited = false
            showsControl = true
        } label: {
            Image(systemName: "square.and.pencil")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(tint)
        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
        .help("Modifier \(name)")
        .accessibilityLabel("Modifier \(name)")
        .popover(isPresented: $showsControl, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(name)
                    .font(.headline)

                if control.isSecure {
                    SecureField("Nouvelle valeur", text: draftTextBinding)
                        .focused($isFieldFocused)
                        .onSubmit(submit)
                } else {
                    TextField("Valeur", text: draftTextBinding)
                        .focused($isFieldFocused)
                        .onSubmit(submit)
                }

                HStack {
                    Text(lengthHint)
                        .font(.caption)
                        .foregroundStyle(isValid ? Color.secondary : Color.orange)
                    Spacer()
                    Button("Appliquer") { submit() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isValid || isBusy || !isConnected || !state.canReceiveCommands)
                }
            }
            .padding(14)
            .frame(width: 310)
            .onAppear { isFieldFocused = true }
        }
    }

    private var isValid: Bool {
        (!requiresExplicitInput || hasUserEdited)
            && EntityPresentation.textAction(value: draftValue, state: state) != nil
    }

    private var requiresExplicitInput: Bool {
        control.isSecure || state.state == "unknown"
    }

    private var draftTextBinding: Binding<String> {
        Binding(
            get: { draftValue },
            set: {
                draftValue = $0
                hasUserEdited = true
            }
        )
    }

    private var lengthHint: String {
        if requiresExplicitInput, !hasUserEdited {
            return "Saisissez une nouvelle valeur"
        }
        let count = draftValue.unicodeScalars.count
        if count < control.minimumLength || count > control.maximumLength {
            return "\(count) caractères · attendu : \(control.minimumLength) à \(control.maximumLength)"
        }
        if control.pattern != nil, !isValid {
            return "Format non conforme"
        }
        return "\(count)/\(control.maximumLength) caractères"
    }

    private func submit() {
        guard let call = EntityPresentation.textAction(value: draftValue, state: state) else { return }
        serviceAction(call)
        showsControl = false
    }
}

private struct DateTimeControlButton: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let control: EntityDateTimeControl
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let serviceAction: (ServiceCall) -> Void

    @State private var showsControl = false
    @State private var draftValue = Date()
    @State private var hasUserEdited = false

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    var body: some View {
        Button {
            draftValue = parsedStateValue ?? Date()
            hasUserEdited = false
            showsControl = true
        } label: {
            Image(systemName: control.hasDate && control.hasTime ? "calendar.badge.clock" : (control.hasDate ? "calendar" : "clock"))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(tint)
        .disabled(isBusy || !isConnected || !state.canReceiveCommands)
        .help("Modifier \(name)")
        .accessibilityLabel("Modifier \(name)")
        .accessibilityValue(EntityPresentation.formattedState(state))
        .popover(isPresented: $showsControl, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(name)
                    .font(.headline)

                DatePicker(
                    "Valeur",
                    selection: draftDateBinding,
                    displayedComponents: displayedComponents
                )
                .datePickerStyle(.field)

                if parsedStateValue == nil, !hasUserEdited {
                    Text("Choisissez une nouvelle valeur avant de l’appliquer.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Spacer()
                    Button("Appliquer") { submit() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(
                            isBusy || !isConnected || !state.canReceiveCommands
                                || (parsedStateValue == nil && !hasUserEdited)
                        )
                }
            }
            .padding(14)
            .frame(width: 310)
        }
    }

    private var displayedComponents: DatePickerComponents {
        if control.hasDate && control.hasTime { return [.date, .hourAndMinute] }
        return control.hasDate ? [.date] : [.hourAndMinute]
    }

    private var draftDateBinding: Binding<Date> {
        Binding(
            get: { draftValue },
            set: {
                draftValue = $0
                hasUserEdited = true
            }
        )
    }

    private var parsedStateValue: Date? {
        if state.domain == "datetime" {
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(state.state) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(state.state) {
                return date
            }
            return nil
        }

        let format: String
        if control.hasDate && control.hasTime {
            format = "yyyy-MM-dd HH:mm:ss"
        } else if control.hasDate {
            format = "yyyy-MM-dd"
        } else {
            format = "HH:mm:ss"
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter.date(from: state.state)
    }

    private func submit() {
        var submittedValue = draftValue
        if control.hasTime {
            let calendar = Calendar.current
            if let withoutSeconds = calendar.date(bySetting: .second, value: 0, of: submittedValue),
               let withoutNanoseconds = calendar.date(bySetting: .nanosecond, value: 0, of: withoutSeconds) {
                submittedValue = withoutNanoseconds
            }
        }
        guard let call = EntityPresentation.dateTimeAction(value: submittedValue, state: state) else { return }
        serviceAction(call)
        showsControl = false
    }
}

private struct ClimateControlButton: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let isBusy: Bool
    let isConnected: Bool
    let tint: Color
    let isMenuHighlighted: Bool
    let serviceAction: (ServiceCall) -> Void

    @State private var showsControls = false

    private var climate: ClimateControlState? {
        ClimateControlState(state)
    }

    var body: some View {
        HStack(spacing: ReferenceMenuMetrics.contentInset) {
            Button {
                showsControls.toggle()
            } label: {
                Text(summary ?? "—")
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(
                        isMenuHighlighted
                            ? Color(nsColor: .selectedMenuItemTextColor)
                            : Color.secondary
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .frame(
                        width: ReferenceMenuMetrics.climateTemperatureWidth,
                        alignment: .trailing
                    )
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsControls, arrowEdge: .trailing) {
                if climate != nil {
                    ClimateControlPanel(
                        shortcut: shortcut,
                        state: state,
                        isBusy: isBusy,
                        isConnected: isConnected,
                        serviceAction: serviceAction
                    )
                }
            }

            if let climate, climate.supportsTurnOn && climate.supportsTurnOff {
                CompactMenuToggle(
                    isOn: climate.hvacMode != "off",
                    isEnabled: !isBusy && isConnected && state.canReceiveCommands
                ) { enabled in
                    if let call = enabled ? climate.turnOn() : climate.turnOff() {
                        serviceAction(call)
                    }
                }
                .accessibilityLabel("\(climate.hvacMode == "off" ? "Allumer" : "Éteindre") \(shortcut.trimmedName ?? state.friendlyName)")
            }

        }
        .disabled(!isConnected || !state.canReceiveCommands || climate == nil)
        .help("Contrôler la climatisation")
        .accessibilityLabel("Contrôler \(shortcut.trimmedName ?? state.friendlyName)")
        .accessibilityValue(climateAccessibilityValue)
    }

    private var summary: String? {
        guard let climate, let current = climate.currentTemperature else { return nil }
        let formatted = formattedClimateNumber(
            current,
            decimalPlaces: shortcut.decimalPlaces,
            step: climate.temperatureStep
        )
        return "\(formatted)°"
    }

    private var climateAccessibilityValue: String {
        [summary, isBusy ? "Commande en cours" : nil]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

private struct ClimateControlPanel: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let isBusy: Bool
    let isConnected: Bool
    let serviceAction: (ServiceCall) -> Void

    @State private var targetTemperature: Double
    @State private var targetTemperatureLow: Double
    @State private var targetTemperatureHigh: Double
    @State private var targetHumidity: Double
    @State private var pendingSend: Task<Void, Never>?

    init(
        shortcut: EntityShortcut,
        state: EntityState,
        isBusy: Bool,
        isConnected: Bool,
        serviceAction: @escaping (ServiceCall) -> Void
    ) {
        self.shortcut = shortcut
        self.state = state
        self.isBusy = isBusy
        self.isConnected = isConnected
        self.serviceAction = serviceAction

        let climate = ClimateControlState(state)!
        _targetTemperature = State(
            initialValue: climate.targetTemperature
                ?? climate.currentTemperature
                ?? climate.minimumTemperature
        )
        _targetTemperatureLow = State(
            initialValue: climate.targetTemperatureLow
                ?? climate.targetTemperature
                ?? climate.minimumTemperature
        )
        _targetTemperatureHigh = State(
            initialValue: climate.targetTemperatureHigh
                ?? climate.targetTemperature
                ?? climate.maximumTemperature
        )
        _targetHumidity = State(
            initialValue: climate.targetHumidity
                ?? climate.currentHumidity
                ?? climate.minimumHumidity
        )
    }

    var body: some View {
        let climate = ClimateControlState(state)!

        VStack(spacing: 0) {
            header(climate)
            Divider()

            ScrollView {
                VStack(spacing: 12) {
                    operatingControls(climate).disabled(isBusy)

                    if climate.supportsTargetTemperatureRange {
                        temperatureRangeControls(climate)
                    } else if climate.supportsTargetTemperature {
                        targetTemperatureControls(climate)
                    }

                    if climate.supportsTargetHumidity {
                        humidityControls(climate).disabled(isBusy)
                    }

                    optionControls(climate).disabled(isBusy)
                }
                .padding(14)
                .disabled(!controlsEnabled)
            }
            .frame(maxHeight: 460)
        }
        .frame(width: 330)
        .onChange(of: state) { _, updatedState in
            synchronize(with: updatedState)
        }
        .onChange(of: isBusy) { _, busy in
            if !busy { synchronize(with: state) }
        }
        .onDisappear {
            pendingSend?.cancel()
        }
    }

    private var controlsEnabled: Bool {
        isConnected && state.canReceiveCommands
    }

    private func header(_ climate: ClimateControlState) -> some View {
        HStack(spacing: 11) {
            Image(systemName: "thermometer.medium")
                .font(.system(size: 23, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.orange)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(shortcut.trimmedName ?? state.friendlyName)
                    .font(.headline)
                    .lineLimit(1)
                Text(climateStatus(climate))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let currentTemperature = climate.currentTemperature {
                Text(formattedClimateMeasurement(
                    currentTemperature,
                    unit: climate.temperatureUnit,
                    decimalPlaces: shortcut.decimalPlaces,
                    step: climate.temperatureStep
                ))
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
            }

            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Commande de climatisation en cours")
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private func operatingControls(_ climate: ClimateControlState) -> some View {
        if !climate.hvacModes.isEmpty || (climate.supportsTurnOn && climate.supportsTurnOff) {
            GroupBox("Fonctionnement") {
                VStack(spacing: 10) {
                    if climate.supportsTurnOn && climate.supportsTurnOff {
                        Toggle(
                            "En marche",
                            isOn: Binding(
                                get: { climate.hvacMode != "off" },
                                set: { enabled in
                                    let call = enabled ? climate.turnOn() : climate.turnOff()
                                    sendImmediately(call)
                                }
                            )
                        )
                        .toggleStyle(.switch)
                    }

                    if !climate.hvacModes.isEmpty {
                        Picker(
                            "Mode",
                            selection: Binding(
                                get: { climate.hvacMode },
                                set: { mode in
                                    sendImmediately(climate.setHVACMode(mode))
                                }
                            )
                        ) {
                            ForEach(climate.hvacModes, id: \.self) { mode in
                                Text(EntityPresentation.climateOptionLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
        }
    }

    private func targetTemperatureControls(_ climate: ClimateControlState) -> some View {
        GroupBox("Température cible") {
            ClimateValueControl(
                value: $targetTemperature,
                range: climate.minimumTemperature...climate.maximumTemperature,
                step: climate.temperatureStep,
                formattedValue: formattedClimateMeasurement(
                    targetTemperature,
                    unit: climate.temperatureUnit,
                    decimalPlaces: shortcut.decimalPlaces,
                    step: climate.temperatureStep
                ),
                accessibilityName: "Température cible"
            ) { value in
                sendImmediately(climate.setTargetTemperature(value))
            }
            .padding(.vertical, 2)
        }
    }

    private func temperatureRangeControls(_ climate: ClimateControlState) -> some View {
        GroupBox("Plage de température") {
            VStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Minimum")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ClimateValueControl(
                        value: $targetTemperatureLow,
                        range: climate.minimumTemperature...climate.maximumTemperature,
                        step: climate.temperatureStep,
                        formattedValue: formattedClimateMeasurement(
                            targetTemperatureLow,
                            unit: climate.temperatureUnit,
                            decimalPlaces: shortcut.decimalPlaces,
                            step: climate.temperatureStep
                        ),
                        accessibilityName: "Température minimale"
                    ) { value in
                        let bounded = min(value, targetTemperatureHigh)
                        targetTemperatureLow = bounded
                        sendImmediately(climate.setTargetTemperatureRange(
                            low: bounded,
                            high: targetTemperatureHigh
                        ))
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Maximum")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ClimateValueControl(
                        value: $targetTemperatureHigh,
                        range: climate.minimumTemperature...climate.maximumTemperature,
                        step: climate.temperatureStep,
                        formattedValue: formattedClimateMeasurement(
                            targetTemperatureHigh,
                            unit: climate.temperatureUnit,
                            decimalPlaces: shortcut.decimalPlaces,
                            step: climate.temperatureStep
                        ),
                        accessibilityName: "Température maximale"
                    ) { value in
                        let bounded = max(value, targetTemperatureLow)
                        targetTemperatureHigh = bounded
                        sendImmediately(climate.setTargetTemperatureRange(
                            low: targetTemperatureLow,
                            high: bounded
                        ))
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func humidityControls(_ climate: ClimateControlState) -> some View {
        GroupBox("Humidité cible") {
            ClimateValueControl(
                value: $targetHumidity,
                range: climate.minimumHumidity...climate.maximumHumidity,
                step: climate.humidityStep,
                formattedValue: "\(formattedClimateNumber(targetHumidity, step: climate.humidityStep))\u{00A0}%",
                accessibilityName: "Humidité cible"
            ) { value in
                sendDebounced(climate.setTargetHumidity(value))
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func optionControls(_ climate: ClimateControlState) -> some View {
        if climate.supportsPresetMode
            || climate.supportsFanMode
            || climate.supportsSwingMode
            || climate.supportsHorizontalSwingMode {
            GroupBox("Options") {
                VStack(spacing: 10) {
                    if climate.supportsPresetMode {
                        Picker(
                            "Préréglage",
                            selection: Binding(
                                get: { climate.presetMode ?? climate.presetModes.first ?? "" },
                                set: { mode in
                                    sendImmediately(climate.setPresetMode(mode))
                                }
                            )
                        ) {
                            ForEach(climate.presetModes, id: \.self) { mode in
                                Text(EntityPresentation.climateOptionLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    if climate.supportsFanMode {
                        Picker(
                            "Ventilation",
                            selection: Binding(
                                get: { climate.fanMode ?? climate.fanModes.first ?? "" },
                                set: { mode in
                                    sendImmediately(climate.setFanMode(mode))
                                }
                            )
                        ) {
                            ForEach(climate.fanModes, id: \.self) { mode in
                                Text(EntityPresentation.climateOptionLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    if climate.supportsSwingMode {
                        Picker(
                            "Oscillation",
                            selection: Binding(
                                get: { climate.swingMode ?? climate.swingModes.first ?? "" },
                                set: { mode in
                                    sendImmediately(climate.setSwingMode(mode))
                                }
                            )
                        ) {
                            ForEach(climate.swingModes, id: \.self) { mode in
                                Text(EntityPresentation.climateOptionLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    if climate.supportsHorizontalSwingMode {
                        Picker(
                            "Oscillation horizontale",
                            selection: Binding(
                                get: {
                                    climate.horizontalSwingMode
                                        ?? climate.horizontalSwingModes.first
                                        ?? ""
                                },
                                set: { mode in
                                    sendImmediately(climate.setHorizontalSwingMode(mode))
                                }
                            )
                        ) {
                            ForEach(climate.horizontalSwingModes, id: \.self) { mode in
                                Text(EntityPresentation.climateOptionLabel(mode)).tag(mode)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)
            }
        }
    }

    private func climateStatus(_ climate: ClimateControlState) -> String {
        let mode = EntityPresentation.climateOptionLabel(climate.hvacMode)
        guard let action = climate.hvacAction,
              action != "idle",
              action != climate.hvacMode else { return mode }
        return "\(mode) · \(EntityPresentation.climateOptionLabel(action))"
    }

    private func sendDebounced(_ call: ServiceCall?) {
        guard let call else { return }
        pendingSend?.cancel()
        pendingSend = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(300))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            pendingSend = nil
            serviceAction(call)
        }
    }

    private func sendImmediately(_ call: ServiceCall?) {
        guard let call else { return }
        pendingSend?.cancel()
        pendingSend = nil
        serviceAction(call)
    }

    private func synchronize(with state: EntityState) {
        guard !isBusy, pendingSend == nil, let climate = ClimateControlState(state) else { return }
        if let value = climate.targetTemperature { targetTemperature = value }
        if let value = climate.targetTemperatureLow { targetTemperatureLow = value }
        if let value = climate.targetTemperatureHigh { targetTemperatureHigh = value }
        if let value = climate.targetHumidity { targetHumidity = value }
    }
}

private struct ClimateValueControl: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let formattedValue: String
    let accessibilityName: String
    let onCommit: (Double) -> Void

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Spacer()
                Text(formattedValue)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
            }

            HStack(spacing: 8) {
                Button {
                    update(value - step)
                } label: {
                    Image(systemName: "minus")
                }
                .accessibilityLabel("Diminuer \(accessibilityName)")

                Slider(
                    value: $value,
                    in: range,
                    step: step,
                    onEditingChanged: { editing in
                        if !editing { onCommit(value) }
                    }
                )
                .accessibilityLabel(accessibilityName)
                .accessibilityValue(formattedValue)

                Button {
                    update(value + step)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Augmenter \(accessibilityName)")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private func update(_ proposedValue: Double) {
        let updated = min(max(proposedValue, range.lowerBound), range.upperBound)
        value = updated
        onCommit(updated)
    }
}

private func formattedClimateMeasurement(
    _ value: Double,
    unit: String?,
    decimalPlaces: Int?,
    step: Double
) -> String {
    let number = formattedClimateNumber(value, decimalPlaces: decimalPlaces, step: step)
    guard let unit, !unit.isEmpty else { return number }
    return "\(number)\u{00A0}\(unit)"
}

private func formattedClimateNumber(
    _ value: Double,
    decimalPlaces: Int? = nil,
    step: Double
) -> String {
    let digits = decimalPlaces.map { min(max($0, 0), 6) }
        ?? automaticFractionDigits(for: step)
    return value.formatted(
        .number
            .locale(.current)
            .grouping(.never)
            .precision(.fractionLength(digits))
    )
}

private func automaticFractionDigits(for step: Double) -> Int {
    guard step > 0, step < 1 else { return 0 }
    for digits in 1...3 where abs(step * pow(10, Double(digits)) - (step * pow(10, Double(digits))).rounded()) < 0.000_001 {
        return digits
    }
    return 2
}

private func shortcutTint(_ shortcut: EntityShortcut, state: EntityState?) -> Color {
    switch shortcut.tint {
    case .automatic:
        switch state?.domain {
        case "light": .yellow
        case "lock", "alarm_control_panel": .green
        case "climate", "sensor": .orange
        case "cover", "garage_door": .blue
        case "media_player": .purple
        default: .accentColor
        }
    case .blue: .blue
    case .green: .green
    case .orange: .orange
    case .red: .red
    case .purple: .purple
    case .pink: .pink
    case .yellow: .yellow
    case .gray: .gray
    }
}

private struct MenuProminentButtonStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }
}

private struct HeaderActionSurface: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
        } else {
            content
                .buttonStyle(.borderless)
        }
    }
}
