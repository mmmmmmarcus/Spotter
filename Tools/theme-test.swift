import AppKit
import SwiftUI

/// Guards the appearance ramp in `Theme.Colors`: every surface token has to resolve differently in
/// light and dark, and the dark stops must stay exactly where they were before light mode existed —
/// a regression there restyles the shipped look by accident.
@main
struct ThemeTests {
    @MainActor
    static func main() {
        var failures = 0

        func check(_ message: String, _ condition: @autoclosure () -> Bool) {
            if condition() {
                print("PASS  \(message)")
            } else {
                failures += 1
                print("FAIL  \(message)")
            }
        }

        func resolve(_ color: Color, _ name: NSAppearance.Name) -> (
            r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
        ) {
            var out: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let c = NSColor(color).usingColorSpace(.deviceRGB)!
                out = (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
            }
            return out
        }

        func check(
            _ name: String, _ color: Color,
            darkWhite: Bool, darkAlpha: CGFloat, lightWhite: Bool, lightAlpha: CGFloat
        ) {
            let dark = resolve(color, .darkAqua)
            let light = resolve(color, .aqua)
            check(
                "\(name) is \(darkWhite ? "white" : "black") \(darkAlpha) in dark",
                dark.r == (darkWhite ? 1 : 0) && abs(dark.a - darkAlpha) < 0.001)
            check(
                "\(name) is \(lightWhite ? "white" : "black") \(lightAlpha) in light",
                light.r == (lightWhite ? 1 : 0) && abs(light.a - lightAlpha) < 0.001)
        }

        // Quick AI is the dark surface under either system appearance, so its tokens pin one stop twice.
        check("Quick AI is pinned to the dark surface", Theme.QuickAI.appearance?.name == .darkAqua)
        check("quickAIUserBubble", Theme.Colors.quickAIUserBubble,
              darkWhite: true, darkAlpha: 1, lightWhite: true, lightAlpha: 1)
        check("quickAIUserText", Theme.Colors.quickAIUserText,
              darkWhite: false, darkAlpha: 1, lightWhite: false, lightAlpha: 1)
        check("quickAIUserSecondaryText", Theme.Colors.quickAIUserSecondaryText,
              darkWhite: false, darkAlpha: 0.62, lightWhite: false, lightAlpha: 0.62)
        check("worldClockOcean", Theme.Colors.worldClockOcean,
              darkWhite: false, darkAlpha: 0.35, lightWhite: true, lightAlpha: 0.45)
        check("worldClockLand", Theme.Colors.worldClockLand,
              darkWhite: true, darkAlpha: 0.24, lightWhite: false, lightAlpha: 0.18)
        check("worldClockNight", Theme.Colors.worldClockNight,
              darkWhite: false, darkAlpha: 0.55, lightWhite: false, lightAlpha: 0.12)
        // Dark stops are the pre-light-mode values, verbatim.
        check(
            "panelScrim", Theme.Colors.panelScrim,
            darkWhite: false, darkAlpha: 0.40, lightWhite: true, lightAlpha: 0.55)
        check(
            "selection", Theme.Colors.selection,
            darkWhite: true, darkAlpha: 0.10, lightWhite: false, lightAlpha: 0.08)
        check(
            "rowHover", Theme.Colors.rowHover,
            darkWhite: true, darkAlpha: 0.05, lightWhite: false, lightAlpha: 0.04)
        check(
            "menuHover", Theme.Colors.menuHover,
            darkWhite: true, darkAlpha: 0.10, lightWhite: false, lightAlpha: 0.08)
        check(
            "separator", Theme.Colors.separator,
            darkWhite: true, darkAlpha: 0.10, lightWhite: false, lightAlpha: 0.12)
        check(
            "controlSurface", Theme.Colors.controlSurface,
            darkWhite: true, darkAlpha: 0.10, lightWhite: false, lightAlpha: 0.08)
        check(
            "border", Theme.Colors.border,
            darkWhite: true, darkAlpha: 0.20, lightWhite: false, lightAlpha: 0.18)
        check(
            "textSecondary", Theme.Colors.textSecondary,
            darkWhite: true, darkAlpha: 0.60, lightWhite: false, lightAlpha: 0.62)
        check(
            "textTertiary", Theme.Colors.textTertiary,
            darkWhite: true, darkAlpha: 0.40, lightWhite: false, lightAlpha: 0.42)
        check(
            "cardStroke", Theme.Colors.cardStroke,
            darkWhite: true, darkAlpha: 0.10, lightWhite: false, lightAlpha: 0.10)
        check(
            "surfaceGlow", Theme.Colors.surfaceGlow,
            darkWhite: true, darkAlpha: 0.06, lightWhite: false, lightAlpha: 0.05)
        check("quickAIBackdrop", Theme.Colors.quickAIBackdrop,
              darkWhite: false, darkAlpha: 1, lightWhite: false, lightAlpha: 1)
        check("quickAIBackdropLower", Theme.Colors.quickAIBackdropLower,
              darkWhite: false, darkAlpha: 0.55, lightWhite: false, lightAlpha: 0.55)
        check("quickAIBackdropBottom", Theme.Colors.quickAIBackdropBottom,
              darkWhite: false, darkAlpha: 0.35, lightWhite: false, lightAlpha: 0.35)
        check("quickAIControlTint", Theme.Colors.quickAIControlTint,
              darkWhite: true, darkAlpha: 0.16, lightWhite: true, lightAlpha: 0.16)
        check("quickAIHistorySelectionFill", Theme.Colors.quickAIHistorySelectionFill,
              darkWhite: true, darkAlpha: 0.22, lightWhite: true, lightAlpha: 0.22)
        check("quickAIHistorySelectionBorder", Theme.Colors.quickAIHistorySelectionBorder,
              darkWhite: true, darkAlpha: 0.70, lightWhite: true, lightAlpha: 0.70)
        // Frost brightens glass; a dark tint would shadow it.
        check(
            "glassFrost", Theme.Colors.glassFrost,
            darkWhite: true, darkAlpha: 0.05, lightWhite: true, lightAlpha: 0.30)
        for (appearance, gray) in [(NSAppearance.Name.darkAqua, CGFloat(0.72)), (.aqua, CGFloat(0.42))] {
            let border = resolve(Theme.Colors.screenshotSelectionBorder, appearance)
            check("screenshotSelectionBorder uses opaque neutral gray in \(appearance.rawValue)",
                abs(border.r - gray) < 0.001 && abs(border.g - gray) < 0.001
                    && abs(border.b - gray) < 0.001 && border.a == 1)
        }
        check(
            "screenshotHitSurface", Theme.Colors.screenshotHitSurface,
            darkWhite: false, darkAlpha: 1.0 / 255.0,
            lightWhite: false, lightAlpha: 1.0 / 255.0)
        check(
            "screenshotSelectionOverlay", Theme.Colors.screenshotSelectionOverlay,
            darkWhite: true, darkAlpha: 0.05, lightWhite: false, lightAlpha: 0.05)
        check(
            "screenshotSizeLabelBackground", Theme.Colors.screenshotSizeLabelBackground,
            darkWhite: false, darkAlpha: 0.65, lightWhite: false, lightAlpha: 0.65)
        check(
            "screenshotSizeLabelText", Theme.Colors.screenshotSizeLabelText,
            darkWhite: true, darkAlpha: 1.0, lightWhite: true, lightAlpha: 1.0)
        check(
            "screenshotCursorBody", Theme.Colors.screenshotCursorBody,
            darkWhite: false, darkAlpha: 1.0, lightWhite: false, lightAlpha: 1.0)
        check(
            "screenshotCursorGlyph", Theme.Colors.screenshotCursorGlyph,
            darkWhite: true, darkAlpha: 1.0, lightWhite: true, lightAlpha: 1.0)

        // Selection must always beat hover, in both appearances — the shared row `fill` precedence
        // is meaningless if the two read the same weight.
        for (label, name) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            let selection = resolve(Theme.Colors.selection, name)
            let hover = resolve(Theme.Colors.rowHover, name)
            check("selection outweighs hover in \(label)", selection.a > hover.a)
        }

