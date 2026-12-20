import AppKit

/// Every session starts in screenshot mode; Tab toggles text recognition and Space toggles window capture.
enum ScreenshotCaptureMode: CaseIterable {
    /// Drag a region, or click the element under the pointer.
    case screenshot
    /// The same gestures, keeping only the text inside the box.
    case ocr
    /// Click the window under the pointer, or the display where there is none.
    case window

    /// Pressing a mode's key again returns to screenshot mode; from any other mode it switches straight over.
    func toggling(_ target: ScreenshotCaptureMode) -> ScreenshotCaptureMode {
        self == target ? .screenshot : target
    }

    /// Whether the user draws an area, as opposed to clicking a single target.
    var isDragSelection: Bool { self != .window }
    /// Region modes offer the Accessibility element under the pointer; window mode offers the window.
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
    var onCancel: (() -> Void)?

    private let snapshot: CGImage?
    private let roundedCorners: Bool
    private let screenFrame: CGRect
    private var mode: ScreenshotCaptureMode = .screenshot
    private var cursor: NSCursor { ScreenshotCursor.cursor(for: mode) }
    private var dragStart: CGPoint?
    private var selection: CGRect?
    private var dragPoint: CGPoint?
    private var elementHighlight: CGRect?
    /// Cleared once a press travels past the click tolerance, so a drag never inherits the hovered element.
    private var pressIsClick = false
    var isDragging: Bool { dragStart != nil && !pressIsClick }
    private static let selectionStrokeWidthPixels: CGFloat = 1
    private static let sizeLabelFontSize: CGFloat = 11
    private static let sizeLabelPadding = CGSize(width: 6, height: 2)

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
        dragPoint = nil
        pressIsClick = false
        elementHighlight = nil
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
            dragPoint = point
            needsDisplay = true
        case .leftMouseUp:
            if mode == .window { onWindowCapture?(); return }
            guard let dragStart else { return }
            let rect = ScreenshotGeometry.selectionRect(from: dragStart, to: point, within: bounds)
            let clicked = pressIsClick && ScreenshotElementPicker.isClick(from: dragStart, to: point)
            self.dragStart = nil
            pressIsClick = false
            selection = nil
            dragPoint = nil
            if clicked, let elementHighlight, ScreenshotGeometry.isCapturable(elementHighlight) {
                onSelection?(elementHighlight)
            } else if !clicked, ScreenshotGeometry.isCapturable(rect) {
                onSelection?(rect)
            } else {
                onCancel?()
            }
        case .rightMouseUp:
            // The colour picker is a gesture in every mode rather than a mode of its own.
            guard dragStart == nil else { return }
            onColorPick?(point)
        default: break
        }
    }

    /// Ignored mid-drag; an empty or degenerate rect clears the highlight.
    func setElementHighlight(_ rect: CGRect?) {
        let next = !isDragging
            ? rect.flatMap { $0.isNull || !ScreenshotGeometry.isCapturable($0) ? nil : $0.integral } : nil
        guard next != elementHighlight else { return }
        elementHighlight = next
        needsDisplay = true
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
            if let dragPoint { drawSizeLabel(for: selection, near: dragPoint) }
        } else if let elementHighlight {
            // Same box as a drag, so a hover pick previews exactly what a dragged region would look like.
            drawSelection(elementHighlight)
        }
    }

    private func drawSizeLabel(for selection: CGRect, near pointer: CGPoint) {
        let text = NSAttributedString(
            string: ScreenshotGeometry.sizeLabelText(for: selection.size),
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: Self.sizeLabelFontSize, weight: .medium),
                .foregroundColor: NSColor(Theme.Colors.screenshotSizeLabelText),
            ])
        let textSize = text.size()
        let labelSize = CGSize(
            width: ceil(textSize.width) + Self.sizeLabelPadding.width * 2,
            height: ceil(textSize.height) + Self.sizeLabelPadding.height * 2)
        let frame = ScreenshotGeometry.sizeLabelFrame(size: labelSize, pointer: pointer, within: bounds)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setBlendMode(snapshot == nil ? .copy : .normal)
        NSColor(Theme.Colors.screenshotSizeLabelBackground).setFill()
        NSBezierPath(roundedRect: frame, xRadius: frame.height / 2, yRadius: frame.height / 2).fill()
        context.restoreGState()
        text.draw(at: CGPoint(x: frame.minX + Self.sizeLabelPadding.width, y: frame.minY + Self.sizeLabelPadding.height))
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

