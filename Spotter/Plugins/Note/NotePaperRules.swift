import CoreGraphics
import Foundation

/// Lined Paper geometry in the text view's flipped coordinates; pure for `Tools/note-test.swift`.
enum NotePaperRules {
    /// The margin line's distance from the page's left edge.
    static let marginOffset: CGFloat = 28
    /// Clear space between the margin line and the first character.
    static let marginGap: CGFloat = 10
    /// Added after every ruled line so a descender never touches its rule; the rule sits mid-gap.
    static let extraLineSpacing: CGFloat = 4

    /// Extra left inset that moves text from the shared inset to just right of the margin line.
    static func leadingInset(textInset: CGFloat) -> CGFloat {
        max(0, marginOffset + marginGap - textInset)
    }

    /// How far below a baseline a rule falls: past the font's descent, centred in the added spacing.
    static func ruleDepth(descent: CGFloat) -> CGFloat {
        descent + extraLineSpacing / 2
    }

    static func rowHeight(lineHeight: CGFloat) -> CGFloat {
        lineHeight + extraLineSpacing
    }

    /// Rules and the margin are two device pixels wide: one point on Retina, crisp on any display.
    static func strokeWidth(scale: CGFloat) -> CGFloat {
        2 / max(scale, 1)
    }

    /// A two-pixel stroke centred on a pixel boundary covers two whole pixels instead of smearing.
    static func snapped(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let scale = max(scale, 1)
        return (value * scale).rounded(.down) / scale
    }

    static func marginX(scale: CGFloat) -> CGFloat {
        snapped(marginOffset, scale: scale)
    }

    /// Indices n ≥ 0 of rows `firstRuleY + n * rowHeight` inside `minY...maxY` (the dirty rect only).
    static func rowRange(
        firstRuleY: CGFloat, rowHeight: CGFloat, minY: CGFloat, maxY: CGFloat
    ) -> ClosedRange<Int>? {
        guard rowHeight > 0, minY.isFinite, maxY.isFinite, firstRuleY.isFinite, maxY >= minY
        else { return nil }
        let first = max(0, Int(((minY - firstRuleY) / rowHeight).rounded(.up)))
        let lastValue = ((maxY - firstRuleY) / rowHeight).rounded(.down)
        guard lastValue >= CGFloat(first) else { return nil }
        return first...Int(lastValue)
    }

    /// The continuation rules below the text, starting at `firstRuleY`, that fall in `minY...maxY`.
    static func continuationRules(
        firstRuleY: CGFloat, rowHeight: CGFloat, minY: CGFloat, maxY: CGFloat
    ) -> [CGFloat] {
        guard let rows = rowRange(
            firstRuleY: firstRuleY, rowHeight: rowHeight, minY: minY, maxY: maxY)
        else { return [] }
        return rows.map { firstRuleY + CGFloat($0) * rowHeight }
    }
}
