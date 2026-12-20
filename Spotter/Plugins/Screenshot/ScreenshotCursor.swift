import AppKit
import SwiftUI

/// The capture pointer is macOS's own window-screenshot camera; OCR swaps its lens for "Aa", since it is still a screenshot.
@MainActor
enum ScreenshotCursor {
    private static let systemCamera = SystemCursorArtwork(named: "screenshotwindow")
    static let camera = systemCamera.map { cursor(from: $0, readsText: false) } ?? .crosshair
    static let ocr = systemCamera.flatMap { $0.image.size == artworkSize ? cursor(from: $0, readsText: true) : nil } ?? .iBeam

    // Measured on the 28×25-point system artwork (bottom-left origin); a redrawn resource of another size falls back to the I-beam.
    private static let artworkSize = NSSize(width: 28, height: 25)
    private static let lensCenter = NSPoint(x: 14, y: 13.5)
    private static let lensCoverRadius: CGFloat = 5.4
    private static let flashCenter = NSPoint(x: 20.25, y: 18)
    private static let flashCoverRadius: CGFloat = 1.6
    private static let glyphPointSize: CGFloat = 9.5

    static func cursor(for mode: ScreenshotCaptureMode) -> NSCursor {
        switch mode {
        case .screenshot, .window: camera
        case .ocr: ocr
        }
    }

    private static func cursor(from artwork: SystemCursorArtwork, readsText: Bool) -> NSCursor {
        let padding = ceil(artwork.shadowBlur + abs(artwork.shadowOffsetY))
        let size = NSSize(width: artwork.image.size.width + padding * 2, height: artwork.image.size.height + padding * 2)
        let origin = NSPoint(x: padding, y: padding)
        let image = NSImage(size: size, flipped: false) { _ in
            // The resource leaves its shadow for the window server to draw, so it is baked in here from the plist's own values.
            let shadow = NSShadow()
            shadow.shadowBlurRadius = artwork.shadowBlur
            shadow.shadowOffset = NSSize(width: 0, height: artwork.shadowOffsetY)
            shadow.shadowColor = NSColor.shadowColor.withAlphaComponent(artwork.shadowAlpha)
            NSGraphicsContext.saveGraphicsState()
            shadow.set()
            artwork.image.draw(in: NSRect(origin: origin, size: artwork.image.size))
            NSGraphicsContext.restoreGraphicsState()
            if readsText { drawTextLens(at: origin) }
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: artwork.hotSpot.x + padding, y: artwork.hotSpot.y + padding))
    }

    /// Paints the lens and flash out in the body's own black, then sets "Aa" where the lens was.
    private static func drawTextLens(at origin: NSPoint) {
        NSColor(Theme.Colors.screenshotCursorBody).setFill()
        for (center, radius) in [(lensCenter, lensCoverRadius), (flashCenter, flashCoverRadius)] {
            NSBezierPath(ovalIn: NSRect(
                x: origin.x + center.x - radius, y: origin.y + center.y - radius,
                width: radius * 2, height: radius * 2)).fill()
        }
        let configuration = NSImage.SymbolConfiguration(pointSize: glyphPointSize, weight: .bold)
            .applying(.init(paletteColors: [NSColor(Theme.Colors.screenshotCursorGlyph)]))
        guard let glyph = NSImage(systemSymbolName: "textformat", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        else { return }
        glyph.draw(in: NSRect(
            x: origin.x + lensCenter.x - glyph.size.width / 2, y: origin.y + lensCenter.y - glyph.size.height / 2,
            width: glyph.size.width, height: glyph.size.height))
    }
}

/// NSCursor has no public camera, so it is read from the same HIServices resource the system screenshot tool draws.
private struct SystemCursorArtwork {
    let image: NSImage
    /// Top-left origin, as NSCursor wants it.
    let hotSpot: NSPoint
    let shadowBlur: CGFloat
    let shadowOffsetY: CGFloat
    let shadowAlpha: CGFloat

    @MainActor init?(named name: String) {
        let directory = URL(fileURLWithPath:
            "/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/HIServices.framework/Versions/A/Resources/cursors")
            .appendingPathComponent(name)
        guard let image = NSImage(contentsOf: directory.appendingPathComponent("cursor.pdf")),
            let info = NSDictionary(contentsOf: directory.appendingPathComponent("info.plist")),
            let hotX = info["hotx"] as? Double, let hotY = info["hoty"] as? Double
        else {
            AppLog.error("screenshot", "System cursor \(name) is unavailable; falling back to the crosshair.")
            return nil
        }
        self.image = image
        hotSpot = NSPoint(x: hotX, y: hotY)
        shadowBlur = info["blur"] as? Double ?? 2
        shadowOffsetY = info["shadowoffsety"] as? Double ?? -1
        shadowAlpha = (info["shadowcolor"] as? [Double])?.last ?? 0.45
    }
}
