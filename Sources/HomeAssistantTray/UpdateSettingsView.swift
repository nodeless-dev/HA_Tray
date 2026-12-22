import Foundation
import HomeAssistantCore
import Observation
import SwiftUI

@MainActor
@Observable
final class AppUpdates {
    enum Status {
        case idle, checking, current, noRelease
        case available(GitHubRelease)
        case failed(String)
    }

    static let automaticKey = "updates.checkOnLaunch"

    private(set) var status = Status.idle
    let installedVersion: String?

    init(installedVersion: String? = nil) {
        self.installedVersion = installedVersion
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    var hasUpdate: Bool {
        if case .available = status { return true }
        return false
    }

    func checkAtLaunchIfNeeded() async {
        guard UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
        guard installedVersion != nil, case .idle = status else { return }
        await check()
    }

    func check() async {
        guard let installedVersion else { return }
        if case .checking = status { return }
        let previous = status
        status = .checking
        do {
            if let release = try await GitHubReleases.latest() {
                status = try release.isNewer(than: installedVersion) ? .available(release) : .current
            } else {
                status = .noRelease
            }
        } catch {
            if Task.isCancelled {
                status = previous
            } else if let failure = error as? GitHubReleases.Failure {
                status = .failed(failure.localizedDescription)
            } else {
                status = .failed(GitHubReleases.Failure.unavailable.localizedDescription)
            }
        }
    }
}

struct UpdateSettingsView: View {
    @Environment(AppUpdates.self) private var updates
    @AppStorage(AppUpdates.automaticKey) private var autoCheck = true

    var body: some View {
        Form {
            Section {
                LabeledContent("Version installée", value: updates.installedVersion ?? "Développement")
                LabeledContent {
                    Button("Rechercher maintenant") {
                        Task { await updates.check() }
                    }
                    .disabled(updates.installedVersion == nil || isChecking)
                } label: {
                    updateStatus
                }

                if case .available(let release) = updates.status {
                    if let installer = release.installerURL {
                        Link(destination: installer) {
                            Label("Télécharger sur GitHub", systemImage: "arrow.down.circle")
                        }
                    }
                    Link("Afficher les notes de version", destination: release.pageURL)
                } else {
                    Link("Voir les versions sur GitHub", destination: GitHubReleases.releasesURL)
                }
            } header: {
                Text("Versions de HA Tray")
            } footer: {
                if case .available(let release) = updates.status, release.installerURL != nil {
                    Text("Après le téléchargement, quittez HA Tray et remplacez l’application dans Applications.")
                }
            }

            Section {
                Toggle("Rechercher automatiquement au lancement", isOn: $autoCheck)
            } footer: {
                Text("La recherche au lancement envoie une requête à GitHub. Les nouvelles versions apparaissent dans cette rubrique.")
            }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
    }

    private var isChecking: Bool {
        if case .checking = updates.status { return true }
        return false
    }

    @ViewBuilder
    private var updateStatus: some View {
        switch updates.status {
        case .idle:
            Text("Recherche de mise à jour")
        case .checking:
            ProgressView("Recherche en cours…").controlSize(.small)
        case .current:
            Label("HA Tray est à jour", systemImage: "checkmark.circle")
        case .noRelease:
            Text("Aucune version stable publiée")
        case .available(let release):
            Label("Version \(release.tagName) disponible", systemImage: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
        }
    }
}
