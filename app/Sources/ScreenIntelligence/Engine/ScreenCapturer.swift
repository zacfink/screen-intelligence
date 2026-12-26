import AppKit
import ScreenCaptureKit

enum Screen {
    /// The app the keyboard is in, asked fresh each time. Nil when it's this app.
    static func frontApp() -> NSRunningApplication? {
        var focused: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &focused)
        var pid: pid_t = 0
        if let focused { AXUIElementGetPid(focused as! AXUIElement, &pid) }
        let app = pid > 0 ? NSRunningApplication(processIdentifier: pid) : NSWorkspace.shared.frontmostApplication
        return app?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : app
    }

    /// A picture of one app's windows, so nothing else on the screen goes to the model.
    static func capture(_ app: NSRunningApplication?) async throws -> Data {
        guard CGPreflightScreenCaptureAccess() else { throw ModelError("Turn on Screen Recording in Settings, then reopen the app.") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            throw ModelError("No screen to look at.")
        }
        // file pickers and system questions are drawn by helpers, but belong to what's in front
        let helpers = ["com.apple.appkit.xpc.openAndSavePanelService", "com.apple.UserNotificationCenter"]
        let shown = content.applications.filter { $0.processID == app?.processIdentifier || helpers.contains($0.bundleIdentifier) }
        let config = SCStreamConfiguration()
        config.width = min(display.width, 1440)
        config.height = config.width * display.height / max(display.width, 1)
        config.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(display: display, including: shown, exceptingWindows: []), configuration: config)
        guard let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else {
            throw ModelError("Couldn't save the picture of the screen.")
        }
        return jpeg
    }
}
