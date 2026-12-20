import AppKit

/// The capture pointers are macOS's own: the window-screenshot camera, and the I-beam for text recognition.
@MainActor
enum ScreenshotCursor {
    static let camera = systemCursor(named: "screenshotwindow") ?? .crosshair

    static func cursor(for mode: ScreenshotCaptureMode) -> NSCursor {
        switch mode {
        case .screenshot, .window: camera
        case .ocr: .iBeam
        }
    }

    /// NSCursor has no public camera, so it is read from the same HIServices resource the system screenshot tool draws.
    private static func systemCursor(named name: String) -> NSCursor? {
        let directory = URL(fileURLWithPath:
            "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors")
            .appendingPathComponent(name)
        guard let artwork = NSImage(contentsOf: directory.appendingPathComponent("cursor.pdf")),
            let info = NSDictionary(contentsOf: directory.appendingPathComponent("info.plist")),
            let hotX = info["hotx"] as? Double, let hotY = info["hoty"] as? Double
        else {
            AppLog.error("screenshot", "System cursor \(name) is unavailable; falling back to the crosshair.")
            return nil
        }
        // The resource leaves its shadow for the window server to draw, so it is baked in here from the plist's own values.
        let blur = info["blur"] as? Double ?? 2
        let offsetY = info["shadowoffsety"] as? Double ?? -1
        let shadowAlpha = (info["shadowcolor"] as? [Double])?.last ?? 0.45
        let padding = ceil(blur + abs(offsetY))
        let size = NSSize(width: artwork.size.width + padding * 2, height: artwork.size.height + padding * 2)
        let image = NSImage(size: size, flipped: false) { _ in
            let shadow = NSShadow()
            shadow.shadowBlurRadius = blur
            shadow.shadowOffset = NSSize(width: 0, height: offsetY)
            shadow.shadowColor = NSColor.shadowColor.withAlphaComponent(shadowAlpha)
            shadow.set()
            artwork.draw(in: NSRect(origin: NSPoint(x: padding, y: padding), size: artwork.size))
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: hotX + padding, y: hotY + padding))
    }
}
