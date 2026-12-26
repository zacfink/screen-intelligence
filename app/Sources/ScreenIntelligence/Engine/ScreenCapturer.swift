import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

struct CapturedScreen: Sendable {
    let jpegData: Data
    let displayWidth: CGFloat
    let displayHeight: CGFloat
    let imageWidth: Int
    let imageHeight: Int
}

enum ScreenCaptureError: LocalizedError {
    case permissionDenied
    case noDisplayFound
    case encodingFailed

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Screen Recording permission is required. Enable it in System Settings and reopen Screen Intelligence."
        case .noDisplayFound:
            return "No active display found to capture."
        case .encodingFailed:
            return "Could not encode the captured screenshot."
        }
    }
}

enum ScreenCapturer {
    static func captureMainDisplayExcludingSelf(maxWidth: Int = 1440) async throws -> CapturedScreen {
        guard CGPreflightScreenCaptureAccess() else {
            throw ScreenCaptureError.permissionDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw ScreenCaptureError.noDisplayFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])

        let displayWidth = CGFloat(display.width)
        let displayHeight = CGFloat(display.height)
        let targetWidth = min(Int(displayWidth), maxWidth)
        let scale = CGFloat(targetWidth) / max(displayWidth, 1)
        let targetHeight = max(1, Int((displayHeight * scale).rounded()))

        let config = SCStreamConfiguration()
        config.width = targetWidth
        config.height = targetHeight
        config.showsCursor = false
        config.scalesToFit = true

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard let jpeg = encodeJPEG(cgImage: cgImage, quality: 0.78) else {
            throw ScreenCaptureError.encodingFailed
        }

        return CapturedScreen(
            jpegData: jpeg,
            displayWidth: displayWidth,
            displayHeight: displayHeight,
            imageWidth: cgImage.width,
            imageHeight: cgImage.height
        )
    }

    private static func encodeJPEG(cgImage: CGImage, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
