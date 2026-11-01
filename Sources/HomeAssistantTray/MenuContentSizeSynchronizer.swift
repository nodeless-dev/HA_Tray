import AppKit
import SwiftUI

/// Keeps the private MenuBarExtra window in sync with the current intrinsic
/// SwiftUI height. MenuBarExtra may otherwise retain the largest height ever
/// proposed by a ScrollView, leaving an empty tail after rows disappear.
struct MenuContentSizeSynchronizer: NSViewRepresentable {
    func makeNSView(context: Context) -> MeasuringMenuView {
        let view = MeasuringMenuView()
        view.onMeasuredSizeChange = { [weak coordinator = context.coordinator] view in
            coordinator?.scheduleSynchronization(for: view)
        }
        return view
    }

    func updateNSView(_ nsView: MeasuringMenuView, context: Context) {
        nsView.onMeasuredSizeChange = { [weak coordinator = context.coordinator] view in
            coordinator?.scheduleSynchronization(for: view)
        }
        context.coordinator.scheduleSynchronization(for: nsView)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        private weak var pendingView: MeasuringMenuView?
        private var synchronizationScheduled = false

        func scheduleSynchronization(for view: MeasuringMenuView) {
            pendingView = view
            guard !synchronizationScheduled else { return }
            synchronizationScheduled = true

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                synchronizationScheduled = false
                guard let view = pendingView else { return }
                synchronize(view)
            }
        }

        private func synchronize(_ view: MeasuringMenuView) {
            guard let window = view.window else { return }
            let measured = view.bounds.size
            guard measured.width > 1, measured.height > 1 else { return }

            let oldFrame = window.frame
            let oldContentRect = window.contentRect(forFrameRect: oldFrame)
            guard abs(oldContentRect.height - measured.height) > 0.5 else { return }

            window.contentViewController?.preferredContentSize = measured
            var targetContentRect = oldContentRect
            targetContentRect.size.height = measured.height
            if targetContentRect.width <= 1 { targetContentRect.size.width = measured.width }
            var newFrame = window.frameRect(forContentRect: targetContentRect)
            newFrame.origin.x = oldFrame.origin.x
            newFrame.origin.y = oldFrame.maxY - newFrame.height
            window.setFrame(newFrame, display: true, animate: false)
        }
    }
}

final class MeasuringMenuView: NSView {
    var onMeasuredSizeChange: ((MeasuringMenuView) -> Void)?

    override func setFrameSize(_ newSize: NSSize) {
        let changed = abs(frame.size.width - newSize.width) > 0.5
            || abs(frame.size.height - newSize.height) > 0.5
        super.setFrameSize(newSize)
        if changed { onMeasuredSizeChange?(self) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onMeasuredSizeChange?(self)
    }
}