        // The brand violet is the one hue, and it does not shift with appearance.
        check(
            "brand stays fixed across appearances",
            resolve(Theme.Colors.brand, .darkAqua) == resolve(Theme.Colors.brand, .aqua))

        // The Notes tint ramp: every tint carries a distinct pair of stops, and its wash stays far
        // enough under the swatch that editor text never has to compete with it.
        for tint in NoteTint.allCases {
            let accentDark = resolve(Theme.Colors.noteTintAccent(tint), .darkAqua)
            let accentLight = resolve(Theme.Colors.noteTintAccent(tint), .aqua)
            check(
                "\(tint.rawValue) accent is opaque in both appearances",
                accentDark.a == 1 && accentLight.a == 1)
            check(
                "\(tint.rawValue) accent takes a deeper stop in light",
                accentDark.r + accentDark.g + accentDark.b > accentLight.r + accentLight.g
                    + accentLight.b)
            let washDark = resolve(Theme.Colors.noteTintWash(tint), .darkAqua)
            let washLight = resolve(Theme.Colors.noteTintWash(tint), .aqua)
            check(
                "\(tint.rawValue) wash stays faint",
                abs(washDark.a - 0.24) < 0.001 && abs(washLight.a - 0.16) < 0.001)
            check(
                "\(tint.rawValue) wash keeps its accent hue",
                abs(washDark.r - accentDark.r) < 0.001 && abs(washLight.r - accentLight.r) < 0.001)
        }
        check(
            "no two tints share a dark stop",
            Set(
                NoteTint.allCases.map {
                    let c = resolve(Theme.Colors.noteTintAccent($0), .darkAqua)
                    return "\(c.r)-\(c.g)-\(c.b)"
                }
            ).count == NoteTint.allCases.count)

