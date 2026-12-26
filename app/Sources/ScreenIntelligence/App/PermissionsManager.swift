import AppKit
import Observation

/// The two macOS permissions the app needs, rechecked every second while Settings is open.
@MainActor
@Observable
final class PermissionsManager {
    private(set) var screenRecording = CGPreflightScreenCaptureAccess()
    private(set) var accessibility = AXIsProcessTrusted()
    var allGranted: Bool { screenRecording && accessibility }

    func watch() async {
        while !Task.isCancelled {
            screenRecording = CGPreflightScreenCaptureAccess()
            accessibility = AXIsProcessTrusted()
            try? await Task.sleep(for: .seconds(1))
        }
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        open("Privacy_ScreenCapture")
    }

    func requestAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        open("Privacy_Accessibility")
    }

    private func open(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}
