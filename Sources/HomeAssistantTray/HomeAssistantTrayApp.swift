import AppKit
import HomeAssistantCore
import SwiftUI

@MainActor
private final class HAApplicationDelegate: NSObject, NSApplicationDelegate {
    var shouldTerminate: (() -> Bool)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        shouldTerminate?() == false ? .terminateCancel : .terminateNow
    }
}

@main
struct HomeAssistantTrayApp: App {
    @NSApplicationDelegateAdaptor(HAApplicationDelegate.self) private var appDelegate
    @State private var model = AppModel()
    @State private var updates = AppUpdates()
    @StateObject private var settingsCoordinator = SettingsWindowCoordinator()
    @State private var handledLaunchArguments = false

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView()
                .environment(model)
                .environment(\.openHASettings) {
                    settingsCoordinator.open(model: model, updates: updates)
                }
                .task { model.start() }
        } label: {
            MenuBarLabelView()
                .environment(model)
                .task {
                    model.start()
                    appDelegate.shouldTerminate = { [weak coordinator = settingsCoordinator] in
                        coordinator?.confirmApplicationTermination() ?? true
                    }
                    settingsCoordinator.prepare()
                    guard !handledLaunchArguments else { return }
                    handledLaunchArguments = true
                    if ProcessInfo.processInfo.arguments.contains("--open-settings") {
                        settingsCoordinator.open(model: model, updates: updates)
                    }
                    await updates.checkAtLaunchIfNeeded()
                }
            .background(StatusItemAnchor())
        }
        .menuBarExtraStyle(.window)

    }
}

private struct MenuBarLabelView: View {
    @Environment(AppModel.self) private var model

    @ViewBuilder
    var body: some View {
        if let state = model.menuBarState {
            Label {
                Text(state)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .monospacedDigit()
                    .id(state)
                    .help(state)
            } icon: {
                Image(systemName: validatedSymbol(model.menuBarSymbol))
            }
            .labelStyle(.titleAndIcon)
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(accessibilityLabel)
        } else {
            // The per-shortcut "no icon" preference only affects its row.
            // A status item must always retain a visible, clickable symbol.
            Image(systemName: validatedSymbol(model.menuBarSymbol))
                .accessibilityLabel(accessibilityLabel)
        }
    }

    private var accessibilityLabel: String {
        if let shortcut = model.primaryShortcut,
           let state = model.state(for: shortcut.entityID) {
            return "Home Assistant, \(state.friendlyName), \(EntityPresentation.formattedState(state, decimalPlaces: shortcut.decimalPlaces))"
        }
        return "Home Assistant"
    }
}

private final class SymbolValidationCache: @unchecked Sendable {
    static let shared = SymbolValidationCache()

    private let values: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 256
        return cache
    }()

    func validated(_ requested: String, fallback: String) -> String {
        let key = "\(requested)\u{0}\(fallback)" as NSString
        if let cached = values.object(forKey: key) { return cached as String }
        let result = NSImage(systemSymbolName: requested, accessibilityDescription: nil) == nil
            ? fallback
            : requested
        values.setObject(result as NSString, forKey: key)
        return result
    }
}

func validatedSymbol(_ requested: String, fallback: String = "house") -> String {
    SymbolValidationCache.shared.validated(requested, fallback: fallback)
}

@MainActor
final class StatusItemLocation {
    static let shared = StatusItemLocation()
    weak var view: NSView?

    func containsMouse() -> Bool {
        guard let view, let window = view.window else { return false }
        let frame = window.convertToScreen(view.convert(view.bounds, to: nil))
        return frame.insetBy(dx: -4, dy: -4).contains(NSEvent.mouseLocation)
    }
}

private struct StatusItemAnchor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        StatusItemLocation.shared.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        StatusItemLocation.shared.view = view
    }
}
