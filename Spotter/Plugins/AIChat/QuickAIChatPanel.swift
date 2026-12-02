import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

final class QuickAIChatPanel: NSPanel {
    let glassView: QuickAIChatGlassView
    var onDismiss: (() -> Void)?
    var onHistoryKey: ((UInt16) -> Bool)?
    var onDragBegan: (() -> Void)?
    var onDragEnded: ((Bool) -> Void)?
    /// Takes files or images off a pasteboard as attachments, answering whether it did.
    var onAttach: ((NSPasteboard, Bool) -> Bool)?
    private lazy var composerEditor: QuickAIChatFieldEditor = {
        let editor = QuickAIChatFieldEditor()
        editor.isFieldEditor = true
        return editor
    }()
    var composerOnlyBackdrop = false {
        didSet {
            (contentView as? QuickAIChatContainerView)?.composerOnlyBackdrop = composerOnlyBackdrop
        }
    }

    init<Content: View>(rootView: Content, size: CGSize, cornerRadius: CGFloat) {
        glassView = QuickAIChatGlassView(maximumCornerRadius: cornerRadius)
        super.init(contentRect: CGRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "Quick AI Chat"
        appearance = Theme.QuickAI.appearance
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.managed, .participatesInCycle, .canJoinAllSpaces, .fullScreenAuxiliary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        animationBehavior = .none
        let container = QuickAIChatContainerView(frame: CGRect(origin: .zero, size: size))
        glassView.frame = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        glassView.autoresizingMask = [.width, .height]
        let host = QuickAIChatHostingView(rootView: rootView)
        // SwiftUI never drives the frame; the controller and detached native resizing own it.
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.registerForDraggedTypes(
            [.fileURL, .png, .tiff, .init(UTType.jpeg.identifier), .init(UTType.heic.identifier)])
        container.addSubview(glassView)
        container.addSubview(host)
        container.glass = glassView
        contentView = container
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func fieldEditor(_ createFlag: Bool, for object: Any?) -> NSText? {
        object is QuickAIChatComposerTextField ? composerEditor : super.fieldEditor(createFlag, for: object)
    }

    func attach(from pasteboard: NSPasteboard, imagesOverText: Bool) -> Bool {
        onAttach?(pasteboard, imagesOverText) ?? false
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX),
           let contentView,
           let hit = contentView.hitTest(contentView.convert(event.locationInWindow, from: nil)),
           let scroll = Self.transcriptScrollView(from: hit) {
            scroll.scrollWheel(with: event)
            return
        }
        if event.type == .keyDown,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true,
           onHistoryKey?(event.keyCode) == true { return }
        // ⌘V reaches the panel whether or not the composer has focus, so files and images attach from anywhere in it.
        if event.type == .keyDown, event.charactersIgnoringModifiers == "v",
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           attach(from: .general, imagesOverText: false) {
            return
        }
        if event.type == .keyDown, event.keyCode == 13,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command {
            onDismiss?()
            return
        }
        if event.type == .keyDown, event.keyCode == 53,
           event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            onDismiss?()
            return
        }
        super.sendEvent(event)
    }

    static func transcriptScrollView(from hit: NSView) -> NSScrollView? {
        var view: NSView? = hit
        var textSurface: NSView?
        while let current = view {
            if current is WKWebView { textSurface = current; break }
            if let text = current as? NSTextView, !text.isEditable { textSurface = current }
            view = current.superview
        }
        view = textSurface?.superview
        while let current = view {
            if let scroll = current as? NSScrollView { return scroll }
            view = current.superview
        }
        return nil
    }
}

private final class QuickAIChatHostingView<Content: View>: NSHostingView<Content> {
    // A click elsewhere leaves the panel floating but not key; without this its first click only re-keys it.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class QuickAIChatContainerView: NSView {
    weak var glass: QuickAIChatGlassView?

    // Drops anywhere outside the composer (the header, the transcript, the margins) land here.
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        AIChatPasteboardContent.canAttach(sender.draggingPasteboard, imagesOverText: true) ? .copy : []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        (window as? QuickAIChatPanel)?.attach(from: sender.draggingPasteboard, imagesOverText: true) ?? false
    }
    var composerOnlyBackdrop = false {
        didSet { needsLayout = true; layoutSubtreeIfNeeded() }
    }

    override func layout() {
        super.layout()
        glass?.frame = CGRect(x: 0, y: 0, width: bounds.width,
            height: composerOnlyBackdrop ? min(bounds.height, Theme.Size.quickAIComposerHeight) : bounds.height)
        window?.invalidateShadow()
    }
}

