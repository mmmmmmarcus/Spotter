import AppKit
import Carbon.HIToolbox
import Combine
import ScreenCaptureKit

enum ScreenshotCaptureResult {
    case copied
    case textCopied
    case colorCopied(String)
    case noTextFound
    case cancelled
    case permissionRequired
    case accessibilityRequired
    case failed
}

/// What the editor needs from the most recent capture: the raw pixels plus the corner treatment
/// the clipboard copy already received, so an edited re-copy matches the original.
struct ScreenshotCapturePayload: Sendable {
    let image: CGImage
    let roundedCorners: Bool
    /// The app that was frontmost when the capture started, which is what the capture is *of* as
    /// far as the user is concerned — it names the file and attributes the history entry.
    let sourceAppName: String?
    let sourceBundleID: String?
    let capturedAt: Date

    init(
        image: CGImage, roundedCorners: Bool, sourceAppName: String? = nil,
        sourceBundleID: String? = nil, capturedAt: Date = Date()
    ) {
        self.image = image
        self.roundedCorners = roundedCorners
        self.sourceAppName = sourceAppName
        self.sourceBundleID = sourceBundleID
        self.capturedAt = capturedAt
    }

    /// Without an extension: the editor's Save adds the one the chosen format wants.
    var fileName: String {
        ScreenshotFileName.name(forApp: sourceAppName, at: capturedAt)
    }
}

private enum ScreenshotCaptureFailure: LocalizedError {
    case displayUnavailable
    case windowUnavailable

    var errorDescription: String? {
        switch self {
        case .displayUnavailable: "The selected display is no longer available."
        case .windowUnavailable: "The selected window is no longer available."
        }
    }
}

/// Owns the short-lived selection panels and the one-shot ScreenCaptureKit request.
@MainActor
final class ScreenshotManager: ObservableObject {
    private static let roundedCornersKey = "screenshot.rounded-corners"
    private static let captureScaleKey = "screenshot.capture-scale"
    private static let fileFormatKey = "screenshot.file-format"
    private static let includesWindowShadowKey = "screenshot.includes-window-shadow"
    private static let hidesSpotterWindowsKey = "screenshot.hides-spotter-windows"
    private static let previewDurationKey = "screenshot.preview-duration"

    private var panels: [ScreenshotSelectionPanel] = []
    private var frozenDisplays: [CGDirectDisplayID: ScreenshotSnapshot] = [:]
    private let pointerCapture = ScreenshotPointerCapture()
    private let elementInspector = ScreenshotElementInspector()
    private var hover = HoverState()
    private weak var dragPanel: ScreenshotSelectionPanel?
    private var completion: ((ScreenshotCaptureResult) -> Void)?
    private var captureTask: Task<Void, Never>?
    private var previousCursor: NSCursor?
    private var mode: ScreenshotCaptureMode = .screenshot
    private var selectionStartedAt: Date?
    /// Recorded when the selection opens, before any overlay can take the frontmost app's place.
    private var captureSource: (name: String?, bundleID: String?)?
    /// Retained until the next capture so the thumbnail can open the editor after the panels are gone.
    private(set) var lastCapture: ScreenshotCapturePayload?
    /// Where on screen the last capture came from, so its thumbnail can drift in from that
    /// direction. Global AppKit coordinates.
    private(set) var lastCaptureRect: CGRect?
    /// Every thumbnail still on screen, oldest first. Captures taken in quick succession sit side
    /// by side rather than replacing one another.
    private var previews: [ScreenshotPreviewHUD] = []
    /// The screen the row is laid out on, fixed while the row is non-empty so an arriving thumbnail
    /// cannot drag the others onto whichever display the pointer happens to be over.
    private var previewScreen: NSScreen?
    /// Gap between neighbouring thumbnails in the row.
    private static let previewGap: CGFloat = 12
    private static let previewReturnKeyID = "screenshot.preview.return"
    /// Ends the Return claim on its own if the user neither clicks away nor uses it.
    private var returnGrace: Task<Void, Never>?
    /// Passive mouse-down monitor, alive only while Return is claimed.
    private var returnHandback: Any?
    /// Every torn-off capture still floating on screen; each closes itself and drops out of here.
    private var pins: [ScreenshotPinWindow] = []
    private unowned let hotKeys: HotKeyManager
    private let defaults: UserDefaults

    @Published var roundedCorners: Bool {
        didSet {
            guard roundedCorners != oldValue else { return }
            defaults.set(roundedCorners, forKey: Self.roundedCornersKey)
        }
    }

    @Published var captureScale: ScreenshotCaptureScale {
        didSet {
            guard captureScale != oldValue else { return }
            defaults.set(captureScale.rawValue, forKey: Self.captureScaleKey)
        }
    }

