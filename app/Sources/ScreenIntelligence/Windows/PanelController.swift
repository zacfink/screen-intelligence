import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController {
    let panel: FloatingPanel
    private let state: AppState
    private var onSubmit: (() -> Void)?

    init(state: AppState, onSubmit: @escaping () -> Void) {
        self.state = state
        self.onSubmit = onSubmit

        let initialRect = NSRect(x: 0, y: 0, width: 460, height: 180)
        panel = FloatingPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .utilityWindow

        let rootView = OverlayPanelView(state: state, onSubmit: onSubmit)
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        panel.contentView = hosting

        positionInitial()
        state.onPanelHeight = { [weak self] in self?.fit(height: $0) }
    }

    var isVisible: Bool {
        panel.isVisible
    }

    func positionInitial() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let size = panel.frame.size
        let x = vf.midX - size.width / 2
        let y = vf.maxY - size.height - 84
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    /// Grow and shrink with the step list. The top edge stays put, so nothing jumps or gets cut off.
    private func fit(height: CGFloat) {
        var frame = panel.frame
        guard height > 0, abs(frame.height - height) > 0.5 else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
    }

    func toggle() {
        if panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    /// While steps run, clicks pass through the panel, keys go to the app being used, and screenshots leave it out.
    func setActing(_ acting: Bool) {
        guard acting != panel.ignoresMouseEvents else { return }
        panel.ignoresMouseEvents = acting
        panel.sharingType = acting ? .none : .readOnly
        if acting && panel.isVisible {
            panel.orderOut(nil)  // the only way to give up the keyboard without activating another app
            panel.orderFrontRegardless()
        }
    }

    func hide() {
        panel.orderOut(nil)
    }
}
