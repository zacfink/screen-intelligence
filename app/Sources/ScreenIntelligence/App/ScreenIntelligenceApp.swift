import AppKit
import SwiftUI

@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            CommandLineMode.finish { await SelfTest.run() }
        } else if let i = args.firstIndex(of: "--ask"), args.count > i + 1 {
            CommandLineMode.finish { await CommandLineMode.ask(args[i + 1]) }
        } else {
            ScreenIntelligenceApp.main()
        }
    }
}

struct ScreenIntelligenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("Screen Intelligence", systemImage: "cursorarrow.rays") {
            Button("Show or Hide") { delegate.panel?.toggle() }
            Button("Settings…") { delegate.openSettings() }
            Divider()
            Button("Quit Screen Intelligence") { NSApp.terminate(nil) }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    let permissions = PermissionsManager()
    private(set) var panel: PanelController?
    private let hotkeys = HotkeyManager()
    private var settings: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let panel = PanelController(state: state)
        self.panel = panel

        state.onOpenSettings = { [weak self] in self?.openSettings() }
        state.onShortcutChanged = { [weak self] in self?.hotkeys.register(shortcut: $0) }
        state.onPhaseChanged = { [weak panel] in panel?.phaseChanged($0) }
        hotkeys.onSummonToggle = { [weak panel] in panel?.toggle() }
        hotkeys.onEscape = { [weak self] in self?.escape() ?? false }
        hotkeys.onKey = { [weak self, weak panel] event in
            guard let self, let panel, panel.window.isKeyWindow else { return false }
            if event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "," {
                self.openSettings()  // the menu bar icon can be hidden when the bar is full
                return true
            }
            guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
            return self.state.answerKey(event.charactersIgnoringModifiers?.lowercased() ?? "", isRepeat: event.isARepeat)
        }
        hotkeys.start(shortcut: state.shortcut)

        guard permissions.allGranted else { return openSettings() }
        // macOS is still moving the keyboard around while an app launches; asking too early gets a panel you can't type in
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { panel.show() }
    }

    /// Opening the app again (Finder, Spotlight) brings the panel back.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        panel?.show()
        return false
    }

    private func escape() -> Bool {
        if state.isPressingEscape { return false }
        if state.isRunning {
            state.stop()
            return true
        }
        if let panel, panel.window.isKeyWindow {
            panel.hide()
            return true
        }
        return false
    }

    func openSettings() {
        if settings == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(state: state, permissions: permissions)))
            window.title = "Screen Intelligence"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        if !state.isRunning { panel?.window.orderOut(nil) }  // it would cover Settings
        settings?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
