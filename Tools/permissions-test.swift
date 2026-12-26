import Foundation

@main
struct PermissionsTest {
    static func main() {
        var failures = 0

        func check(_ description: String, _ condition: @autoclosure () -> Bool) {
            if condition() {
                print("PASS  \(description)")
            } else {
                print("FAIL  \(description)")
                failures += 1
            }
        }

        // MARK: - Automation status mapping

        check(
            "noErr is granted",
            PermissionsProbe.automationPermission(for: 0) == .granted)
        check(
            "errAEEventNotPermitted is denied",
            PermissionsProbe.automationPermission(for: -1743) == .denied)
        check(
            "errAEEventWouldRequireUserConsent has not been asked",
            PermissionsProbe.automationPermission(for: -1744) == .notDetermined)
        check(
            "procNotFound means the target is not running",
            PermissionsProbe.automationPermission(for: -600) == .targetNotRunning)
        // An unexpected status must stay unexpected: silently folding it into denied would invent a
        // permission problem, and folding it into granted would hide a real one.
        check(
            "an unexpected status is reported verbatim",
            PermissionsProbe.automationPermission(for: -1708) == .unknown(-1708))
        check(
            "a positive unexpected status is reported verbatim",
            PermissionsProbe.automationPermission(for: 42) == .unknown(42))

        check(
            "the mapping uses the measured constants",
            PermissionsProbe.automationGrantedStatus == 0
                && PermissionsProbe.automationDeniedStatus == -1743
                && PermissionsProbe.automationConsentStatus == -1744
                && PermissionsProbe.automationNotRunningStatus == -600)

        // MARK: - Automation targets

        check("every target Spotter drives is listed", AutomationTarget.all.count == 5)
        check(
            "the listed bundle identifiers are the ones Spotter sends events to",
            Set(AutomationTarget.all.map(\.bundleIdentifier)) == [
                "com.apple.finder", "com.apple.systemevents", "com.apple.Music",
                "com.apple.Terminal", "com.googlecode.iterm2"
            ])
        check(
            "no target is listed twice",
            Set(AutomationTarget.all.map(\.id)).count == AutomationTarget.all.count)
        check(
            "every target carries a glyph so the pane's two groups match",
            AutomationTarget.all.allSatisfy { !$0.symbolName.isEmpty })

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
