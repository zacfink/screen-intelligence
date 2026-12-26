import AppKit
import SwiftUI

@main
enum Launcher {
    static func main() {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            DeskRunner.selfTest()
        } else if let i = args.firstIndex(of: "--steps"), args.count > i + 2 {
            // ScreenIntelligence --steps "Notes" 'press cmd+n' 'type "hi"': run steps with no panel, to test the runner
            let finished = DispatchSemaphore(value: 0)
            Task.detached {
                var app = args[i + 1]
                for step in args[(i + 2)...] {
                    let result = try? await DeskRunner.run(step: step, app: app, confirmed: false)
                    print("\(step) -> \(result.map { "\($0)" } ?? "cancelled")")
                    if case .opened(let name)? = result { app = name } else if result != .done { break }
                }
                finished.signal()
            }
            finished.wait()
        } else {
            ScreenIntelligenceApp.main()
        }
    }
}

struct ScreenIntelligenceApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(state: appDelegate.state, permissions: appDelegate.permissions)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    let permissions = PermissionsManager()

    private var statusItem: NSStatusItem?
    private var panelController: PanelController?
    private var glowController = TargetGlowController()
    private var hotkeyManager = HotkeyManager()
    private var settingsWindow: NSWindow?
    private var permissionsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        setupStatusItem()
        setupPanelAndCallbacks()
        setupHotkeys()

        // Show permissions onboarding on first run if permissions are missing
        let hasSeenOnboarding = UserDefaults.standard.bool(forKey: "si.hasSeenOnboarding")
        if !permissions.allGranted && !hasSeenOnboarding {
            openPermissionsWindow()
        } else {
            panelController?.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotkeyManager.stop()
        glowController.hide()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "sparkles.rectangle.stack", accessibilityDescription: "Screen Intelligence")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle Panel", action: #selector(togglePanelAction), keyEquivalent: "")
        menu.addItem(withTitle: "Run Scripted Demo", action: #selector(runDemoAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",")
        menu.addItem(withTitle: "Permissions…", action: #selector(openPermissionsAction), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Screen Intelligence", action: #selector(quitAction), keyEquivalent: "q")

        for menuItem in menu.items {
            menuItem.target = self
        }
        item.menu = menu
        self.statusItem = item
    }

    private func setupPanelAndCallbacks() {
        let controller = PanelController(state: state) { [weak self] in
            self?.handleSubmit()
        }
        self.panelController = controller

        state.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        state.onOpenPermissions = { [weak self] in
            self?.openPermissionsWindow()
        }
        state.onHidePanel = { [weak self] in
            self?.panelController?.hide()
            if self?.state.isRunActive == false {
                self?.glowController.hide()
            }
        }
        state.onShortcutChanged = { [weak self] shortcut in
            self?.hotkeyManager.register(shortcut: shortcut)
        }
        state.onPhaseChanged = { [weak self] phase in
            if case .running = phase { self?.panelController?.setActing(true) } else { self?.panelController?.setActing(false) }
        }
        state.findTargetWindow = { [weak self] in
            self?.glowController.captureFrontmostTargetWindow()
        }
        state.onGlowUpdated = { [weak self] target, glow in
            self?.glowController.update(target: target, state: glow)
        }
    }

    private func setupHotkeys() {
        hotkeyManager.onSummonToggle = { [weak self] in
            guard let self else { return }
            self.panelController?.toggle()
        }

        hotkeyManager.onEscape = { [weak self] in
            guard let self else { return false }
            if self.state.isPressingEscape { return false }
            if self.state.isRunActive {
                self.state.stopRun()
                return true
            }
            if let panel = self.panelController?.panel, panel.isVisible && panel.isKeyWindow {
                self.panelController?.hide()
                return true
            }
            return false
        }

        hotkeyManager.start(shortcut: state.summonShortcut)
    }

    private func handleSubmit() {
        let target = glowController.captureFrontmostTargetWindow()
        state.startRun(target: target)
    }

    @objc private func togglePanelAction() {
        panelController?.toggle()
    }

    @objc private func runDemoAction() {
        panelController?.show()
        let target = glowController.captureFrontmostTargetWindow()
        state.startScriptedDemoRun(target: target)
    }

    @objc private func openSettingsAction() {
        openSettingsWindow()
    }

    @objc private func openPermissionsAction() {
        openPermissionsWindow()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }

    func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 470),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Screen Intelligence Settings"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(
            rootView: SettingsView(state: state, permissions: permissions)
        )
        self.settingsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openPermissionsWindow() {
        if let existing = permissionsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 470, height: 340),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Permissions"
        win.isReleasedWhenClosed = false
        win.center()
        win.contentView = NSHostingView(
            rootView: PermissionsView(permissions: permissions) { [weak self] in
                UserDefaults.standard.set(true, forKey: "si.hasSeenOnboarding")
                self?.permissionsWindow?.close()
                self?.panelController?.show()
            }
        )
        self.permissionsWindow = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
