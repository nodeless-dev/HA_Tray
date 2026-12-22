import AppKit
import SwiftUI

extension Notification.Name {
    static let haDiscardConnectionDraft = Notification.Name("HA_Tray_Discard_Connection_Draft")
}

@MainActor
final class SettingsWindowCoordinator: NSObject, ObservableObject, NSWindowDelegate {
    /// Keep a recently closed window briefly so an accidental close/reopen stays
    /// instantaneous, then release the SwiftUI hierarchy and its transient data.
    private static let closedWindowRetention: Duration = .seconds(30)

    private var settingsWindow: NSWindow?
    private var demoteTask: Task<Void, Never>?
    private var releaseTask: Task<Void, Never>?
    private var releaseGeneration = 0
    private var settingsAreDirty = false

    func prepare() {
        UserDefaults.standard.set(false, forKey: SettingsNavigation.addShortcutKey)
    }

    func open(model: AppModel, updates: AppUpdates) {
        cancelScheduledWindowRelease()
        demoteTask?.cancel()
        demoteTask = nil
        if !NSApplication.shared.setActivationPolicy(.regular) {
            NSLog("HA Tray: impossible d’activer temporairement l’icône du Dock")
        }

        let settingsWindow = makeWindowIfNeeded(model: model, updates: updates)
        NSApplication.shared.unhide(nil)
        if settingsWindow.isMiniaturized {
            settingsWindow.deminiaturize(nil)
        }
        settingsWindow.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        settingsWindow.makeKeyAndOrderFront(nil)
    }

    func confirmApplicationTermination() -> Bool {
        guard let settingsWindow, settingsWindow.isVisible else { return true }
        settingsWindow.performClose(nil)
        return !settingsWindow.isVisible
    }

    private func makeWindowIfNeeded(model: AppModel, updates: AppUpdates) -> NSWindow {
        if let settingsWindow { return settingsWindow }

        let rootView = SettingsView(titleAction: { [weak self] title in
            self?.settingsWindow?.title = title
            self?.settingsWindow?.subtitle = ""
        })
            .environment(model)
            .environment(updates)
            .environment(\.reportHASettingsDirty) { [weak self] isDirty in
                self?.settingsAreDirty = isDirty
            }
        let controller = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: controller)
        let savedDestination = UserDefaults.standard.string(forKey: SettingsNavigation.destinationKey)
            .flatMap(SettingsDestination.init(rawValue:)) ?? .connection
        window.title = "\(savedDestination.title) — HA Tray"
        window.identifier = NSUserInterfaceItemIdentifier("HA_Tray_Settings")
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.toolbarStyle = .unified
        let toolbar = NSToolbar(identifier: NSToolbar.Identifier("HA_Tray_Settings_Toolbar"))
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        if #unavailable(macOS 15) {
            toolbar.showsBaselineSeparator = false
        }
        window.toolbar = toolbar
        window.tabbingMode = .disallowed
        window.autorecalculatesKeyViewLoop = true
        window.backgroundColor = .windowBackgroundColor
        window.setContentSize(NSSize(width: 980, height: 680))
        window.contentMinSize = NSSize(width: 800, height: 580)
        // ARC owns this window through `settingsWindow`. Letting AppKit release it
        // as well can leave that Swift reference dangling between willClose and
        // the notification task, then crash when the menu opens Settings again.
        window.isReleasedWhenClosed = false
        let frameName = "HA_Tray_Settings_Window"
        if !window.setFrameUsingName(frameName) {
            window.center()
        }
        window.setFrameAutosaveName(frameName)
        window.delegate = self
        settingsWindow = window
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              settingsWindow === window else { return }
        settingsAreDirty = false
        UserDefaults.standard.set(false, forKey: SettingsNavigation.addShortcutKey)
        NotificationCenter.default.post(name: .haDiscardConnectionDraft, object: nil)
        scheduleDockDemotion()
        scheduleWindowRelease(window)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard settingsAreDirty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Modifications non enregistrées"
        alert.informativeText = "Enregistrez la configuration de connexion avant de fermer, ou abandonnez vos modifications."
        alert.addButton(withTitle: "Annuler")
        alert.addButton(withTitle: "Fermer sans enregistrer")
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            settingsAreDirty = false
            NotificationCenter.default.post(name: .haDiscardConnectionDraft, object: nil)
            return true
        }
        return false
    }

    private func scheduleDockDemotion() {
        demoteTask?.cancel()
        demoteTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled,
                  let self,
                  self.settingsWindow?.isVisible != true else { return }
            if !NSApplication.shared.setActivationPolicy(.accessory) {
                NSLog("HA Tray: impossible de retirer l’icône temporaire du Dock")
            }
            self.demoteTask = nil
        }
    }

    private func cancelScheduledWindowRelease() {
        releaseGeneration &+= 1
        releaseTask?.cancel()
        releaseTask = nil
    }

    private func scheduleWindowRelease(_ window: NSWindow) {
        cancelScheduledWindowRelease()
        let generation = releaseGeneration
        releaseTask = Task { @MainActor [weak self, weak window] in
            do {
                try await Task.sleep(for: Self.closedWindowRetention)
            } catch {
                return
            }

            guard let self,
                  let window,
                  self.releaseGeneration == generation,
                  self.settingsWindow === window,
                  !window.isVisible else { return }

            // Break the window -> hosting controller -> SwiftUI hierarchy chain
            // explicitly so its catalogue views and other transient allocations
            // can be reclaimed as soon as the retention period expires.
            window.delegate = nil
            window.contentViewController = nil
            self.settingsWindow = nil
            self.releaseTask = nil
        }
    }
}

private struct SettingsWindowAccessor: EnvironmentKey {
    static let defaultValue: @MainActor () -> Void = {}
}

private struct SettingsDirtyReporter: EnvironmentKey {
    static let defaultValue: @MainActor (Bool) -> Void = { _ in }
}

extension EnvironmentValues {
    var openHASettings: @MainActor () -> Void {
        get { self[SettingsWindowAccessor.self] }
        set { self[SettingsWindowAccessor.self] = newValue }
    }

    var reportHASettingsDirty: @MainActor (Bool) -> Void {
        get { self[SettingsDirtyReporter.self] }
        set { self[SettingsDirtyReporter.self] = newValue }
    }
}