    @Published var fileFormat: ScreenshotFileFormat {
        didSet {
            guard fileFormat != oldValue else { return }
            defaults.set(fileFormat.rawValue, forKey: Self.fileFormatKey)
        }
    }

    /// Window mode only; a region drag has no shadow to include.
    @Published var includesWindowShadow: Bool {
        didSet {
            guard includesWindowShadow != oldValue else { return }
            defaults.set(includesWindowShadow, forKey: Self.includesWindowShadowKey)
        }
    }

    /// How long a thumbnail stays up before it dismisses itself. Applies to thumbnails already on
    /// screen through the row's shared countdown, so a change is visible on the next capture.
    @Published var previewDuration: Double {
        didSet {
            let clamped = Self.clampPreviewDuration(previewDuration)
            guard clamped == previewDuration else {
                previewDuration = clamped
                return
            }
            guard previewDuration != oldValue else { return }
            defaults.set(previewDuration, forKey: Self.previewDurationKey)
        }
    }

    static let previewDurationRange: ClosedRange<Double> = 1...60
    static let defaultPreviewDuration: Double = 3.5

    static func clampPreviewDuration(_ value: Double) -> Double {
        min(max(value, previewDurationRange.lowerBound), previewDurationRange.upperBound)
    }

    /// Off by default: closing the user's open windows is a bigger side effect than a capture
    /// normally has, so it stays something they ask for.
    @Published var hidesSpotterWindows: Bool {
        didSet {
            guard hidesSpotterWindows != oldValue else { return }
            defaults.set(hidesSpotterWindows, forKey: Self.hidesSpotterWindowsKey)
        }
    }

    init(hotKeys: HotKeyManager, defaults: UserDefaults = .standard) {
        self.hotKeys = hotKeys
        self.defaults = defaults
        roundedCorners = defaults.object(forKey: Self.roundedCornersKey) == nil
            || defaults.bool(forKey: Self.roundedCornersKey)
        captureScale = defaults.string(forKey: Self.captureScaleKey)
            .flatMap(ScreenshotCaptureScale.init(rawValue:)) ?? .retina
        fileFormat = defaults.string(forKey: Self.fileFormatKey)
            .flatMap(ScreenshotFileFormat.init(rawValue:)) ?? .png
        includesWindowShadow = defaults.bool(forKey: Self.includesWindowShadowKey)
        hidesSpotterWindows = defaults.bool(forKey: Self.hidesSpotterWindowsKey)
        previewDuration = defaults.object(forKey: Self.previewDurationKey) == nil
            ? Self.defaultPreviewDuration
            : Self.clampPreviewDuration(defaults.double(forKey: Self.previewDurationKey))
    }

    var isCapturing: Bool { !panels.isEmpty || captureTask != nil }

    /// A second shortcut press means "get me out of here" once the selection has been up long
    /// enough to see. Presses inside that window are key repeat, which must not tear the panels
    /// down and rebuild them under the pointer.
    var acceptsShortcutCancel: Bool {
        guard let startedAt = selectionStartedAt else { return false }
        return Date().timeIntervalSince(startedAt) >= 0.4
    }

    func begin(completion: @escaping (ScreenshotCaptureResult) -> Void) {
        cancel(notifying: false)
        // The preflight caches a `false` for the life of the process, so a grant made while Spotter
        // ran would refuse every capture from here on. The window probe is the live second opinion;
        // it can only ever say yes when the preflight is stale, never the reverse.
        let alreadyAllowed =
            Permissions.isScreenRecordingAllowed() || Permissions.screenRecordingWindowProbe()
        AppLog.info("screenshot", "Beginning capture; screen recording allowed: \(alreadyAllowed).")
        if !alreadyAllowed {
            let granted = Permissions.requestScreenRecording()
            guard granted || Permissions.screenRecordingWindowProbe() else {
                AppLog.info("screenshot", "Capture stopped because Screen Recording access is unavailable.")
                completion(.permissionRequired)
                return
            }
        }

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            completion(.failed)
            return
        }

