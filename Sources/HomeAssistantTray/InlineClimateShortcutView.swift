import AppKit
import HomeAssistantCore
import SwiftUI

/// Compact climate row whose detailed controls unfold inside the same menu,
/// just like the light temperature editor. Home Assistant remains the source
/// of truth: a control is rendered only when the entity advertises the
/// corresponding feature and, for enumerated controls, a non-empty option
/// list.
struct InlineClimateShortcutView: View {
    let shortcut: EntityShortcut
    let state: EntityState
    let climate: ClimateControlState
    let isBusy: Bool
    let isConnected: Bool
    @Binding var expandedClimateShortcutID: UUID?
    let serviceAction: (ServiceCall) -> Void

    @State private var draftTargetTemperature: Double
    @State private var draftTargetTemperatureLow: Double
    @State private var draftTargetTemperatureHigh: Double
    @State private var draftTargetHumidity: Double
    @State private var lastActiveHVACMode: String?
    @State private var pendingSend: Task<Void, Never>?
    @State private var pendingServiceCall: ServiceCall?
    @State private var isHovered = false

    init(
        shortcut: EntityShortcut,
        state: EntityState,
        climate: ClimateControlState,
        isBusy: Bool,
        isConnected: Bool,
        expandedClimateShortcutID: Binding<UUID?>,
        serviceAction: @escaping (ServiceCall) -> Void
    ) {
        self.shortcut = shortcut
        self.state = state
        self.climate = climate
        self.isBusy = isBusy
        self.isConnected = isConnected
        _expandedClimateShortcutID = expandedClimateShortcutID
        self.serviceAction = serviceAction

        _draftTargetTemperature = State(
            initialValue: climate.targetTemperature
                ?? climate.currentTemperature
                ?? climate.minimumTemperature
        )
        _draftTargetTemperatureLow = State(
            initialValue: climate.targetTemperatureLow
                ?? climate.targetTemperature
                ?? climate.minimumTemperature
        )
        _draftTargetTemperatureHigh = State(
            initialValue: climate.targetTemperatureHigh
                ?? climate.targetTemperature
                ?? climate.maximumTemperature
        )
        _draftTargetHumidity = State(
            initialValue: climate.targetHumidity
                ?? climate.currentHumidity
                ?? climate.minimumHumidity
        )
        _lastActiveHVACMode = State(
            initialValue: climate.hvacMode == "off"
                ? climate.hvacModes.first(where: { $0 != "off" })
                : climate.hvacMode
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            if isExpanded {
                VStack(spacing: 0) {
                    if climate.supportsTargetTemperatureRange {
                        temperatureStepperRow(
                            icon: "thermometer-simple",
                            title: "Minimum",
                            value: $draftTargetTemperatureLow,
                            range: climate.minimumTemperature...max(
                                climate.minimumTemperature,
                                min(draftTargetTemperatureHigh, climate.maximumTemperature)
                            ),
                            accessibilityName: "Température minimale"
                        ) { value in
                            let bounded = min(value, draftTargetTemperatureHigh)
                            draftTargetTemperatureLow = bounded
                            sendImmediately(
                                climate.setTargetTemperatureRange(
                                    low: bounded,
                                    high: draftTargetTemperatureHigh
                                )
                            )
                        }

                        temperatureStepperRow(
                            icon: "thermometer-simple",
                            title: "Maximum",
                            value: $draftTargetTemperatureHigh,
                            range: min(
                                climate.maximumTemperature,
                                max(draftTargetTemperatureLow, climate.minimumTemperature)
                            )...climate.maximumTemperature,
                            accessibilityName: "Température maximale"
                        ) { value in
                            let bounded = max(value, draftTargetTemperatureLow)
                            draftTargetTemperatureHigh = bounded
                            sendImmediately(
                                climate.setTargetTemperatureRange(
                                    low: draftTargetTemperatureLow,
                                    high: bounded
                                )
                            )
                        }
                    } else if climate.supportsTargetTemperature {
                        temperatureStepperRow(
                            icon: "thermometer-simple",
                            title: "Consigne",
                            value: $draftTargetTemperature,
                            range: climate.minimumTemperature...climate.maximumTemperature,
                            accessibilityName: "Température cible"
                        ) { value in
                            draftTargetTemperature = snappedTemperature(value)
                            sendImmediately(climate.setTargetTemperature(draftTargetTemperature))
                        }
                    }

                    if climate.supportsTargetHumidity {
                        valueSliderRow(
                            icon: "drop-half",
                            title: "Humidité",
                            value: $draftTargetHumidity,
                            range: climate.minimumHumidity...climate.maximumHumidity,
                            formattedValue: "\(climateNumber(draftTargetHumidity, step: climate.humidityStep))\u{00A0}%",
                            accessibilityName: "Humidité cible",
                            progressColor: .systemBlue
                        ) { value, commitsImmediately in
                            draftTargetHumidity = snapped(
                                value,
                                range: climate.minimumHumidity...climate.maximumHumidity,
                                step: climate.humidityStep
                            )
                            send(
                                climate.setTargetHumidity(draftTargetHumidity),
                                immediately: commitsImmediately
                            )
                        }
                    }

                    if climate.hvacModes.count > 1 {
                        optionRow(
                            icon: contextualModeIcon,
                            title: "Mode",
                            current: climate.hvacMode,
                            options: climate.hvacModes
                        ) { mode in
                            if mode != "off" { lastActiveHVACMode = mode }
                            sendImmediately(climate.setHVACMode(mode))
                        }
                    }

                    if climate.supportsPresetMode {
                        optionRow(
                            icon: "sliders-horizontal",
                            title: "Préréglage",
                            current: climate.presetMode,
                            options: climate.presetModes
                        ) { sendImmediately(climate.setPresetMode($0)) }
                    }

                    if climate.supportsFanMode {
                        optionRow(
                            icon: "fan",
                            title: "Ventilation",
                            current: climate.fanMode,
                            options: climate.fanModes
                        ) { sendImmediately(climate.setFanMode($0)) }
                    }

                    if climate.supportsSwingMode {
                        optionRow(
                            icon: "arrows-left-right",
                            title: "Oscillation",
                            current: climate.swingMode,
                            options: climate.swingModes
                        ) { sendImmediately(climate.setSwingMode($0)) }
                    }

                    if climate.supportsHorizontalSwingMode {
                        optionRow(
                            icon: "arrows-left-right",
                            title: "Horizontale",
                            current: climate.horizontalSwingMode,
                            options: climate.horizontalSwingModes
                        ) { sendImmediately(climate.setHorizontalSwingMode($0)) }
                    }
                }
                .padding(.bottom, ReferenceMenuMetrics.outerInset)
            }
        }
        .background {
            if isHighlighted {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color(nsColor: .selectedContentBackgroundColor))
            }
        }
        .padding(.horizontal, ReferenceMenuMetrics.outerInset)
        .onHover { isHovered = $0 }
        .onAppear { synchronize(force: true) }
        .onChange(of: climate) { _, updatedClimate in
            synchronize(with: updatedClimate, force: false)
        }
        .onChange(of: isBusy) { _, busy in
            if !busy { synchronize(force: true) }
        }
        .onChange(of: climate.entityID) { _, _ in
            discardPendingSend()
            collapseIfNeeded()
            synchronize(force: true)
        }
        .onChange(of: climate.hvacMode) { _, mode in
            if mode == "off" {
                collapseIfNeeded()
            } else {
                lastActiveHVACMode = mode
            }
        }
        .onChange(of: isExpanded) { wasExpanded, expanded in
            if wasExpanded && !expanded { flushPendingSend() }
        }
        .onDisappear {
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

            Color.clear.frame(width: ReferenceMenuMetrics.contentInset)

            Text(name)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(rowForeground)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            Spacer(minLength: 4)

            if showsBatteryBadge {
                BatteryBadge(level: EntityPresentation.batteryLevel(for: state))
                    .controlSize(.mini)
                Color.clear.frame(width: ReferenceMenuMetrics.contentInset)
            }

            Button {
                guard canExpand else { return }
                expandedClimateShortcutID = isExpanded ? nil : shortcut.id
            } label: {
                Text(compactTemperatureText)
                    .font(.system(size: 11, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(rowSecondaryForeground)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
                    .frame(
                        width: ReferenceMenuMetrics.climateTemperatureWidth,
                        alignment: .trailing
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canExpand)

            if canTogglePower {
                Color.clear.frame(width: ReferenceMenuMetrics.contentInset)
                CompactMenuToggle(
                    isOn: isOn,
                    isEnabled: controlsEnabled && !isBusy
                ) { enabled in
                    if !enabled { collapseIfNeeded() }
                    sendImmediately(powerCall(enabled: enabled))
                }
                .accessibilityLabel("\(isOn ? "Éteindre" : "Allumer") \(name)")
            }
        }
        .frame(
            maxWidth: .infinity,
            minHeight: ReferenceMenuMetrics.rowHeight,
            maxHeight: ReferenceMenuMetrics.rowHeight
        )
        .padding(.horizontal, ReferenceMenuMetrics.contentInset)
        .contentShape(Rectangle())
        .accessibilityLabel(name)
        .accessibilityValue(accessibilityValue)
        .accessibilityHint(canExpand ? (isExpanded ? "Masquer les réglages" : "Afficher les réglages") : "")
    }

    private func temperatureStepperRow(
        icon: String,
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        accessibilityName: String,
        onCommit: @escaping (Double) -> Void
    ) -> some View {
        detailRow(icon: icon, title: title) {
            CompactTemperatureStepper(
                value: value,
                range: range,
                step: climate.temperatureStep,
                fractionDigits: temperatureFractionDigits,
                unit: compactTemperatureUnit,
                isEnabled: controlsEnabled && !isBusy,
                isHighlighted: true,
                onCommit: onCommit
            )
            .frame(width: 110, height: 20)
            .accessibilityLabel(accessibilityName)
        }
    }

    private func valueSliderRow(
        icon: String,
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        formattedValue: String,
        accessibilityName: String,
        progressColor: NSColor,
        onChange: @escaping (Double, Bool) -> Void
    ) -> some View {
        detailRow(icon: icon, title: title) {
            Text(formattedValue)
                .font(.system(size: 11, weight: .regular))
                .monospacedDigit()
                .foregroundStyle(rowSecondaryForeground)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(width: 42, alignment: .trailing)

            CompactMenuSlider(
                value: value,
                range: range,
                isEnabled: controlsEnabled && !isBusy,
                isHighlighted: true,
                progressColor: progressColor,
                onChange: { onChange($0, false) },
                onCommit: { onChange($0, true) }
            )
            .frame(
                width: ReferenceMenuMetrics.sliderWidth,
                height: ReferenceMenuMetrics.sliderHeight
            )
            .accessibilityLabel(accessibilityName)
            .accessibilityValue(formattedValue)
        }
    }

    private func optionRow(
        icon: String,
        title: String,
        current: String?,
        options: [String],
        action: @escaping (String) -> Void
    ) -> some View {
        detailRow(icon: icon, title: title) {
            Menu {
                ForEach(options, id: \.self) { option in
                    Button {
                        action(option)
                    } label: {
                        if option == current {
                            Label(
                                EntityPresentation.climateOptionLabel(option),
                                systemImage: "checkmark"
                            )
                        } else {
                            Text(EntityPresentation.climateOptionLabel(option))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(current.map(EntityPresentation.climateOptionLabel) ?? "Choisir…")
                        .font(.system(size: 12, weight: .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(rowSecondaryForeground)
                .padding(.horizontal, 7)
                .frame(width: 122, height: 21, alignment: .trailing)
                .background {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(
                            isHighlighted
                                ? Color.white.opacity(0.16)
                                : Color(nsColor: .controlBackgroundColor).opacity(0.75)
                        )
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .controlSize(.small)
            .disabled(!controlsEnabled || isBusy)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(title)
            .accessibilityValue(current.map(EntityPresentation.climateOptionLabel) ?? "Aucune sélection")
        }
    }

    private func detailRow<Control: View>(
        icon: String,
        title: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 0) {
            ReferenceGlyph(name: icon, color: rowForeground)
                .frame(
                    width: ReferenceMenuMetrics.iconSize,
                    height: ReferenceMenuMetrics.iconSize
                )
            Color.clear.frame(width: ReferenceMenuMetrics.contentInset)
            Text(title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(rowForeground)
                .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: ReferenceMenuMetrics.contentInset) {
                control()
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(
            maxWidth: .infinity,
            minHeight: ReferenceMenuMetrics.rowHeight,
            maxHeight: ReferenceMenuMetrics.rowHeight
        )
        .padding(.horizontal, ReferenceMenuMetrics.contentInset)
    }

    private var name: String {
        shortcut.trimmedName ?? state.friendlyName
    }

    private var isOn: Bool {
        climate.hvacMode != "off"
    }

    private var isExpanded: Bool {
        isOn && canExpand && expandedClimateShortcutID == shortcut.id
    }

    private var canExpand: Bool {
        isOn && hasDetailedControls && controlsEnabled
    }

    private var hasDetailedControls: Bool {
        climate.supportsTargetTemperature
            || climate.supportsTargetTemperatureRange
            || climate.supportsTargetHumidity
            || climate.hvacModes.count > 1
            || climate.supportsPresetMode
            || climate.supportsFanMode
            || climate.supportsSwingMode
            || climate.supportsHorizontalSwingMode
    }

    private var canTogglePower: Bool {
        let canTurnOn = climate.supportsTurnOn || climate.hvacModes.contains(where: { $0 != "off" })
        let canTurnOff = climate.supportsTurnOff || climate.hvacModes.contains("off")
        return canTurnOn && canTurnOff
    }

    private var controlsEnabled: Bool {
        isConnected && state.canReceiveCommands
    }

    private var isHighlighted: Bool {
        isHovered || isExpanded
    }

    private var rowForeground: Color {
        if isHighlighted { return Color(nsColor: .selectedMenuItemTextColor) }
        return state.isUnavailable ? .secondary : .primary
    }

    private var rowSecondaryForeground: Color {
        if isHighlighted { return Color(nsColor: .selectedMenuItemTextColor) }
        return state.isUnavailable ? .orange : .secondary
    }

    private var compactTemperatureText: String {
        guard let value = climate.currentTemperature ?? climate.targetTemperature else { return "—" }
        return "\(climateNumber(value, step: climate.temperatureStep))°"
    }

    private func temperatureText(_ value: Double) -> String {
        let unit = climate.temperatureUnit?.isEmpty == false ? climate.temperatureUnit! : "°"
        return "\(climateNumber(value, step: climate.temperatureStep))\u{00A0}\(unit)"
    }

    private var temperatureFractionDigits: Int {
        shortcut.decimalPlaces.map { min(max($0, 0), 6) }
            ?? automaticFractionDigits(step: climate.temperatureStep)
    }

    private var compactTemperatureUnit: String {
        climate.temperatureUnit?.isEmpty == false ? climate.temperatureUnit! : "°"
    }

    private func climateNumber(_ value: Double, step: Double) -> String {
        let digits = shortcut.decimalPlaces.map { min(max($0, 0), 6) }
            ?? automaticFractionDigits(step: step)
        return value.formatted(
            .number
                .locale(.current)
                .grouping(.never)
                .precision(.fractionLength(digits))
        )
    }

    private func automaticFractionDigits(step: Double) -> Int {
        guard step > 0, step < 1 else { return 0 }
        for digits in 1...3 {
            let scaled = step * pow(10, Double(digits))
            if abs(scaled - scaled.rounded()) < 0.000_001 { return digits }
        }
        return 2
    }

    private var contextualModeIcon: String {
        switch (climate.hvacAction ?? climate.hvacMode).lowercased() {
        case "heat", "heating", "preheating": "fire"
        case "cool", "cooling", "defrosting": "snowflake"
        case "dry", "drying": "drop"
        case "fan", "fan_only": "fan"
        default: "thermometer-simple"
        }
    }

    private var climateProgressColor: NSColor {
        switch (climate.hvacAction ?? climate.hvacMode).lowercased() {
        case "heat", "heating", "preheating": .systemOrange
        case "cool", "cooling", "defrosting": .systemBlue
        case "dry", "drying": .systemTeal
        default: .controlAccentColor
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

    private var accessibilityValue: String {
        let status = EntityPresentation.climateOptionLabel(climate.hvacMode)
        return "\(compactTemperatureText), \(status)"
    }

    private func powerCall(enabled: Bool) -> ServiceCall? {
        if enabled {
            if let call = climate.turnOn() { return call }
            let mode = lastActiveHVACMode.flatMap { climate.hvacModes.contains($0) ? $0 : nil }
                ?? climate.hvacModes.first(where: { $0 != "off" })
            return mode.flatMap(climate.setHVACMode)
        }
        return climate.turnOff() ?? climate.setHVACMode("off")
    }

    private func snappedTemperature(_ value: Double) -> Double {
        snapped(
            value,
            range: climate.minimumTemperature...climate.maximumTemperature,
            step: climate.temperatureStep
        )
    }

    private func snapped(
        _ value: Double,
        range: ClosedRange<Double>,
        step: Double
    ) -> Double {
        let clamped = min(max(value, range.lowerBound), range.upperBound)
        guard step > 0 else { return clamped }
        let value = range.lowerBound
            + ((clamped - range.lowerBound) / step).rounded() * step
        return min(max(value, range.lowerBound), range.upperBound)
    }

    private func send(_ call: ServiceCall?, immediately: Bool) {
        immediately ? sendImmediately(call) : sendDebounced(call)
    }

    private func sendDebounced(_ call: ServiceCall?) {
        guard let call else { return }
        pendingSend?.cancel()
        pendingServiceCall = call
        pendingSend = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(220))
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

    private func collapseIfNeeded() {
        if expandedClimateShortcutID == shortcut.id {
            expandedClimateShortcutID = nil
        }
    }

    private func synchronize(force: Bool) {
        synchronize(with: climate, force: force)
    }

    private func synchronize(with climate: ClimateControlState, force: Bool) {
        guard force || (!isBusy && pendingSend == nil) else { return }
        if let value = climate.targetTemperature { draftTargetTemperature = value }
        if let value = climate.targetTemperatureLow { draftTargetTemperatureLow = value }
        if let value = climate.targetTemperatureHigh { draftTargetTemperatureHigh = value }
        if let value = climate.targetHumidity { draftTargetHumidity = value }
        if climate.hvacMode != "off" { lastActiveHVACMode = climate.hvacMode }
    }
}

/// Horizontal set-point editor inspired by Itsyhome's compact temperature
/// stepper. The arrows apply the device-advertised step while the centre field
/// remains directly editable for an exact value.
private struct CompactTemperatureStepper: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let fractionDigits: Int
    let unit: String
    let isEnabled: Bool
    let isHighlighted: Bool
    let onCommit: (Double) -> Void

    func makeNSView(context: Context) -> CompactTemperatureStepperControl {
        let control = CompactTemperatureStepperControl()
        configure(control)
        return control
    }

    func updateNSView(_ control: CompactTemperatureStepperControl, context: Context) {
        configure(control)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: CompactTemperatureStepperControl,
        context: Context
    ) -> CGSize? {
        CGSize(width: 110, height: 20)
    }

    private func configure(_ control: CompactTemperatureStepperControl) {
        control.minimumValue = range.lowerBound
        control.maximumValue = range.upperBound
        control.step = step
        control.fractionDigits = fractionDigits
        control.unit = unit
        control.isEnabled = isEnabled
        control.usesHighlightedAppearance = isHighlighted
        control.onCommit = { newValue in
            value = newValue
            onCommit(newValue)
        }
        if !control.isEditingValue {
            control.setValue(value)
        }
    }
}

/// AppKit owns text editing here so clicking the value does not close the
/// status panel. It also gives the two arrow buttons stable 20 pt hit targets.
private final class CompactTemperatureStepperControl: NSControl, NSTextFieldDelegate {
    var minimumValue = 7.0 {
        didSet { reconcileConfiguration() }
    }
    var maximumValue = 35.0 {
        didSet { reconcileConfiguration() }
    }
    var step = 0.5 {
        didSet { reconcileConfiguration() }
    }
    var fractionDigits = 1 {
        didSet {
            fractionDigits = min(max(fractionDigits, 0), 6)
            refreshTextUnlessEditing()
        }
    }
    var unit = "°" {
        didSet {
            unitLabel.stringValue = unit
            needsLayout = true
        }
    }
    var usesHighlightedAppearance = false {
        didSet { updateAppearance() }
    }
    var onCommit: ((Double) -> Void)?
    private(set) var isEditingValue = false

    private var storedValue = 20.0
    private let decrementButton = NSButton()
    private let incrementButton = NSButton()
    private let valueField = NSTextField()
    private let unitLabel = NSTextField(labelWithString: "°")
    private let valueBackgroundLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 110, height: 20)
    }

    override var isEnabled: Bool {
        didSet {
            decrementButton.isEnabled = isEnabled && storedValue > minimumValue
            incrementButton.isEnabled = isEnabled && storedValue < maximumValue
            valueField.isEditable = isEnabled
            alphaValue = isEnabled ? 1 : 0.55
        }
    }

    func setValue(_ value: Double) {
        storedValue = normalized(value)
        refreshTextUnlessEditing()
        updateButtonAvailability()
        setAccessibilityValue(storedValue)
    }

    private func configure() {
        wantsLayer = true
        layer?.masksToBounds = false
        valueBackgroundLayer.cornerRadius = 4
        valueBackgroundLayer.borderWidth = 0.5
        layer?.addSublayer(valueBackgroundLayer)

        configureArrowButton(
            decrementButton,
            symbol: "chevron.left",
            accessibilityLabel: "Diminuer la consigne",
            action: #selector(decrement)
        )
        configureArrowButton(
            incrementButton,
            symbol: "chevron.right",
            accessibilityLabel: "Augmenter la consigne",
            action: #selector(increment)
        )

        valueField.isBordered = false
        valueField.drawsBackground = false
        valueField.focusRingType = .none
        valueField.alignment = .right
        valueField.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        valueField.lineBreakMode = .byClipping
        valueField.maximumNumberOfLines = 1
        valueField.delegate = self
        valueField.target = self
        valueField.action = #selector(commitTypedValue)
        valueField.setAccessibilityLabel("Consigne")

        unitLabel.alignment = .left
        unitLabel.font = .systemFont(ofSize: 10, weight: .regular)
        unitLabel.lineBreakMode = .byClipping
        unitLabel.maximumNumberOfLines = 1
        unitLabel.setAccessibilityElement(false)

        addSubview(decrementButton)
        addSubview(valueField)
        addSubview(unitLabel)
        addSubview(incrementButton)

        setAccessibilityElement(true)
        setAccessibilityRole(.incrementor)
        updateAppearance()
        setValue(storedValue)
    }

    private func configureArrowButton(
        _ button: NSButton,
        symbol: String,
        accessibilityLabel: String,
        action: Selector
    ) {
        button.isBordered = false
        button.image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: accessibilityLabel
        )
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.target = self
        button.action = action
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.setAccessibilityLabel(accessibilityLabel)
    }

    override func layout() {
        super.layout()
        let controlHeight = min(bounds.height, 20)
        let y = (bounds.height - controlHeight) / 2
        decrementButton.frame = NSRect(x: 0, y: y, width: 20, height: controlHeight)
        valueBackgroundLayer.frame = CGRect(x: 24, y: y, width: 62, height: controlHeight)
        valueField.frame = NSRect(x: 27, y: y + 2, width: 37, height: 16)
        unitLabel.frame = NSRect(x: 65, y: y + 2, width: 18, height: 16)
        incrementButton.frame = NSRect(x: 90, y: y, width: 20, height: controlHeight)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let foreground = usesHighlightedAppearance
                ? NSColor.selectedMenuItemTextColor
                : NSColor.secondaryLabelColor
            let buttonBackground = usesHighlightedAppearance
                ? NSColor.white.withAlphaComponent(0.16)
                : NSColor.secondaryLabelColor.withAlphaComponent(0.10)
            let fieldBackground = usesHighlightedAppearance
                ? NSColor.white.withAlphaComponent(0.12)
                : NSColor.controlBackgroundColor.withAlphaComponent(0.72)
            let border = usesHighlightedAppearance
                ? NSColor.white.withAlphaComponent(0.20)
                : NSColor.separatorColor.withAlphaComponent(0.45)

            decrementButton.contentTintColor = foreground
            incrementButton.contentTintColor = foreground
            valueField.textColor = foreground
            unitLabel.textColor = foreground
            decrementButton.layer?.backgroundColor = buttonBackground.cgColor
            incrementButton.layer?.backgroundColor = buttonBackground.cgColor
            valueBackgroundLayer.backgroundColor = fieldBackground.cgColor
            valueBackgroundLayer.borderColor = border.cgColor
        }
    }

    @objc private func decrement() {
        apply(storedValue - validStep)
    }

    @objc private func increment() {
        apply(storedValue + validStep)
    }

    @objc private func commitTypedValue() {
        commitEditorContents()
        window?.makeFirstResponder(nil)
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        isEditingValue = true
        if let editor = valueField.currentEditor() {
            editor.selectedRange = NSRange(location: 0, length: valueField.stringValue.utf16.count)
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        commitEditorContents()
        isEditingValue = false
        refreshTextUnlessEditing()
    }

    private func commitEditorContents() {
        guard let parsedValue = parsed(valueField.stringValue) else {
            valueField.stringValue = formattedValue(storedValue)
            NSSound.beep()
            return
        }
        apply(parsedValue)
    }

    private func apply(_ proposedValue: Double) {
        let newValue = normalized(proposedValue)
        let changed = abs(newValue - storedValue) > 0.000_001
        storedValue = newValue
        valueField.stringValue = formattedValue(newValue)
        updateButtonAvailability()
        setAccessibilityValue(newValue)
        if changed { onCommit?(newValue) }
    }

    private func reconcileConfiguration() {
        if maximumValue < minimumValue { maximumValue = minimumValue }
        storedValue = normalized(storedValue)
        refreshTextUnlessEditing()
        updateButtonAvailability()
    }

    private var validStep: Double {
        step.isFinite && step > 0 ? step : 0.5
    }

    private func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return minimumValue }
        let clamped = min(max(value, minimumValue), maximumValue)
        let snapped = minimumValue
            + ((clamped - minimumValue) / validStep).rounded() * validStep
        return min(max(snapped, minimumValue), maximumValue)
    }

    private func parsed(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let formatter = NumberFormatter()
        formatter.locale = .current
        formatter.numberStyle = .decimal
        formatter.generatesDecimalNumbers = false
        if let number = formatter.number(from: trimmed) {
            return number.doubleValue
        }

        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func formattedValue(_ value: Double) -> String {
        value.formatted(
            .number
                .locale(.current)
                .grouping(.never)
                .precision(.fractionLength(fractionDigits))
        )
    }

    private func refreshTextUnlessEditing() {
        guard !isEditingValue else { return }
        valueField.stringValue = formattedValue(storedValue)
    }

    private func updateButtonAvailability() {
        decrementButton.isEnabled = isEnabled && storedValue > minimumValue + 0.000_001
        incrementButton.isEnabled = isEnabled && storedValue < maximumValue - 0.000_001
        valueField.isEditable = isEnabled
    }
}

private struct ReferenceGlyph: View {
    let name: String
    let color: Color

    var body: some View {
        Group {
            if let image = ReferenceMenuIcons.image(named: name) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.template)
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .scaledToFit()
            }
        }
        .foregroundStyle(color)
        .accessibilityHidden(true)
    }

    private var fallbackSymbol: String {
        switch name {
        case "drop", "drop-half": "drop"
        case "fan": "fan"
        case "fire": "flame"
        case "snowflake": "snowflake"
        case "arrows-left-right": "arrow.left.and.right"
        case "sliders-horizontal": "slider.horizontal.3"
        default: "thermometer.medium"
        }
    }
}
