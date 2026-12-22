import Foundation
import HomeAssistantCore
import Observation
import SwiftUI
#if HA_TRAY_SPARKLE
import Sparkle
#endif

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
    #if HA_TRAY_SPARKLE
    let sparkleController = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
    )
    #endif

    init(installedVersion: String? = nil) {
        self.installedVersion = installedVersion
            ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    func checkAtLaunchIfNeeded() async {
        #if HA_TRAY_SPARKLE
        sparkleController.startUpdater()
        sparkleController.updater.automaticallyChecksForUpdates = false
        #else
        guard UserDefaults.standard.object(forKey: Self.automaticKey) as? Bool ?? true else { return }
        guard installedVersion != nil, case .idle = status else { return }
        await check()
        #endif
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

struct UpdateSettingsSections: View {
    @Environment(AppUpdates.self) private var updates
    @AppStorage(AppUpdates.automaticKey) private var autoCheck = true

    var body: some View {
        #if HA_TRAY_SPARKLE
        SparkleUpdateSection(controller: updates.sparkleController, installedVersion: updates.installedVersion)
        #else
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
            Text("Mises à jour")
        } footer: {
            if case .available(let release) = updates.status, release.installerURL != nil {
                Text("Après le téléchargement, quittez HA Tray et remplacez l’application dans Applications.")
            }
        }

        Section {
            Toggle("Rechercher automatiquement au lancement", isOn: $autoCheck)
        } footer: {
            Text("La recherche au lancement consulte les versions stables publiées sur GitHub.")
        }
        #endif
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

#if HA_TRAY_SPARKLE
private struct SparkleUpdateSection: View {
    let controller: SPUStandardUpdaterController
    let installedVersion: String?
    @State private var canCheck = false

    var body: some View {
        Section("Mises à jour") {
            LabeledContent("Version installée", value: installedVersion ?? "—")
            Button("Rechercher une mise à jour…") {
                controller.checkForUpdates(nil)
            }
            .disabled(!canCheck)
        }
        .onReceive(controller.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}
#endif
