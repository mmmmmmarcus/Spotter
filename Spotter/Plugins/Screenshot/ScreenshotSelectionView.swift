import AppKit

/// One selection session, three outputs: Space cycles what a capture produces. Screenshot mode is
/// where every session starts — a left drag selects a region, a right click captures the window
/// under the pointer, and Tab captures the whole display.
enum ScreenshotCaptureMode: CaseIterable {
    case screenshot
    /// Drag a region and keep only the text inside it.
    case ocr
    /// Click a pixel and copy its hex value.
    case colorPicker

    var next: ScreenshotCaptureMode {
        switch self {
        case .screenshot: .ocr
        case .ocr: .colorPicker
        case .colorPicker: .screenshot
        }
    }

    /// Whether the user draws an area, as opposed to clicking a single point.
    var isDragSelection: Bool { self == .screenshot || self == .ocr }
    /// Region modes also offer the element under the pointer, so a click takes exactly that box.
    var picksElements: Bool { isDragSelection }
}

enum ScreenshotSelectionKey: Int, CaseIterable {
    case escape = 53
    case space = 49
    case tab = 48

    var id: String { "screenshot.selection.\(rawValue)" }
}

// A key nonactivating panel still steals keyboard focus and disrupts an open menu on modifier changes.
final class ScreenshotSelectionPanel: NSPanel {
    private let selectionView: ScreenshotSelectionView

