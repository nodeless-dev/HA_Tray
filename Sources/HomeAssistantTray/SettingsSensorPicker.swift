import HomeAssistantCore
import SwiftUI

struct SettingsSensorPicker: View {
    enum Mode {
        case energy(EnergyMetric)
        case roomFooters

        var title: String {
            switch self {
            case .energy(let metric): metric.settingsTitle
            case .roomFooters: "Capteurs par pièce"
            }
        }

        var allowsMultiple: Bool {
            if case .roomFooters = self { return true }
            return false
        }

        func includes(_ item: EntityCatalogItem) -> Bool {
            switch self {
            case .roomFooters:
                item.domain == "sensor" && (item.deviceClass == "temperature" || item.deviceClass == "humidity")
            case .energy(let metric):
                metric.accepts(unit: item.unitOfMeasurement)
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selection: [String]
    @State private var search = ""
    @State private var candidates: [EntityCatalogItem] = []
    @State private var showsManualEntry = false
    @State private var manualEntityID = ""
    @State private var refreshGeneration = 0

    let mode: Mode
    let save: ([String]) -> Void

    init(mode: Mode, selection: [String], save: @escaping ([String]) -> Void) {
        self.mode = mode
        self.save = save
        _selection = State(initialValue: selection)
        _manualEntityID = State(initialValue: mode.allowsMultiple ? "" : selection.first ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(mode.title)
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)

            HStack {
                TextField("Rechercher par nom ou identifiant", text: $search)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .disabled(showsManualEntry)
                Button {
                    refreshGeneration += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Recharger la liste des capteurs")
                .help("Recharger la liste des capteurs")
                .disabled(catalogEndpoint == nil || model.isLoadingEntityCatalog || showsManualEntry)
            }

            Group {
                if showsManualEntry {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Identifiant de l’entité", text: $manualEntityID, prompt: Text("sensor.mon_capteur"))
                            .textFieldStyle(.roundedBorder)
                        if !manualEntityID.isEmpty, manualID == nil {
                            Text("Utilisez le format domaine.nom.")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        }
                        Spacer()
                    }
                    .padding(16)
                } else if model.isLoadingEntityCatalog && candidates.isEmpty {
                    ProgressView("Chargement des capteurs…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if candidates.isEmpty {
                    ContentUnavailableView(
                        emptyTitle,
                        systemImage: "sensor",
                        description: Text(emptyDescription)
                    )
                } else {
                    List(candidates) { item in
                        Button {
                            select(item.entityID)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.friendlyName)
                                    Text(item.entityID)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(item.formattedState)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .opacity(selection.contains(item.entityID) ? 1 : 0)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selection.contains(item.entityID) ? .isSelected : [])
                    }
                }
            }
            .frame(height: 270)
            .frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if let error = model.entityCatalogError, !candidates.isEmpty, !showsManualEntry {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                if !mode.allowsMultiple {
                    Button(showsManualEntry ? "Afficher la liste" : "Saisir un identifiant…") {
                        showsManualEntry.toggle()
                    }
                    if !selection.isEmpty || !manualEntityID.isEmpty {
                        Button("Retirer", role: .destructive) { finish([]) }
                    }
                } else {
                    Text("\(selection.count) sélectionnés")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !selection.isEmpty {
                        Button("Tout désélectionner") { selection.removeAll() }
                    }
                }
                Spacer()
                Button("Annuler") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Valider") {
                    finish(showsManualEntry ? manualID.map { [$0] } ?? [] : selection)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(showsManualEntry ? manualID == nil : (!mode.allowsMultiple && selection.isEmpty))
            }
        }
        .padding(20)
        .frame(width: 520)
        .onAppear { model.beginUsingEntityCatalog() }
        .onDisappear { model.endUsingEntityCatalog() }
        .onChange(of: model.allEntities, initial: true) { _, _ in applySearch() }
        .onChange(of: search) { _, _ in applySearch() }
        .task(id: CatalogRequest(url: catalogEndpoint, generation: refreshGeneration)) {
            if catalogEndpoint != nil {
                await model.loadEntityCatalog(force: refreshGeneration > 0)
            }
        }
    }

    private struct CatalogRequest: Equatable {
        let url: URL?
        let generation: Int
    }

    private var catalogEndpoint: URL? {
        model.connectionStatus.isConnected ? model.activeURL : nil
    }

    private var emptyTitle: String {
        if catalogEndpoint == nil { return "Home Assistant est déconnecté" }
        return search.isEmpty ? "Aucun capteur compatible" : "Aucun résultat"
    }

    private var emptyDescription: String {
        if catalogEndpoint == nil {
            return mode.allowsMultiple
                ? "Connectez Home Assistant pour afficher les capteurs."
                : "Vous pouvez saisir l’identifiant du capteur si vous le connaissez."
        }
        if let error = model.entityCatalogError { return error }
        return search.isEmpty ? "Vérifiez les unités des capteurs dans Home Assistant." : "Essayez un autre nom ou identifiant."
    }

    private var manualID: String? {
        let id = manualEntityID.trimmingCharacters(in: .whitespacesAndNewlines)
        return EntityShortcut.isValidEntityID(id) ? id : nil
    }

    private func applySearch() {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        candidates = model.allEntities.filter { item in
            mode.includes(item) && (query.isEmpty
                || item.friendlyName.localizedCaseInsensitiveContains(query)
                || item.entityID.localizedCaseInsensitiveContains(query))
        }
    }

    private func select(_ id: String) {
        guard mode.allowsMultiple else {
            selection = [id]
            manualEntityID = id
            return
        }
        if let index = selection.firstIndex(of: id) {
            selection.remove(at: index)
        } else {
            selection.append(id)
        }
    }

    private func finish(_ ids: [String]) {
        save(ids)
        dismiss()
    }
}