        self.completion = completion
        let frontmost = NSWorkspace.shared.frontmostApplication
        captureSource = (frontmost?.localizedName, frontmost?.bundleIdentifier)
        mode = .screenshot
        selectionStartedAt = Date()
        let requestedAt = ProcessInfo.processInfo.systemUptime
        let displays = screens.compactMap { screen -> (CGDirectDisplayID, CGRect, CGSize, (width: Int, height: Int))? in
            guard let id = screen.displayID else { return nil }
            return (id, CGDisplayBounds(id), screen.frame.size,
                ScreenshotCaptureScale.retina.pixelSize(forPointSize: screen.frame.size, nativeScale: screen.backingScaleFactor))
        }
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                guard displays.count == screens.count else { throw ScreenshotCaptureFailure.displayUnavailable }
                let snapshots = try await withThrowingTaskGroup(of: (CGDirectDisplayID, ScreenshotSnapshot).self) { group in
                    for (id, rect, pointSize, pixels) in displays {
                        group.addTask {
                            let configuration = SCScreenshotConfiguration()
                            configuration.width = pixels.width
                            configuration.height = pixels.height
                            configuration.showsCursor = false
                            configuration.dynamicRange = .sdr
                            // The rect API drops window framing unless told otherwise, which would flatten every shadow out of the frozen desktop.
                            configuration.ignoreShadows = false
                            let output = try await SCScreenshotManager.captureScreenshot(rect: rect, configuration: configuration)
                            try Task.checkCancellation()
                            guard let image = output.sdrImage else { throw ScreenshotCaptureFailure.displayUnavailable }
                            return (id, ScreenshotSnapshot(image: image, pointSize: pointSize))
                        }
                    }
                    var snapshots: [CGDirectDisplayID: ScreenshotSnapshot] = [:]
                    for try await (id, snapshot) in group { snapshots[id] = snapshot }
                    return snapshots
                }
                try Task.checkCancellation()
                frozenDisplays = snapshots
                captureTask = nil
                presentSelection(on: screens)
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - requestedAt) * 1000)
                AppLog.info("screenshot", "Selection ready in \(elapsed) ms across \(screens.count) display(s).")
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "Preparing screen snapshot failed: \(error.localizedDescription)")
                captureTask = nil
                dismissPanels()
                finish(.failed)
            }
        }
    }

    private func presentSelection(on screens: [NSScreen]) {
        previousCursor = NSCursor.current
        BackgroundCursor.setAllowed(true)
        panels = screens.map(makePanel)

        pointerCapture.onPointer = { [weak self] type, point in
            guard let self else { return }
            let hovered = panels.first { NSMouseInRect(point, $0.frame, false) }
            if type == .leftMouseDown { dragPanel = hovered }
            (dragPanel ?? hovered)?.handlePointer(type, at: point)
            if type == .leftMouseUp { dragPanel = nil }
            if type == .mouseMoved { updateHover(at: point) }
        }
        pointerCapture.onScroll = { [weak self] delta, continuous in
            self?.stepHover(delta: delta, continuous: continuous)
        }
        pointerCapture.onUnavailable = { [weak self] in
            AppLog.error("screenshot", "Pointer interception stopped; cancelled selection to protect the underlying UI.")
            self?.cancel()
        }
        guard pointerCapture.start() else {
            AppLog.error("screenshot", "Cannot intercept selection clicks. Enable Spotter in Privacy & Security > Accessibility.")
            dismissPanels()
            _ = Permissions.ensureAccessibility()
            finish(.accessibilityRequired)
            return
        }
        selectionStartedAt = Date()
        for panel in panels { panel.activate() }
        for panel in panels { panel.prepareForPresentation() }
        // The screen is frozen for the session, so one window list serves every hover hit test.
        hover.windows = Self.windowCandidates()
        updateHover(at: NSEvent.mouseLocation)
        for key in ScreenshotSelectionKey.allCases {
            hotKeys.holdTransientKey(
                id: key.id, shortcut: KeyShortcut(carbonKeyCode: key.rawValue, carbonModifiers: 0)
            ) { [weak self] in
                self?.handleSelectionKey(key)
            }
        }

        let frames = panels.map { NSStringFromRect($0.frame) }.joined(separator: ", ")
        AppLog.info("screenshot", "Selection is active across \(panels.count) display(s): \(frames).")
    }

    func cancel() {
        cancel(notifying: true)
    }

    /// Disabling the plugin drops the retained capture along with the editor that shows it.
    func clearLastCapture() {
        for preview in previews { preview.dismiss() }
        closeAllPins()
        lastCapture = nil
    }

    /// Adds a thumbnail to the row. The row stays centered, so an arriving thumbnail slides the
    /// others aside rather than landing on top of them.
    func showPreview(
        for image: CGImage, from sourceRect: CGRect?,
        onOpen: @escaping () -> Void,
        onPin: @escaping (CGSize, CGPoint) -> ScreenshotPinWindow?
    ) {
        let preview = ScreenshotPreviewHUD()
        preview.onOpen = onOpen
        preview.onPin = onPin
        preview.onDismissed = { [weak self, weak preview] in
            guard let self, let preview else { return }
            previews.removeAll { $0 === preview }
            if previews.isEmpty { previewScreen = nil }
            layoutPreviews()
            armPreviewReturnKey()
        }
        preview.prepare(image, visibleFor: previewDuration)
        if previews.isEmpty {
            previewScreen =
                NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
                ?? NSScreen.main
        }
        for existing in previews { existing.extendVisibility(previewDuration) }
        previews.append(preview)
        layoutPreviews(presenting: preview, from: sourceRect)
        armPreviewReturnKey()
    }

    /// Lays the row out centered on `previewScreen`, bottoms aligned at the HUD margin so
    /// thumbnails of different shapes sit on one line.
    private func layoutPreviews(
        presenting arriving: ScreenshotPreviewHUD? = nil, from sourceRect: CGRect? = nil
    ) {
        guard let visible = previewScreen?.visibleFrame else { return }
        let widths = previews.map(\.cardSize.width)
        let total = widths.reduce(0, +) + Self.previewGap * CGFloat(max(previews.count - 1, 0))
        var x = visible.midX - total / 2
        for preview in previews {
            let center = CGPoint(
                x: x + preview.cardSize.width / 2,
                y: visible.minY + Theme.Size.hudBottomMargin + preview.cardSize.height / 2)
            if preview === arriving {
                preview.present(at: center, from: sourceRect)
            } else {
                preview.move(to: center)
            }
            x += preview.cardSize.width + Self.previewGap
        }
    }

    /// Return always opens the newest thumbnail — but only for the moment right after the capture.
    /// Carbon consumes Return system-wide while the key is held, so a thumbnail left up while the
    /// user goes back to typing would eat the Return that sends their message. The claim therefore
    /// ends at the first of: a click anywhere outside Spotter, the row emptying, or the grace
    /// window below, whichever the thumbnail's own countdown happens to be.
    private static let previewReturnGrace: Duration = .seconds(5)

    private func armPreviewReturnKey() {
        returnGrace?.cancel()
        returnGrace = nil
        guard previews.last != nil else {
            releasePreviewReturnKey()
            return
        }
        hotKeys.holdTransientKey(
            id: Self.previewReturnKeyID,
            shortcut: KeyShortcut(carbonKeyCode: kVK_Return, carbonModifiers: 0)
        ) { [weak self] in
            self?.previews.last?.open()
        }
        observeReturnHandback()
        returnGrace = Task { [weak self] in
            try? await Task.sleep(for: Self.previewReturnGrace)
            guard !Task.isCancelled else { return }
            self?.releasePreviewReturnKey()
        }
    }

    /// A click anywhere outside Spotter means the user is working again, so Return goes back to
    /// them. The monitor reads nothing off the event — not its location, not its window — and is
    /// torn down the moment it fires.
    private func observeReturnHandback() {
        guard returnHandback == nil else { return }
        returnHandback = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.releasePreviewReturnKey() }
        }
    }

    private func releasePreviewReturnKey() {
        returnGrace?.cancel()
        returnGrace = nil
        if let returnHandback {
            NSEvent.removeMonitor(returnHandback)
            self.returnHandback = nil
        }
        hotKeys.releaseTransientKey(id: Self.previewReturnKeyID)
    }

    /// Floats a capture above every app. `onOpen` is wired by the plugin, which owns the editor.
    @discardableResult
    func pin(
        _ capture: ScreenshotCapturePayload, thumbnail: CGSize, at point: CGPoint,
        onOpen: @escaping (ScreenshotCapturePayload) -> Void
    ) -> ScreenshotPinWindow {
        let pin = ScreenshotPinWindow(capture: capture)
        pin.onOpen = onOpen
        pin.onClose = { [weak self] closed in
            self?.pins.removeAll { $0 === closed }
        }
        pins.append(pin)
        pin.present(from: thumbnail, at: point)
        AppLog.info("screenshot", "Pinned a capture; \(pins.count) pin(s) on screen.")
        return pin
    }

    func closeAllPins() {
        for pin in pins { pin.close() }
        pins = []
    }

    private func makePanel(for screen: NSScreen) -> ScreenshotSelectionPanel {
        let view = ScreenshotSelectionView(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            roundedCorners: roundedCorners,
            snapshot: screen.displayID.flatMap { frozenDisplays[$0]?.image })
        let panel = ScreenshotSelectionPanel(screenFrame: screen.frame, contentView: view)
        view.onSelection = { [weak self, weak screen] localRect in
            guard let self, let screen else { return }
            finishSelection(localRect, on: screen)
        }
        view.onColorPick = { [weak self, weak screen] localPoint in
            guard let self, let screen else { return }
            pickColor(at: localPoint, on: screen)
        }
        view.onWindowCapture = { [weak self] in self?.captureWindowUnderPointer() }
        view.onCancel = { [weak self] in self?.cancel() }
        return panel
    }

    private func handleSelectionKey(_ key: ScreenshotSelectionKey) {
        guard !panels.isEmpty else { return }
        switch key {
        case .escape: cancel()
        case .space: switchMode(to: mode.toggling(.window))
        case .tab: switchMode(to: mode.toggling(.ocr))
        }
    }

    private func switchMode(to next: ScreenshotCaptureMode) {
        mode = next
        applyMode()
    }

    private func applyMode() {
        AppLog.info("screenshot", "Capture mode is now \(mode).")
        for panel in panels { panel.apply(mode: mode) }
        hover.candidates = []
        updateHover(at: NSEvent.mouseLocation)
    }

    /// One hit test in flight, latest pointer kept: a fast sweep never queues stale requests behind a slow app.
    private func updateHover(at appKitPoint: CGPoint) {
        guard !panels.isEmpty else { return }
        guard !panels.contains(where: \.isDragging) else { return clearHover() }
        if mode == .window { return showWindowHover(at: appKitPoint) }
        if hover.inFlight {
            hover.pending = appKitPoint
            return
        }
        let primaryScreenMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let point = ScreenshotWindowPicker.displaySpacePoint(
            fromAppKit: appKitPoint, primaryScreenMaxY: primaryScreenMaxY)
        guard let window = ScreenshotWindowPicker.target(
            at: point, in: hover.windows, excluding: captureChromeWindowIDs())
        else { return clearHover() }
        // Over Spotter's own windows (Settings, Notes…) only the window is offered; see inspectsAccessibility.
        guard ScreenshotElementPicker.inspectsAccessibility(ofOwner: window.ownerPID, selfPID: getpid()) else {
            return applyHover(chain: [], point: point, window: window, appKitPoint: appKitPoint)
        }
        hover.inFlight = true
        let generation = hover.generation
        elementInspector.inspect(point: point, pid: window.ownerPID) { [weak self] chain in
            guard let self, generation == hover.generation else { return }
            hover.inFlight = false
            applyHover(chain: chain, point: point, window: window, appKitPoint: appKitPoint)
            if let pending = hover.pending {
                hover.pending = nil
                updateHover(at: pending)
            }
        }
    }

    private func applyHover(
        chain: [ScreenshotElementNode], point: CGPoint, window: ScreenshotWindowCandidate, appKitPoint: CGPoint
    ) {
        // A late element result must not wipe the window box that replaced it.
        guard mode.picksElements else { return }
        guard !panels.contains(where: \.isDragging) else { return clearHover() }
        let candidates = ScreenshotElementPicker.candidates(chain: chain, point: point, window: window.bounds)
        hover.candidates = candidates
        hover.index = ScreenshotElementPicker.retainedIndex(previous: hover.chosen, in: candidates)
        if hover.index == 0 { hover.chosen = nil }
        hover.scroll.reset()
        showHover(at: appKitPoint)
    }

    /// Window mode boxes the whole window under the pointer, or the whole display where there is none; a click takes exactly that.
    private func showWindowHover(at appKitPoint: CGPoint) {
        let primaryScreenMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let point = ScreenshotWindowPicker.displaySpacePoint(fromAppKit: appKitPoint, primaryScreenMaxY: primaryScreenMaxY)
        let hovered = panels.first { NSMouseInRect(appKitPoint, $0.frame, false) }
        let rect = ScreenshotWindowPicker.target(at: point, in: hover.windows, excluding: captureChromeWindowIDs())
            .map { ScreenshotWindowPicker.appKitRect(fromDisplaySpace: $0.bounds, primaryScreenMaxY: primaryScreenMaxY) }
            ?? hovered?.frame
        for panel in panels { panel.showElementHighlight(panel === hovered ? rect : nil) }
    }

    private func stepHover(delta: Double, continuous: Bool) {
        guard !hover.candidates.isEmpty, mode.picksElements, !panels.contains(where: \.isDragging) else { return }
        let steps = hover.scroll.steps(delta: delta, continuous: continuous)
        guard steps != 0 else { return }
        let index = ScreenshotElementPicker.index(after: hover.index, steps: steps, count: hover.candidates.count)
        guard index != hover.index else { return }
        hover.index = index
        hover.chosen = index == 0 ? nil : hover.candidates[index]
        showHover(at: NSEvent.mouseLocation)
    }

    /// Only the display under the pointer shows the box: a click capture, like a drag, stays on one display.
    private func showHover(at appKitPoint: CGPoint) {
        let primaryScreenMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let rect = hover.current.map {
            ScreenshotWindowPicker.appKitRect(fromDisplaySpace: $0, primaryScreenMaxY: primaryScreenMaxY)
        }
        let hovered = panels.first { NSMouseInRect(appKitPoint, $0.frame, false) }
        for panel in panels { panel.showElementHighlight(panel === hovered ? rect : nil) }
    }

    private func clearHover() {
        hover.candidates = []
        hover.chosen = nil
        for panel in panels { panel.showElementHighlight(nil) }
    }

    private static func windowCandidates() -> [ScreenshotWindowCandidate] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let entries = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        return entries.compactMap { entry in
            guard
                let id = entry[kCGWindowNumber as String] as? Int,
                let layer = entry[kCGWindowLayer as String] as? Int,
                let boundsEntry = entry[kCGWindowBounds as String] as? NSDictionary,
                let bounds = CGRect(dictionaryRepresentation: boundsEntry as CFDictionary)
            else { return nil }
            return ScreenshotWindowCandidate(
                id: CGWindowID(id),
                layer: layer,
                alpha: entry[kCGWindowAlpha as String] as? CGFloat ?? 1,
                bounds: bounds,
                ownerPID: entry[kCGWindowOwnerPID as String] as? pid_t ?? 0)
        }
    }

    /// The windows a capture must never target: the selection overlays it is being driven from, and
    /// the thumbnails and pins earlier captures left on screen. Spotter's other windows — Notes
    /// above all — are ordinary windows the user is entitled to shoot.
    private func captureChromeWindowIDs() -> Set<CGWindowID> {
        var ids = Set(panels.map { CGWindowID($0.windowNumber) })
        ids.formUnion(previews.compactMap(\.windowID))
        ids.formUnion(pins.compactMap(\.windowID))
        return ids
    }

    private func finishSelection(_ localRect: CGRect, on screen: NSScreen) {
        guard ScreenshotGeometry.isCapturable(localRect), let displayID = screen.displayID,
            let snapshot = frozenDisplays[displayID]
        else {
            cancel()
            return
        }
        let captureRect = ScreenshotGeometry.captureRect(
            fromScreenLocal: localRect, screenHeight: screen.frame.height)
        lastCaptureRect = localRect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        if mode == .ocr {
            recognizeText(in: captureRect, snapshot: snapshot)
            return
        }
        let roundedCorners = roundedCorners
        let captureScale = captureScale
        dismissPanels()

        captureTask = Task { [weak self] in
            guard let self else { return }
            guard !Task.isCancelled else { return }
            do {
                let image = try await Self.snapshotImage(snapshot, in: captureRect, scale: captureScale)
                await deliver(image, roundedCorners: roundedCorners)
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "ScreenCaptureKit failed: \(error.localizedDescription)")
                captureTask = nil
                finish(.failed)
            }
        }
    }

    /// Captures the dragged region only to read it: the pixels are recognized and dropped, and the
    /// text lands on the clipboard in their place. Always captured at Retina regardless of the
    /// Resolution setting — recognition accuracy tracks pixel density, and no image is kept, so
    /// honouring a 1x preference here would cost accuracy and save nothing.
    private func recognizeText(in rect: CGRect, snapshot: ScreenshotSnapshot) {
        dismissPanels()
        captureTask = Task { [weak self] in
            guard let self else { return }
            guard !Task.isCancelled else { return }
            do {
                let image = try await Self.snapshotImage(snapshot, in: rect, scale: .retina)
                let startedAt = ProcessInfo.processInfo.systemUptime
                let text = try await ScreenshotTextRecognizer.text(in: image)
                let elapsed = Int((ProcessInfo.processInfo.systemUptime - startedAt) * 1000)
                let engine = ScreenshotTextRecognizer.usesLiveText ? "Live Text" : "Vision"
                AppLog.info("screenshot", "Text recognition took \(elapsed) ms with \(engine).")
                guard !Task.isCancelled else { return }
                captureTask = nil
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    AppLog.info("screenshot", "Text recognition found nothing in the selection.")
                    finish(.noTextFound)
                    return
                }
                writeTextToPasteboard(trimmed)
                AppLog.info("screenshot", "Copied \(trimmed.count) recognized character(s).")
                finish(.textCopied)
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "Text recognition failed: \(error.localizedDescription)")
                captureTask = nil
                finish(.failed)
            }
        }
    }

    // Resolve the display from the pointer because none of the selection panels owns keyboard focus.
    private func captureScreenUnderPointer() {
        let mouse = NSEvent.mouseLocation
        guard
            let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
                ?? NSScreen.main
        else {
            cancel()
            return
        }
        captureScreen(of: screen)
    }

    /// One whole display, captured through the same display path a region uses — the source
    /// rectangle is simply the display's full bounds.
    private func captureScreen(of screen: NSScreen) {
        guard let displayID = screen.displayID, let snapshot = frozenDisplays[displayID] else {
            cancel()
            return
        }
        let captureRect = CGRect(origin: .zero, size: screen.frame.size)
        let captureScale = captureScale
        lastCaptureRect = screen.frame
        dismissPanels()

        captureTask = Task { [weak self] in
            guard let self else { return }
            guard !Task.isCancelled else { return }
            do {
                let image = try await Self.snapshotImage(snapshot, in: captureRect, scale: captureScale)
                // A whole display has no corners to round; the desktop fills every pixel.
                await deliver(image, roundedCorners: false)
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "Screen capture failed: \(error.localizedDescription)")
                captureTask = nil
                finish(.failed)
            }
        }
    }

    /// A window-mode click, hit-tested at the click itself; over no window it takes the display instead.
    // A window image already carries its own rounded alpha corners, so it skips the corner pass.
    private func captureWindowUnderPointer() {
        let primaryScreenMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        let point = ScreenshotWindowPicker.displaySpacePoint(
            fromAppKit: NSEvent.mouseLocation, primaryScreenMaxY: primaryScreenMaxY)
        guard
            let target = ScreenshotWindowPicker.target(
                at: point,
                in: Self.windowCandidates(),
                excluding: captureChromeWindowIDs())
        else {
            captureScreenUnderPointer()
            return
        }
        let captureScale = captureScale
        let includesWindowShadow = includesWindowShadow
        lastCaptureRect = ScreenshotWindowPicker.appKitRect(
            fromDisplaySpace: target.bounds, primaryScreenMaxY: primaryScreenMaxY)
        dismissPanels()

        captureTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            do {
                let image = try await Self.captureImage(
                    windowID: target.id, scale: captureScale,
                    includingShadow: includesWindowShadow)
                await deliver(image, roundedCorners: false)
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "Window capture failed: \(error.localizedDescription)")
                captureTask = nil
                finish(.failed)
            }
        }
    }

    /// Captures one point only to name it: the pixel is sampled, the image is dropped, and the hex
    /// value goes to the clipboard. Sampled at 1x regardless of the Resolution setting — one point
    /// is the colour the user sees, and averaging its Retina quad is the honest single value.
    private func pickColor(at localPoint: CGPoint, on screen: NSScreen) {
        guard let displayID = screen.displayID, let snapshot = frozenDisplays[displayID] else {
            cancel()
            return
        }
        let sampleRect = ScreenshotGeometry.colorSampleRect(
            around: localPoint, within: CGRect(origin: .zero, size: screen.frame.size))
        let captureRect = ScreenshotGeometry.captureRect(
            fromScreenLocal: sampleRect, screenHeight: screen.frame.height)
        dismissPanels()

        captureTask = Task { [weak self] in
            guard let self else { return }
            guard !Task.isCancelled else { return }
            do {
                let image = try await Self.snapshotImage(snapshot, in: captureRect, scale: .oneX)
                let hex = await Task.detached(priority: .userInitiated) {
                    ScreenshotColorSampler.hexColor(from: image)
                }.value
                guard !Task.isCancelled else { return }
                captureTask = nil
                guard let hex else {
                    finish(.failed)
                    return
                }
                writeTextToPasteboard(hex)
                AppLog.info("screenshot", "Copied the sampled colour \(hex).")
                finish(.colorCopied(hex))
            } catch {
                guard !Task.isCancelled else { return }
                AppLog.error("screenshot", "Colour sampling failed: \(error.localizedDescription)")
                captureTask = nil
                finish(.failed)
            }
        }
    }

    private func deliver(_ image: CGImage, roundedCorners: Bool) async {
        let tiff = await Task.detached(priority: .userInitiated) {
            ScreenshotImageProcessor.tiffData(from: image, roundedCorners: roundedCorners)
        }.value
        guard !Task.isCancelled else { return }
        guard let tiff, writeToPasteboard(tiff) else {
            captureTask = nil
            finish(.failed)
            return
        }
        lastCapture = ScreenshotCapturePayload(
            image: image, roundedCorners: roundedCorners, sourceAppName: captureSource?.name,
            sourceBundleID: captureSource?.bundleID)
        captureTask = nil
        finish(.copied)
    }

    /// Reuses the capture pipeline's processing and internal-type marker for an edited image.
    func copyEdited(_ image: CGImage, roundedCorners: Bool) async -> Bool {
        let tiff = await Task.detached(priority: .userInitiated) {
            ScreenshotImageProcessor.tiffData(from: image, roundedCorners: roundedCorners)
        }.value
        guard let tiff else { return false }
        return writeToPasteboard(tiff)
    }

    private static func snapshotImage(
        _ snapshot: ScreenshotSnapshot, in rect: CGRect, scale: ScreenshotCaptureScale
    ) async throws -> CGImage {
        guard let image = await Task.detached(priority: .userInitiated, operation: {
            snapshot.cropped(to: rect, scale: scale)
        }).value else { throw ScreenshotCaptureFailure.displayUnavailable }
        try Task.checkCancellation()
        return image
    }

    private static func captureImage(
        windowID: CGWindowID, scale: ScreenshotCaptureScale, includingShadow: Bool
    ) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            throw ScreenshotCaptureFailure.windowUnavailable
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        // `contentRect` already reserves the shadow margin, so only the ignore flag decides whether it is drawn or cropped away.
        let pixels = scale.pixelSize(
            forPointSize: filter.contentRect.size,
            nativeScale: CGFloat(filter.pointPixelScale))
        configuration.captureResolution = .best
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = !includingShadow
        configuration.width = pixels.width
        configuration.height = pixels.height
        return try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: configuration)
    }

    /// Deliberately unmarked, unlike every other Spotter write: recognized text and a sampled hex
    /// value are the user's own content and belong in clipboard history, where an image capture —
    /// which has its own thumbnail, pin and editor — does not. Owner decision, Aug 2026.
    private func writeTextToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func writeToPasteboard(_ tiff: Data) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.declareTypes([.tiff, ClipboardManager.internalType], owner: nil)
        pasteboard.setData(tiff, forType: .tiff)
        pasteboard.setData(Data(), forType: ClipboardManager.internalType)
        return true
    }

    private func cancel(notifying: Bool) {
        let hadWork = isCapturing
        captureTask?.cancel()
        captureTask = nil
        dismissPanels()
        if notifying, hadWork { finish(.cancelled) }
        if !notifying { completion = nil }
    }

    private func dismissPanels() {
        selectionStartedAt = nil
        for key in ScreenshotSelectionKey.allCases { hotKeys.releaseTransientKey(id: key.id) }
        for panel in panels { panel.deactivate() }
        panels = []
        frozenDisplays = [:]
        pointerCapture.stop()
        dragPanel = nil
        hover = HoverState(generation: hover.generation + 1)
        elementInspector.endSession()
        previousCursor?.set()
        previousCursor = nil
        BackgroundCursor.setAllowed(false)
    }

    private func finish(_ result: ScreenshotCaptureResult) {
        let completion = completion
        self.completion = nil
        completion?(result)
    }
}