final class QuickAIChatGlassView: NSGlassEffectView {
    private let maximumCornerRadius: CGFloat

    init(maximumCornerRadius: CGFloat) {
        self.maximumCornerRadius = maximumCornerRadius
        super.init(frame: .zero)
        style = .regular
        wantsLayer = true
        // The native glass owns the sole clip, including the backing that otherwise leaks a rectangular fringe.
        layer?.masksToBounds = true
        updateCorners()
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateCorners()
    }

    override func layout() {
        super.layout()
        updateCorners()
    }

    private func updateCorners() {
        let radius = min(maximumCornerRadius, min(bounds.width, bounds.height) / 2)
        cornerRadius = radius
        layer?.cornerRadius = radius
        layer?.cornerCurve = bounds.height <= maximumCornerRadius * 2 ? .circular : .continuous
        window?.invalidateShadow()
    }
}

struct QuickAIChatCompactGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> QuickAIChatGlassView {
        QuickAIChatGlassView(maximumCornerRadius: Theme.Size.quickAIComposerHeight / 2)
    }
    func updateNSView(_ view: QuickAIChatGlassView, context: Context) {}
}

struct QuickAIChatDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> QuickAIChatDragView { QuickAIChatDragView() }
    func updateNSView(_ view: QuickAIChatDragView, context: Context) {}
}

final class QuickAIChatDragView: NSView {
    private let dragCursor = WindowDragCursor()
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let panel = window as? QuickAIChatPanel
        panel?.onDragBegan?()
        let origin = window?.frame.origin
        dragCursor.begin(in: self) { [weak panel] in
            panel?.onDragEnded?(panel?.frame.origin != origin)
        }
        window?.performDrag(with: event)
        NSCursor.closedHand.set()
    }
    override func mouseUp(with event: NSEvent) { dragCursor.end() }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow !== window { dragCursor.end() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
}

/// The composer is an AppKit field rather than a SwiftUI `TextField` because SwiftUI insists on its own private field editor, which would type a dropped file's path into the message; with an AppKit field the panel supplies the editor and files and images become attachments instead.
struct QuickAIChatComposerField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focusToken: UUID
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> QuickAIChatComposerTextField {
        let field = QuickAIChatComposerTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.cell?.usesSingleLineMode = true
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .foregroundColor: NSColor(Theme.Colors.textSecondary),
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
        field.setAccessibilityLabel("Quick AI Chat message")
        field.delegate = context.coordinator
        field.stringValue = text
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: QuickAIChatComposerTextField, context: Context) {
        context.coordinator.parent = self
        // Rewriting an unchanged value would reset the caret, and touching it mid-composition would drop the marked text.
        if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            field.stringValue = text
        }
        if context.coordinator.focusToken != focusToken {
            context.coordinator.focusToken = focusToken
            DispatchQueue.main.async { field.focus() }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickAIChatComposerField
        var focusToken: UUID

        init(_ parent: QuickAIChatComposerField) {
            self.parent = parent
            focusToken = parent.focusToken
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            parent.text = control.stringValue
            parent.onSubmit()
            return true
        }
    }
}

final class QuickAIChatComposerTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focus()
    }

    func focus() {
        guard let window, currentEditor() == nil else { return }
        window.makeFirstResponder(self)
    }
}

/// The composer's field editor: a file or image dragged or pasted onto the message becomes an attachment rather than text, and anything else edits as usual.
final class QuickAIChatFieldEditor: NSTextView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        attaches(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        attaches(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard attaches(sender) else { return super.performDragOperation(sender) }
        return (window as? QuickAIChatPanel)?.attach(from: sender.draggingPasteboard, imagesOverText: true)
            ?? false
    }

    override func paste(_ sender: Any?) {
        if (window as? QuickAIChatPanel)?.attach(from: .general, imagesOverText: false) == true { return }
        super.paste(sender)
    }

    private func attaches(_ sender: NSDraggingInfo) -> Bool {
        AIChatPasteboardContent.canAttach(sender.draggingPasteboard, imagesOverText: true)
    }
}
