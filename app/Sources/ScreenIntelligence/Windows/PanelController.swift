import AppKit
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PanelController {
    let window: FloatingPanel
    private let state: AppState

    init(state: AppState) {
        self.state = state
        window = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: PanelView.width + 2 * PanelView.margin, height: 52 + 2 * PanelView.margin),
                               styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        window.title = "Screen Intelligence"
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        if #available(macOS 26, *) { window.hasShadow = false } else { window.hasShadow = true }  // glass brings its own
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false

        let content = NSHostingView(rootView: PanelView(state: state))
        content.sizingOptions = []
        window.contentView = content
        state.onPanelHeight = { [weak self] in self?.fit(height: $0) }
        place()
    }

    /// Upper middle of the screen the mouse is on, where Spotlight sits.
    private func place() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        window.setFrameOrigin(NSPoint(x: (area.midX - window.frame.width / 2).rounded(),
                                      y: (area.maxY - area.height * 0.14 - window.frame.height + PanelView.margin).rounded()))
    }

    /// The top edge stays put while the panel grows and shrinks.
    private func fit(height: CGFloat) {
        var frame = window.frame
        let height = height + 2 * PanelView.margin
        guard height > 2 * PanelView.margin, abs(frame.height - height) > 0.5 else { return }
        frame.origin.y = frame.maxY - height
        frame.size.height = height
        window.setFrame(frame, display: true)
        window.invalidateShadow()
    }

    /// The shortcut: get the box, or put it away if you're already in it.
    func toggle() {
        window.isKeyWindow && !state.isRunning ? hide() : show()
    }

    func show() {
        // moved to a screen that's gone, or never shown: start from the usual place
        if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) { place() }
        window.orderFrontRegardless()
        guard state.phase != .acting else { return }  // the keyboard belongs to the app being used
        window.makeKey()
    }

    func hide() {
        window.orderOut(nil)
        if state.phase != .idle { state.clear() }  // a request you haven't sent stays
    }

    /// While steps run, clicks pass through the panel, keys go to the app being used, and screenshots leave the panel out.
    func phaseChanged(_ phase: Phase) {
        let acting = phase == .acting
        window.ignoresMouseEvents = acting
        window.sharingType = acting ? .none : .readOnly
        if phase == .confirming {  // Y and N come here
            window.orderFrontRegardless()
            window.makeKey()
        }
        guard window.isVisible else {
            if phase == .done || phase == .stopped { window.orderFrontRegardless() }
            return
        }
        guard acting else { return }
        // A risky step turns into a question right away. Letting go of the keyboard and grabbing it back that fast
        // confuses macOS, so let go only once the step is really under way (desk takes longer than this to start).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [window, state] in
            guard state.phase == .acting, window.isVisible, window.isKeyWindow else { return }
            window.orderOut(nil)  // the only way to give up the keyboard without activating another app
            window.orderFrontRegardless()
        }
    }
}
