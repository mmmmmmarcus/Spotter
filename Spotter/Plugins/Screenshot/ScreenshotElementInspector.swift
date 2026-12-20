import ApplicationServices
import Foundation

/// Hit-tests the Accessibility tree under the pointer for hover picking, off the main thread.
// @unchecked: every mutable field is touched only on `queue`, the one place AX IPC may block.
final class ScreenshotElementInspector: @unchecked Sendable {
    private static let messagingTimeout: Float = 0.1
    private static let maximumDepth = 48
    /// Chromium and Electron build their web tree lazily after the opt-in, so a fresh app gets one late second look.
    private static let treeBuildDelay: TimeInterval = 0.12
    private static let manualAccessibility = "AXManualAccessibility"
    private static let enhancedUserInterface = "AXEnhancedUserInterface"
    private static let stopRoles: Set<String> = ["AXApplication", "AXWindow", "AXSheet", "AXDrawer"]

    private let queue = DispatchQueue(label: "spotter.screenshot.element-inspector", qos: .userInteractive)
    private var applications: [pid_t: AXUIElement] = [:]
    private var optIns: [pid_t: (element: AXUIElement, manual: Bool, enhanced: Bool)] = [:]

    /// Calls back on the main actor with the leaf-first chain, or an empty chain when the app answers nothing.
    func inspect(point: CGPoint, pid: pid_t, completion: @escaping @MainActor @Sendable ([ScreenshotElementNode]) -> Void) {
        queue.async { [self] in
            let (chain, optedInNow) = hitTest(point: point, pid: pid)
            if optedInNow {
                Thread.sleep(forTimeInterval: Self.treeBuildDelay)
                let retry = hitTest(point: point, pid: pid).chain
                DispatchQueue.main.async { completion(retry.count > chain.count ? retry : chain) }
            } else {
                DispatchQueue.main.async { completion(chain) }
            }
        }
    }

    /// Hands back every app's original accessibility flags; the opt-in lasts one selection session, never longer.
    func endSession() {
        queue.async { [self] in
            for optIn in optIns.values {
                if optIn.manual { AXUIElementSetAttributeValue(optIn.element, Self.manualAccessibility as CFString, kCFBooleanFalse) }
                if optIn.enhanced { AXUIElementSetAttributeValue(optIn.element, Self.enhancedUserInterface as CFString, kCFBooleanFalse) }
            }
            optIns = [:]
            applications = [:]
        }
    }

    private func hitTest(point: CGPoint, pid: pid_t) -> (chain: [ScreenshotElementNode], optedIn: Bool) {
        // A self-query would run Spotter's own AppKit/SwiftUI accessibility code on this queue; it broke the Settings window.
        guard ScreenshotElementPicker.inspectsAccessibility(ofOwner: pid, selfPID: getpid()), AXIsProcessTrusted()
        else { return ([], false) }
        let (application, optedIn) = application(for: pid)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(application, Float(point.x), Float(point.y), &hit) == .success,
            var element = hit
        else { return ([], optedIn) }
        var chain: [ScreenshotElementNode] = []
        for _ in 0..<Self.maximumDepth {
            AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
            let role = Self.string(kAXRoleAttribute as CFString, of: element)
            if let frame = Self.frame(of: element) { chain.append(ScreenshotElementNode(frame: frame, role: role)) }
            if let role, Self.stopRoles.contains(role) { break }
            guard let parent = Self.element(kAXParentAttribute as CFString, of: element) else { break }
            element = parent
        }
        return (chain, optedIn)
    }

    private func application(for pid: pid_t) -> (AXUIElement, optedIn: Bool) {
        if let cached = applications[pid] { return (cached, false) }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
        applications[pid] = application
        // Both flags, as SelectedTextReader does: Electron keys off the manual one, Chromium proper off the assistive one.
        let manual = Self.enable(Self.manualAccessibility as CFString, on: application)
        let enhanced = Self.enable(Self.enhancedUserInterface as CFString, on: application)
        if manual || enhanced { optIns[pid] = (application, manual, enhanced) }
        return (application, manual || enhanced)
    }

    /// True only when this call turned the flag on, so the restore never clears a flag VoiceOver or the app set itself.
    private static func enable(_ attribute: CFString, on application: AXUIElement) -> Bool {
        var value: CFTypeRef?
        let wasOn = AXUIElementCopyAttributeValue(application, attribute, &value) == .success
            && (value as? Bool) == true
        guard !wasOn else { return false }
        return AXUIElementSetAttributeValue(application, attribute, kCFBooleanTrue) == .success
    }

    private static func frame(of element: AXUIElement) -> CGRect? {
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value) == .success,
            let value, CFGetTypeID(value) == AXValueGetTypeID()
        {
            var rect = CGRect.zero
            if AXValueGetValue(value as! AXValue, .cgRect, &rect) { return rect }
        }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard let positionValue = axValue(kAXPositionAttribute as CFString, of: element),
            let sizeValue = axValue(kAXSizeAttribute as CFString, of: element),
            AXValueGetValue(positionValue, .cgPoint, &position),
            AXValueGetValue(sizeValue, .cgSize, &size)
        else { return nil }
        return CGRect(origin: position, size: size)
    }

    private static func axValue(_ attribute: CFString, of element: AXUIElement) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success, let value,
            CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        return (value as! AXValue)
    }

    private static func element(_ attribute: CFString, of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success, let value,
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ attribute: CFString, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else { return nil }
        return value as? String
    }
}