/// Hover picking's per-session state; `generation` outlives a session so a late hit test can tell it is stale.
private struct HoverState {
    var generation = 0
    var windows: [ScreenshotWindowCandidate] = []
    /// Top-origin display space, narrowest first.
    var candidates: [CGRect] = []
    var index = 0
    /// Set only by a scroll, so the box the user widened to survives small pointer moves inside it.
    var chosen: CGRect?
    var inFlight = false
    var pending: CGPoint?
    var scroll = ScreenshotElementScrollStepper()

    var current: CGRect? { candidates.indices.contains(index) ? candidates[index] : nil }
}

/// The window server drops cursor changes from a background app, so the crosshair would only take
/// hold once a drag grabbed the pointer. Capso's connection property lifts that for the session.
private enum BackgroundCursor {
    private typealias MainConnectionID = @convention(c) () -> UInt32
    private typealias SetConnectionProperty =
        @convention(c) (UInt32, UInt32, CFString, CFTypeRef) -> Int32

    static func setAllowed(_ allowed: Bool) {
        guard let handle = dlopen(nil, RTLD_LAZY) else { return }
        defer { dlclose(handle) }
        guard let connectionSymbol = dlsym(handle, "CGSMainConnectionID"),
            let propertySymbol = dlsym(handle, "CGSSetConnectionProperty")
        else {
            AppLog.info("screenshot", "Background cursor updates are unavailable on this system.")
            return
        }
        let connection = unsafeBitCast(connectionSymbol, to: MainConnectionID.self)()
        _ = unsafeBitCast(propertySymbol, to: SetConnectionProperty.self)(
            connection, connection, "SetsCursorInBackground" as CFString,
            allowed ? kCFBooleanTrue as CFTypeRef : kCFBooleanFalse as CFTypeRef)
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (deviceDescription[key] as? NSNumber)?.uint32Value
    }
}