        // Lined Paper's untinted stops are Clackety Clack's asset-catalog values, in sRGB bytes.
        func sRGBBytes(_ color: Color, _ name: NSAppearance.Name) -> [Int] {
            var bytes: [Int] = []
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                let c = NSColor(color).usingColorSpace(.sRGB)!
                bytes = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent]
                    .map { Int(($0 * 255).rounded()) }
            }
            return bytes
        }
        for (label, color, dark, light) in [
            ("notePaperBackground", Theme.Colors.notePaperBackground, [41, 41, 41, 255], [255, 255, 255, 255]),
            ("notePaperRule", Theme.Colors.notePaperRule, [67, 67, 67, 255], [187, 221, 248, 255]),
            ("notePaperMargin", Theme.Colors.notePaperMargin, [92, 69, 76, 255], [239, 165, 171, 255]),
        ] {
            check("\(label) dark stop", sRGBBytes(color, .darkAqua) == dark)
            check("\(label) light stop", sRGBBytes(color, .aqua) == light)
        }
        check(
            "notePaperTintedRule", Theme.Colors.notePaperTintedRule,
            darkWhite: true, darkAlpha: 0.14, lightWhite: false, lightAlpha: 0.12)
        for tint in NoteTint.allCases {
            let marginDark = resolve(Theme.Colors.notePaperTintedMargin(tint), .darkAqua)
            let marginLight = resolve(Theme.Colors.notePaperTintedMargin(tint), .aqua)
            let accentDark = resolve(Theme.Colors.noteTintAccent(tint), .darkAqua)
            let accentLight = resolve(Theme.Colors.noteTintAccent(tint), .aqua)
            check(
                "\(tint.rawValue) paper margin is its accent at 0.55",
                abs(marginDark.a - 0.55) < 0.001 && abs(marginLight.a - 0.55) < 0.001
                    && abs(marginDark.r - accentDark.r) < 0.001
                    && abs(marginLight.r - accentLight.r) < 0.001)
        }

        check("dark appearance reports isDark", NSAppearance(named: .darkAqua)!.isDark)
        check("light appearance does not", !NSAppearance(named: .aqua)!.isDark)
        check("a transparent plugin window keeps its 20-point radius", Theme.Radius.window == 20)

        print(failures == 0 ? "\nTheme: ALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }
}
