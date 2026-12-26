import Foundation

/// One app Spotter drives with Apple Events. Automation is granted per target, so the pane needs
/// one state per target rather than a single row that can only name the pane it is managed in.
struct AutomationTarget: Identifiable, Hashable, Sendable {
    let bundleIdentifier: String
    let name: String
    /// Carried here rather than chosen in the view so the pane's second group is glyphed like its
    /// first; a name alone would leave the list half-indented against the rows above it.
    let symbolName: String

    var id: String { bundleIdentifier }

    /// Every target Spotter actually sends an Apple Event to. Adding a `tell application` elsewhere
    /// without adding it here leaves a permission the pane cannot report.
    static let all: [AutomationTarget] = [
        AutomationTarget(
            bundleIdentifier: "com.apple.finder", name: "Finder", symbolName: "folder"),
        AutomationTarget(
            bundleIdentifier: "com.apple.systemevents", name: "System Events",
            symbolName: "gearshape"),
        AutomationTarget(
            bundleIdentifier: "com.apple.Music", name: "Music", symbolName: "music.note"),
        AutomationTarget(
            bundleIdentifier: "com.apple.Terminal", name: "Terminal", symbolName: "terminal"),
        AutomationTarget(
            bundleIdentifier: "com.googlecode.iterm2", name: "iTerm2", symbolName: "terminal")
    ]
}

/// What macOS reports for one automation target right now.
enum AutomationPermission: Equatable, Sendable {
    case granted
    case denied
    case notDetermined
    /// No public API reports a stored grant for an app that is not running, and launching one to
    /// find out would be worse than not knowing: Spotter sends a stopped app nothing either.
    case targetNotRunning
    case unknown(Int32)
}

enum PermissionsProbe {
    // Spelled out rather than imported: CoreServices' `MacErrors.h` would drag the whole framework
    // into a file whose whole point is that it needs nothing but Foundation.
    static let automationGrantedStatus: Int32 = 0  // noErr
    static let automationDeniedStatus: Int32 = -1743  // errAEEventNotPermitted
    static let automationConsentStatus: Int32 = -1744  // errAEEventWouldRequireUserConsent
    static let automationNotRunningStatus: Int32 = -600  // procNotFound

    static func automationPermission(for status: Int32) -> AutomationPermission {
        switch status {
        case automationGrantedStatus: .granted
        case automationDeniedStatus: .denied
        case automationConsentStatus: .notDetermined
        case automationNotRunningStatus: .targetNotRunning
        default: .unknown(status)
        }
    }
}
