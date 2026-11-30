import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers

/// One-shot screenshots, kept in memory only (NFR-03). Nothing here touches the disk.
enum Capture {
    static let maxWidth = 1280          // contract: at most 1280 px wide
    static let jpegQuality = 0.8

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }
    @discardableResult static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// The display the learner is working on: the one under the mouse, else the main one.
    static func screenUnderCursor() -> NSScreen {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Captures `screen` (without Firefly's own windows), scales to <= 1280 px wide, returns base64 JPEG.
    static func jpegBase64(of screen: NSScreen) async throws -> String {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) ?? content.displays.first else {
            throw CaptureError.noDisplay
        }
        let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        let scale = min(1.0, Double(maxWidth) / Double(display.width))
        cfg.width = max(1, Int(Double(display.width) * scale))
        cfg.height = max(1, Int(Double(display.height) * scale))
        cfg.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
        return try encode(image)
    }

    static func encode(_ image: CGImage) throws -> String {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CaptureError.encode
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw CaptureError.encode }
        return (data as Data).base64EncodedString()
    }
}

enum CaptureError: Error { case noDisplay, encode }
