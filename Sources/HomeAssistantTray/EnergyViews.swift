import HomeAssistantCore
import SwiftUI

struct EnergySettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var selectedMetric: EnergyMetric?

    var body: some View {
        let widget = model.configuration.energyWidget
        Form {
            Section {
                Toggle("Afficher le widget dans le menu", isOn: enableBinding)
            } footer: {
                Text("Le widget suit les réglages d’actualisation de HA Tray.")
            }

            Section {
                ForEach(EnergyMetric.allCases) { metric in
                    EnergySensorRow(metric: metric, entityID: widget[metric]) {
                        selectedMetric = metric
                    }
                }
            } header: {
                Text("Capteurs Home Assistant")
            } footer: {
                Text("Choisissez la puissance instantanée pour la production et la consommation (W ou kW), et le niveau de charge pour la batterie (%).")
            }

            if widget.isEnabled, !widget.activeEntityIDs.isEmpty {
                Section("Aperçu") {
                    EnergyReadingsView(configuration: widget)
                }
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
        .sheet(item: $selectedMetric) { metric in
            SettingsSensorPicker(
                mode: .energy(metric),
                selection: widget[metric].map { [$0] } ?? []
            ) { selectedIDs in
                var updated = model.configuration.energyWidget
                updated[metric] = selectedIDs.first
                model.updateEnergyWidget(updated)
            }
        }
    }

    private var enableBinding: Binding<Bool> {
        Binding {
            model.configuration.energyWidget.isEnabled
        } set: { enabled in
            var widget = model.configuration.energyWidget
            widget.isEnabled = enabled
            model.updateEnergyWidget(widget)
        }
    }
}

private struct EnergySensorRow: View {
    let metric: EnergyMetric
    let entityID: String?
    let choose: () -> Void

    var body: some View {
        LabeledContent {
            Button(entityID == nil ? "Choisir…" : "Modifier…", action: choose)
                .accessibilityLabel("Choisir le capteur — \(metric.settingsTitle)")
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(metric.settingsTitle)
                    Text(entityID ?? "Aucun capteur sélectionné")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(entityID ?? "")
                }
            } icon: {
                Image(systemName: metric.symbol)
                    .foregroundStyle(metric.tint)
            }
        }
    }
}

struct MenuEnergyWidget: View {
    let configuration: EnergyWidgetConfiguration
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Énergie")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Régler les capteurs d’énergie")
                .accessibilityLabel("Régler les capteurs d’énergie")
            }

            if configuration.activeEntityIDs.isEmpty {
                Button("Choisir les capteurs…", action: openSettings)
                    .buttonStyle(.link)
            } else {
                EnergyReadingsView(configuration: configuration)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
    }
}

private struct EnergyReadingsView: View {
    @Environment(AppModel.self) private var model
    let configuration: EnergyWidgetConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                ForEach(EnergyMetric.allCases) { metric in
                    EnergyReadingTile(
                        metric: metric,
                        entityID: configuration[metric],
                        isConnected: model.connectionStatus.isConnected
                    )
                }
            }
            if !model.connectionStatus.isConnected {
                Text(model.connectionStatus.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct EnergyReadingTile: View {
    @Environment(AppModel.self) private var model
    let metric: EnergyMetric
    let entityID: String?
    let isConnected: Bool

    var body: some View {
        let state = isConnected ? entityID.flatMap { model.state(for: $0) } : nil
        let formatted = state.flatMap(metric.value(from:)).map(metric.formatted)
        let status = missingReadingStatus(state)
        VStack(alignment: .leading, spacing: 4) {
            Label(metric.title, systemImage: metric.symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .labelStyle(EnergyLabelStyle(tint: metric.tint))
            Text(formatted ?? "—")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(formatted != nil ? Color.primary : Color.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
        .help(formatted == nil ? status : state?.friendlyName ?? metric.settingsTitle)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metric.settingsTitle)
        .accessibilityValue(formatted ?? status)
    }

    private func missingReadingStatus(_ state: EntityState?) -> String {
        if entityID == nil { return "Capteur non configuré" }
        if let state, !state.isUnavailable, !metric.accepts(unit: state.unitOfMeasurement) {
            return "Unité incompatible"
        }
        return "Valeur indisponible"
    }
}

private struct EnergyLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.foregroundStyle(tint)
            configuration.title.lineLimit(1)
        }
    }
}

extension EnergyMetric {
    var title: String {
        switch self {
        case .solar: "Solaire"
        case .home: "Maison"
        case .battery: "Batterie"
        }
    }

    var settingsTitle: String {
        switch self {
        case .solar: "Production solaire"
        case .home: "Consommation de la maison"
        case .battery: "Charge de la batterie"
        }
    }

    var symbol: String {
        switch self {
        case .solar: "sun.max.fill"
        case .home: "house.fill"
        case .battery: "battery.75percent"
        }
    }

    var tint: Color {
        switch self {
        case .solar: .orange
        case .home: .blue
        case .battery: .green
        }
    }

    func formatted(_ value: Double) -> String {
        if self == .battery {
            return (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
        }
        let (divisor, unit): (Double, String) = switch abs(value) {
        case 1e12...: (1e12, "TW")
        case 1e9...: (1e9, "GW")
        case 1e6...: (1e6, "MW")
        case 1e3...: (1e3, "kW")
        case 0.001..<1: (0.001, "mW")
        default: (1, "W")
        }
        return "\((value / divisor).formatted(.number.precision(.fractionLength(0...2))))\u{00a0}\(unit)"
    }
}
