import AppKit

@main
@MainActor
struct ScreenshotInteractionTests {
    static var failures = 0

    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if condition() { print("PASS  \(message)") }
        else { failures += 1; print("FAIL  \(message)") }
    }

    static func main() {
        _ = NSApplication.shared
        let previousApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let previousKey = NSApp.keyWindow
        let cursor = NSCursor.current
        defer { cursor.set() }
        let frame = CGRect(x: -10_000, y: -10_000, width: 100, height: 100)
        let view = ScreenshotSelectionView(screenFrame: frame, visibleFrame: frame, roundedCorners: true)
        let panel = ScreenshotSelectionPanel(screenFrame: frame, contentView: view)
        defer { panel.deactivate() }
        check(panel.styleMask.contains(.nonactivatingPanel), "overlay does not activate Spotter")
        check(!panel.canBecomeKey && !panel.canBecomeMain, "overlay cannot steal menu keyboard focus")
        check(panel.becomesKeyOnlyIfNeeded && !view.needsPanelToBecomeKey, "selection clicks never request key focus")
        check(!view.acceptsFirstResponder, "selection view does not claim keyboard input")
        check(panel.ignoresMouseEvents, "overlay leaves system window focus untouched; the temporary pointer tap owns selection")
        panel.activate()
        check(!panel.isKeyWindow && NSApp.keyWindow === previousKey, "presenting overlay preserves the previous key window")
        check(NSWorkspace.shared.frontmostApplication?.processIdentifier == previousApp, "presentation preserves the frontmost app")
        check(ScreenshotSelectionKey.allCases.map(\.rawValue) == [53, 49, 48], "transient capture keys cover Escape Space and Tab")
        check(Set(ScreenshotSelectionKey.allCases.map(\.id)).count == 3, "each transient key has its own release identity")

        let start = ScreenshotCaptureMode.screenshot
        check(start.toggling(.ocr) == .ocr && start.toggling(.ocr).toggling(.ocr) == .screenshot,
            "Tab enters OCR and a second Tab returns to screenshot mode")
        check(start.toggling(.window) == .window && start.toggling(.window).toggling(.window) == .screenshot,
            "Space enters window mode and a second Space returns to screenshot mode")
        check(ScreenshotCaptureMode.window.toggling(.ocr) == .ocr && ScreenshotCaptureMode.ocr.toggling(.window) == .window,
            "Tab and Space switch straight across from each other's mode")
        check(ScreenshotCaptureMode.allCases == [.screenshot, .ocr, .window], "the colour picker is no longer a mode")
        let ocrCursor = ScreenshotCursor.cursor(for: .ocr)
        check(ocrCursor !== NSCursor.iBeam && ocrCursor !== ScreenshotCursor.camera,
            "OCR mode uses its own lens-less text camera rather than the I-beam or the plain camera")
        check(ocrCursor.hotSpot == ScreenshotCursor.camera.hotSpot && ocrCursor.image.size == ScreenshotCursor.camera.image.size,
            "the text camera keeps the camera's size and hotspot, so switching to OCR never shifts the click point")
        check(ScreenshotCursor.cursor(for: .screenshot) === ScreenshotCursor.camera
            && ScreenshotCursor.cursor(for: .window) === ScreenshotCursor.camera
            && ScreenshotCursor.camera !== NSCursor.crosshair,
            "screenshot and window modes use the system screenshot camera loaded from HIServices")

        var selections = 0
        var cancellations = 0
        view.onSelection = { _ in selections += 1 }
        view.onCancel = { cancellations += 1 }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 10, y: 10)))
        check(!panel.isKeyWindow && NSApp.keyWindow === previousKey, "starting a region drag does not steal keyboard focus")
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 30, y: 30)))
        check(selections == 1 && cancellations == 0, "region selection works without keyboard focus")
        var windows = 0
        var picked: [CGPoint] = []
        view.onWindowCapture = { windows += 1 }
        view.onColorPick = { picked.append($0) }
        view.handlePointer(.rightMouseDown, at: CGPoint(x: 12, y: 34))
        check(picked.isEmpty, "right down does not tear down interception before button release")
        view.handlePointer(.rightMouseUp, at: CGPoint(x: 12, y: 34))
        check(picked == [CGPoint(x: 12, y: 34)] && windows == 0, "right release samples the colour and no longer captures a window")
        panel.handlePointer(.leftMouseDown, at: CGPoint(x: frame.minX + 10, y: frame.minY + 10))
        panel.handlePointer(.leftMouseDragged, at: CGPoint(x: frame.minX + 40, y: frame.minY + 40))
        panel.handlePointer(.rightMouseUp, at: CGPoint(x: frame.minX + 40, y: frame.minY + 40))
        check(picked.count == 1, "a right click mid-drag does not sample a colour")
        panel.apply(mode: .screenshot)
        var selectedRect = CGRect.zero
        view.onSelection = { selectedRect = $0 }
        panel.handlePointer(.leftMouseDown, at: CGPoint(x: frame.minX + 10, y: frame.minY + 10))
        panel.handlePointer(.leftMouseDragged, at: CGPoint(x: frame.maxX + 20, y: frame.maxY + 20))
        panel.handlePointer(.leftMouseUp, at: CGPoint(x: frame.maxX + 20, y: frame.maxY + 20))
        check(selectedRect == CGRect(x: 10, y: 10, width: 90, height: 90), "intercepted global pointer drag clamps to the starting display")

        // Hover element picking: the highlight arrives in AppKit global space and a click takes it.
        let local = { (x: CGFloat, y: CGFloat) in CGPoint(x: frame.minX + x, y: frame.minY + y) }
        selectedRect = .zero
        cancellations = 0
        panel.showElementHighlight(CGRect(x: frame.minX + 20, y: frame.minY + 30, width: 40, height: 25))
        panel.handlePointer(.leftMouseDown, at: local(25, 35))
        panel.handlePointer(.leftMouseDragged, at: local(27, 33))
        panel.handlePointer(.leftMouseUp, at: local(27, 33))
        check(selectedRect == CGRect(x: 20, y: 30, width: 40, height: 25) && cancellations == 0,
            "a click with a little jitter captures the highlighted element, converted to display-local space")

        selectedRect = .zero
        panel.showElementHighlight(CGRect(x: frame.minX + 20, y: frame.minY + 30, width: 40, height: 25))
        panel.handlePointer(.leftMouseDown, at: local(10, 10))
        panel.handlePointer(.leftMouseDragged, at: local(50, 60))
        check(panel.isDragging, "travelling past the click tolerance turns the press into a drag")
        panel.showElementHighlight(CGRect(x: frame.minX, y: frame.minY, width: 90, height: 90))
        panel.handlePointer(.leftMouseUp, at: local(50, 60))
        check(selectedRect == CGRect(x: 10, y: 10, width: 40, height: 50),
            "a drag over a highlight selects the dragged region, and a hover update mid-drag is ignored")

        selectedRect = .zero
        panel.showElementHighlight(CGRect(x: frame.minX - 50, y: frame.minY + 40, width: 100, height: 30))
        panel.handlePointer(.leftMouseDown, at: local(5, 50))
        panel.handlePointer(.leftMouseUp, at: local(5, 50))
        check(selectedRect == CGRect(x: 0, y: 40, width: 50, height: 30),
            "an element straddling the display edge is clipped to the display the click lands on")

        selectedRect = .zero
        panel.showElementHighlight(nil)
        panel.handlePointer(.leftMouseDown, at: local(40, 40))
        panel.handlePointer(.leftMouseUp, at: local(41, 40))
        check(selectedRect == .zero && cancellations == 1, "a click over nothing highlighted still cancels")

        cancellations = 0
        panel.showElementHighlight(CGRect(x: frame.minX + 20, y: frame.minY + 30, width: 0.5, height: 25))
        panel.handlePointer(.leftMouseDown, at: local(20, 40))
        panel.handlePointer(.leftMouseUp, at: local(20, 40))
        check(selectedRect == .zero && cancellations == 1, "a degenerate highlight is never captured")

        var ocrRect = CGRect.zero
        view.onSelection = { ocrRect = $0 }
        panel.apply(mode: .ocr)
        panel.showElementHighlight(CGRect(x: frame.minX + 10, y: frame.minY + 10, width: 60, height: 20))
        panel.handlePointer(.leftMouseDown, at: local(30, 20))
        panel.handlePointer(.leftMouseUp, at: local(30, 20))
        check(ocrRect == CGRect(x: 10, y: 10, width: 60, height: 20), "OCR mode reads the clicked element's text box")

        view.handlePointer(.rightMouseUp, at: CGPoint(x: 30, y: 20))
        check(picked.count == 2, "the colour picker answers a right click in OCR mode too")

        selectedRect = .zero
        view.onSelection = { selectedRect = $0 }
        windows = 0
        panel.apply(mode: .window)
        panel.showElementHighlight(CGRect(x: frame.minX + 10, y: frame.minY + 10, width: 60, height: 20))
        panel.handlePointer(.leftMouseDown, at: local(30, 20))
        panel.handlePointer(.leftMouseDragged, at: local(80, 80))
        panel.handlePointer(.leftMouseUp, at: local(80, 80))
        check(windows == 1 && selectedRect == .zero, "window mode captures the window on click and never draws a region")
        view.handlePointer(.rightMouseUp, at: CGPoint(x: 30, y: 20))
        check(picked.count == 3, "the colour picker answers a right click in window mode too")
        panel.apply(mode: .screenshot)
        cancellations = 0
        panel.handlePointer(.leftMouseDown, at: local(30, 20))
        panel.handlePointer(.leftMouseUp, at: local(30, 20))
        check(selectedRect == .zero && cancellations == 1, "leaving window mode does not resurrect its stale window box")
        panel.deactivate()
        check(!panel.isVisible && NSApp.keyWindow === previousKey, "dismissal leaves keyboard focus unchanged")
        print(failures == 0 ? "All screenshot interaction checks passed" : "\(failures) failures")
        exit(failures == 0 ? 0 : 1)
    }
}
