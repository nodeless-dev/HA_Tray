import AppKit
import SwiftUI

/// Presents SwiftUI content in a borderless panel attached to the window that
/// hosts the view. It is intentionally small and transient so a category reads
/// like a native menu submenu while still supporting rich SwiftUI controls.
struct AdjacentMenuPanelPresenter: NSViewRepresentable {
    let isPresented: Bool
    let content: AnyView
    let onDismiss: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onDismiss: onDismiss)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.postsFrameChangedNotifications = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.onDismiss = onDismiss
        context.coordinator.update(
            parentWindow: nsView.window,
            isPresented: isPresented,
            content: content
        )

        // During the first update SwiftUI has not necessarily attached the
        // representable to its MenuBarExtra window yet.
        if isPresented, nsView.window == nil {
            DispatchQueue.main.async { [weak nsView, weak coordinator = context.coordinator] in
                guard let nsView, let coordinator else { return }
                coordinator.update(
                    parentWindow: nsView.window,
                    isPresented: true,
                    content: content
                )
            }
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close(notify: false)
    }

    @MainActor
    final class Coordinator: NSObject {
        var onDismiss: () -> Void

        private weak var parentWindow: NSWindow?
        private var panel: AdjacentMenuPanel?
        private var hostingController: NSHostingController<AnyView>?
        private var parentCloseObserver: NSObjectProtocol?

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func update(
            parentWindow: NSWindow?,
            isPresented: Bool,
            content: AnyView
        ) {
            guard isPresented else {
                close(notify: false)
                return
            }
            guard let parentWindow else { return }

            observe(parentWindow)

            if let hostingController {
                hostingController.rootView = content
            } else {
                createPanel(content: content)
            }

            guard let panel, let hostingController else { return }
            resize(panel, hostingController: hostingController, beside: parentWindow)

            if panel.parent !== parentWindow {
                panel.parent?.removeChildWindow(panel)
                parentWindow.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)

            // Root-view replacement and SwiftUI preference propagation do not
            // always finish in the same layout pass. A second measurement on
            // the next main-loop turn keeps collapsing/expanding rows exact.
            DispatchQueue.main.async { [weak self, weak panel, weak parentWindow] in
                guard let self, let panel, let parentWindow,
                      self.panel === panel,
                      let hostingController = self.hostingController else { return }
                self.resize(panel, hostingController: hostingController, beside: parentWindow)
            }
        }

        func close(notify: Bool) {
            if let parentCloseObserver {
                NotificationCenter.default.removeObserver(parentCloseObserver)
                self.parentCloseObserver = nil
            }
            parentWindow = nil

            guard let panel else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            self.panel = nil
            hostingController = nil
            if notify {
                onDismiss()
            }
        }

        private func createPanel(content: AnyView) {
            let hostingController = NSHostingController(rootView: content)
            hostingController.sizingOptions = [.preferredContentSize]
            hostingController.view.wantsLayer = true
            hostingController.view.layer?.backgroundColor = NSColor.clear.cgColor

            let visualEffect = NSVisualEffectView(frame: .zero)
            visualEffect.material = .menu
            visualEffect.blendingMode = .behindWindow
            visualEffect.state = .active
            visualEffect.wantsLayer = true
            visualEffect.layer?.cornerRadius = 10
            visualEffect.layer?.cornerCurve = .continuous
            visualEffect.layer?.masksToBounds = true
            visualEffect.layer?.borderWidth = 0.5
            visualEffect.layer?.borderColor = NSColor.separatorColor
                .withAlphaComponent(0.45)
                .cgColor

            let hostedView = hostingController.view
            hostedView.translatesAutoresizingMaskIntoConstraints = false
            visualEffect.addSubview(hostedView)
            NSLayoutConstraint.activate([
                hostedView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
                hostedView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
                hostedView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
                hostedView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
            ])

            let panel = AdjacentMenuPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: true
            )
            panel.contentView = visualEffect
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.transient, .fullScreenAuxiliary]
            panel.dismissAction = { [weak self] in
                self?.close(notify: true)
            }

            self.hostingController = hostingController
            self.panel = panel
        }

        private func resize(
            _ panel: NSPanel,
            hostingController: NSHostingController<AnyView>,
            beside parentWindow: NSWindow
        ) {
            let availableHeight = max(
                1,
                (parentWindow.screen ?? NSScreen.main)?.visibleFrame.height ?? 10_000
            )
            let fittingSize = hostingController.sizeThatFits(
                in: NSSize(width: 260, height: availableHeight)
            )
            let size = NSSize(
                width: 260,
                height: max(1, ceil(fittingSize.height))
            )
            if abs(panel.frame.width - size.width) > 0.5
                || abs(panel.frame.height - size.height) > 0.5 {
                panel.setContentSize(size)
            }
            position(panel, beside: parentWindow)
        }

        private func observe(_ parentWindow: NSWindow) {
            guard self.parentWindow !== parentWindow else { return }

            if let parentCloseObserver {
                NotificationCenter.default.removeObserver(parentCloseObserver)
            }

            self.parentWindow = parentWindow
            parentCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: parentWindow,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.close(notify: true)
                }
            }
        }

        private func position(_ panel: NSPanel, beside parentWindow: NSWindow) {
            let parentFrame = parentWindow.frame
            let screenFrame = (parentWindow.screen ?? NSScreen.main)?.visibleFrame ?? parentFrame
            let panelSize = panel.frame.size
            let gap: CGFloat = 2

            let leftOrigin = parentFrame.minX - panelSize.width - gap
            let rightOrigin = parentFrame.maxX + gap
            let x: CGFloat
            if leftOrigin >= screenFrame.minX {
                x = leftOrigin
            } else if rightOrigin + panelSize.width <= screenFrame.maxX {
                x = rightOrigin
            } else {
                x = max(
                    screenFrame.minX,
                    min(leftOrigin, screenFrame.maxX - panelSize.width)
                )
            }

            let topAlignedY = parentFrame.maxY - panelSize.height
            let y = max(
                screenFrame.minY,
                min(topAlignedY, screenFrame.maxY - panelSize.height)
            )
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }
    }
}

@MainActor
private final class AdjacentMenuPanel: NSPanel {
    var dismissAction: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        dismissAction?()
    }
}
