import AppKit
import ScreenCaptureKit

enum Screen {
    /// The app being used, asked fresh each time. While our panel has the keyboard that's still the app behind it.
    static func frontApp() -> NSRunningApplication? {
        var focused: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute as CFString, &focused)
        var pid: pid_t = 0
        if let focused { AXUIElementGetPid(focused as! AXUIElement, &pid) }
        let own = ProcessInfo.processInfo.processIdentifier
        if pid > 0 && pid != own, let app = NSRunningApplication(processIdentifier: pid) { return app }
        // opened from Finder or Spotlight, this app is the one in front; the menu bar still belongs to the app behind it
        let shared = NSWorkspace.shared
        let front = shared.frontmostApplication?.processIdentifier == own ? shared.menuBarOwningApplication : shared.frontmostApplication
        return front?.processIdentifier == own ? nil : front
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
        let hasWindow = content.windows.contains { w in shown.contains { $0.processID == w.owningApplication?.processID } }
        guard hasWindow else { return blank }  // macOS refuses to picture an app with no window open
        let config = SCStreamConfiguration()
        config.width = min(display.width, 1440)
        config.height = config.width * display.height / max(display.width, 1)
        config.showsCursor = false
        let filter = SCContentFilter(display: display, including: shown, exceptingWindows: [])
        let image: CGImage
        do {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        } catch {  // a window that closed at that very moment: once more
            try await Task.sleep(for: .milliseconds(400))
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        return jpeg(NSBitmapImageRep(cgImage: image))
    }

    private static func jpeg(_ image: NSBitmapImageRep) -> Data {
        image.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) ?? Data()
    }

    static var blank: Data {
        jpeg(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200, bitsPerSample: 8, samplesPerPixel: 3,
                              hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!)
    }
}