    init(screenFrame: CGRect, contentView: ScreenshotSelectionView) {
        selectionView = contentView
        super.init(
            contentRect: screenFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        level = .screenSaver
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isMovable = false
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
        self.contentView = contentView

        let preventsActivation = NSSelectorFromString("_setPreventsActivation:")
        if responds(to: preventsActivation) {
            perform(preventsActivation, with: NSNumber(value: true))
        }
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    func activate() {
        orderFrontRegardless()
    }

    func prepareForPresentation() {
        selectionView.prepareForPresentation()
    }

    func apply(mode: ScreenshotCaptureMode) {
        selectionView.apply(mode: mode)
    }

    func captureScreenIfIdle() {
        selectionView.captureScreenIfIdle()
    }

    func handlePointer(_ type: CGEventType, at globalPoint: CGPoint) {
        selectionView.handlePointer(type, at: CGPoint(x: globalPoint.x - frame.minX, y: globalPoint.y - frame.minY))
    }

    /// `globalRect` is in AppKit global space; nil clears this display's highlight.
    func showElementHighlight(_ globalRect: CGRect?) {
        selectionView.setElementHighlight(globalRect.map {
            $0.offsetBy(dx: -frame.minX, dy: -frame.minY).intersection(selectionView.bounds)
        })
    }

    var isDragging: Bool { selectionView.isDragging }

    func deactivate() {
        orderOut(nil)
    }
}

final class ScreenshotSelectionView: NSView {
    var onSelection: ((CGRect) -> Void)?
    var onColorPick: ((CGPoint) -> Void)?
    var onWindowCapture: (() -> Void)?
    var onScreenCapture: (() -> Void)?
    var onCancel: (() -> Void)?

    private let snapshot: CGImage?
    private let roundedCorners: Bool
    private let screenFrame: CGRect
    private var mode: ScreenshotCaptureMode = .screenshot
    private var cursor: NSCursor { ScreenshotCursor.cursor(for: mode) }
    private var dragStart: CGPoint?
    private var selection: CGRect?
    private var elementHighlight: CGRect?
    /// Cleared once a press travels past the click tolerance, so a drag never inherits the hovered element.
    private var pressIsClick = false
    var isDragging: Bool { dragStart != nil && !pressIsClick }
    private static let elementStrokeWidth: CGFloat = 1.5
    private static let elementCornerRadius: CGFloat = 4
    private static let selectionStrokeWidthPixels: CGFloat = 1

    init(screenFrame: CGRect, visibleFrame: CGRect, roundedCorners: Bool, snapshot: CGImage? = nil) {
        self.snapshot = snapshot
        self.roundedCorners = roundedCorners
        self.screenFrame = screenFrame
        super.init(frame: NSRect(origin: .zero, size: screenFrame.size))
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [
                .mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect,
            ],
            owner: self,
            userInfo: nil))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { false }
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: cursor)
    }

    override func cursorUpdate(with event: NSEvent) {
        setPointerCursor()
    }

    override func mouseMoved(with event: NSEvent) {
        setPointerCursor()
    }

    override func mouseEntered(with event: NSEvent) {
        setPointerCursor()
    }

    func prepareForPresentation() {
        refreshCursorRects()
    }

    func apply(mode: ScreenshotCaptureMode) {
        guard mode != self.mode else { return }
        self.mode = mode
        dragStart = nil
        selection = nil
        pressIsClick = false
        if !mode.picksElements { elementHighlight = nil }
        refreshCursorRects()
        needsDisplay = true
    }

    private func setPointerCursor() {
        cursor.set()
    }

    private func localPointerLocation() -> CGPoint {
        CGPoint(
            x: NSEvent.mouseLocation.x - screenFrame.minX,
            y: NSEvent.mouseLocation.y - screenFrame.minY)
    }

    /// Rebuilding the cursor rects is what stops a later pointer move from restoring the previous
    /// symbol — but AppKit drops the live pointer back to the arrow while it rebuilds, and only
    /// re-applies a rect's cursor once the pointer moves into it. A stationary pointer would sit on
    /// the arrow until the user twitched the mouse, so the cursor is set again after the rebuild has
    /// been processed as well as before it.
    private func refreshCursorRects() {
        window?.invalidateCursorRects(for: self)
        setCursorIfPointerInside()
        DispatchQueue.main.async { [weak self] in self?.setCursorIfPointerInside() }
    }

    /// NSMouseInRect, not `contains`: on the top edge the pointer's y sits exactly on `frame.maxY`,
    /// which a plain rect-contains misses.
    private func setCursorIfPointerInside() {
        guard let window, NSMouseInRect(NSEvent.mouseLocation, window.frame, false) else { return }
        setPointerCursor()
    }

    override func mouseDown(with event: NSEvent) {
        handlePointer(.leftMouseDown, at: convert(event.locationInWindow, from: nil))
    }

    override func mouseDragged(with event: NSEvent) {
        handlePointer(.leftMouseDragged, at: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        handlePointer(.leftMouseUp, at: convert(event.locationInWindow, from: nil))
    }

    override func rightMouseUp(with event: NSEvent) {
        handlePointer(.rightMouseUp, at: convert(event.locationInWindow, from: nil))
    }

    func handlePointer(_ type: CGEventType, at location: CGPoint) {
        let point = ScreenshotGeometry.clampedPoint(location, to: bounds)
        cursor.set()
        switch type {
        case .leftMouseDown:
            guard mode.isDragSelection else { return }
            dragStart = point
            pressIsClick = true
            selection = .zero
            needsDisplay = true
        case .leftMouseDragged:
            guard mode.isDragSelection, let dragStart else { return }
            if pressIsClick, !ScreenshotElementPicker.isClick(from: dragStart, to: point) {
                pressIsClick = false
                elementHighlight = nil
            }
            selection = pressIsClick
                ? .zero : ScreenshotGeometry.selectionRect(from: dragStart, to: point, within: bounds)
            needsDisplay = true
        case .leftMouseUp:
            if mode == .colorPicker { onColorPick?(point); return }
            guard let dragStart else { return }
            let rect = ScreenshotGeometry.selectionRect(from: dragStart, to: point, within: bounds)
            let clicked = pressIsClick && ScreenshotElementPicker.isClick(from: dragStart, to: point)
            self.dragStart = nil
            pressIsClick = false
            selection = nil
            if clicked, let elementHighlight, ScreenshotGeometry.isCapturable(elementHighlight) {
                onSelection?(elementHighlight)
            } else if !clicked, ScreenshotGeometry.isCapturable(rect) {
                onSelection?(rect)
            } else {
                onCancel?()
            }
        case .rightMouseUp:
            guard mode == .screenshot, dragStart == nil else { return }
            onWindowCapture?()
        default: break
        }
    }

    /// Ignored mid-drag and outside the region modes; an empty or degenerate rect clears the highlight.
    func setElementHighlight(_ rect: CGRect?) {
        let next = mode.picksElements && !isDragging
            ? rect.flatMap { $0.isNull || !ScreenshotGeometry.isCapturable($0) ? nil : $0.integral } : nil
        guard next != elementHighlight else { return }
        elementHighlight = next
        needsDisplay = true
    }

    func captureScreenIfIdle() {
        guard mode == .screenshot, dragStart == nil else { return }
        onScreenCapture?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if let snapshot {
            NSGraphicsContext.current?.cgContext.draw(snapshot, in: bounds)
        } else {
            drawHitSurface()
        }
        if let selection, ScreenshotGeometry.isCapturable(selection) {
            drawSelection(selection)
        } else if let elementHighlight {
            drawElementHighlight(elementHighlight)
        }
    }

    private func drawElementHighlight(_ rect: CGRect) {
        let inset = Self.elementStrokeWidth / 2
        let path = NSBezierPath(
            roundedRect: rect.insetBy(dx: inset, dy: inset),
            xRadius: Self.elementCornerRadius, yRadius: Self.elementCornerRadius)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(snapshot == nil ? .copy : .normal)
        NSColor(Theme.Colors.screenshotElementHighlightFill).setFill()
        path.fill()
        path.lineWidth = Self.elementStrokeWidth
        NSColor(Theme.Colors.screenshotElementHighlightBorder).setStroke()
        path.stroke()
        context.restoreGState()
    }

    private func drawHitSurface() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(.copy)
        context.setFillColor(NSColor(Theme.Colors.screenshotHitSurface).cgColor)
        context.fill(bounds)
        context.restoreGState()
    }

    private func drawSelection(_ selection: CGRect) {
        let scale = max(window?.backingScaleFactor ?? 1, 1)
        let strokeWidth = Self.selectionStrokeWidthPixels / scale
        let borderRect = selection.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2)
        let radius = roundedCorners
            ? ScreenshotGeometry.roundedCornerRadius(
                forPixelSize: CGSize(
                    width: selection.width * scale, height: selection.height * scale)) / scale
            : 0
        let fillPath = CGPath(
            roundedRect: selection,
            cornerWidth: radius,
            cornerHeight: radius,
            transform: nil)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(snapshot == nil ? .copy : .normal)
        context.setFillColor(NSColor(Theme.Colors.screenshotSelectionOverlay).cgColor)
        context.addPath(fillPath)
        context.fillPath()
        context.restoreGState()

        let border = radius > 0
            ? NSBezierPath(roundedRect: borderRect, xRadius: radius, yRadius: radius)
            : NSBezierPath(rect: borderRect)
        border.lineWidth = strokeWidth
        NSColor(Theme.Colors.screenshotSelectionBorder).setStroke()
        border.stroke()
    }
}

