import AppKit
import CoreGraphics
import SwiftUI

@MainActor
final class TargetGlowController {
    private var window: NSWindow?
    private let pad: CGFloat = 34
    private let topExtra: CGFloat = 42

    /// Finds the frontmost normal window that does not belong to Screen Intelligence.
    func captureFrontmostTargetWindow() -> TargetWindowInfo? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        // Primary display height for Quartz (top-left) -> AppKit (bottom-left) conversion
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 1440

        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32, pid != ownPID else { continue }
            guard let owner = entry[kCGWindowOwnerName as String] as? String else { continue }
            if owner == "Window Server" || owner == "Dock" || owner == "Control Center" { continue }

            guard let boundsDict = entry[kCGWindowBounds as String] as? [String: CGFloat],
                  let x = boundsDict["X"],
                  let y = boundsDict["Y"],
                  let w = boundsDict["Width"],
                  let h = boundsDict["Height"],
                  w >= 120, h >= 80 else { continue }

            let appKitY = primaryHeight - y - h
            let rect = CGRect(x: x, y: appKitY, width: w, height: h)
            let winNum = entry[kCGWindowNumber as String] as? Int ?? 0
            return TargetWindowInfo(appName: owner, frame: rect, windowNumber: winNum)
        }
        return nil
    }

    func update(target: TargetWindowInfo?, state: GlowState) {
        guard let target, state != .hidden else {
            hide()
            return
        }

        let overlayFrame = CGRect(
            x: target.frame.minX - pad,
            y: target.frame.minY - pad,
            width: target.frame.width + pad * 2,
            height: target.frame.height + pad * 2 + topExtra
        )

        let win = ensureWindow(frame: overlayFrame)
        win.setFrame(overlayFrame, display: true)

        let view = TargetGlowOverlayView(
            targetSize: target.frame.size,
            pad: pad,
            topExtra: topExtra,
            glowState: state
        )
        win.contentView = NSHostingView(rootView: view)
        win.orderFrontRegardless()
    }

    func hide() {
        window?.orderOut(nil)
    }

    private func ensureWindow(frame: CGRect) -> NSWindow {
        if let existing = window {
            return existing
        }
        let win = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.ignoresMouseEvents = true
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        self.window = win
        return win
    }
}

private struct TargetGlowOverlayView: View {
    let targetSize: CGSize
    let pad: CGFloat
    let topExtra: CGFloat
    let glowState: GlowState

    private var strokeColor: Color {
        switch glowState {
        case .hidden: return .clear
        case .working: return Color(red: 167/255, green: 139/255, blue: 250/255) // #a78bfa
        case .done: return Color(red: 74/255, green: 222/255, blue: 128/255)     // #4ade80
        case .stopped: return Color(red: 251/255, green: 191/255, blue: 36/255)  // #fbbf24
        }
    }

    private var shadowColor: Color {
        switch glowState {
        case .hidden: return .clear
        case .working: return Color(red: 124/255, green: 92/255, blue: 255/255).opacity(0.65)
        case .done: return Color(red: 34/255, green: 197/255, blue: 94/255).opacity(0.45)
        case .stopped: return Color(red: 245/255, green: 158/255, blue: 11/255).opacity(0.55)
        }
    }

    private var pillBg: Color {
        switch glowState {
        case .hidden: return .clear
        case .working: return Color(red: 76/255, green: 48/255, blue: 170/255).opacity(0.82)
        case .done: return Color(red: 22/255, green: 101/255, blue: 52/255).opacity(0.82)
        case .stopped: return Color(red: 146/255, green: 64/255, blue: 14/255).opacity(0.86)
        }
    }

    private var dotColor: Color {
        switch glowState {
        case .hidden: return .clear
        case .working: return Color(red: 196/255, green: 181/255, blue: 253/255)
        case .done: return Color(red: 74/255, green: 222/255, blue: 128/255)
        case .stopped: return Color(red: 251/255, green: 191/255, blue: 36/255)
        }
    }

    private var pillText: String {
        switch glowState {
        case .hidden: return ""
        case .working: return "Screen Intelligence is working here"
        case .done(let app): return "Finished in \(app)"
        case .stopped: return "Stopped, nothing else will happen"
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Floating status pill right above the target window's top-left corner
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(pillText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(pillBg)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 1))
            )
            .offset(x: pad, y: pad + topExtra - 34)

            // Thin glowing border around the exact target window frame
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(strokeColor.opacity(0.95), lineWidth: 2)
                .shadow(color: shadowColor, radius: 18, x: 0, y: 0)
                .shadow(color: shadowColor, radius: 6, x: 0, y: 0)
                .frame(width: targetSize.width, height: targetSize.height)
                .offset(x: pad, y: pad + topExtra)
        }
        .frame(
            width: targetSize.width + pad * 2,
            height: targetSize.height + pad * 2 + topExtra,
            alignment: .topLeading
        )
        .allowsHitTesting(false)
    }
}
