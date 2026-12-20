import UIKit

/// The two inks a ruled page is drawn in; its fill belongs to the screen behind the editor.
struct NotePaperInk: Equatable {
    let rule: UIColor
    let margin: UIColor
}

/// Lined Paper's rules and margin, a subview in the editor's scrolling content so they move with the text. Its shape layers cover only a band around the visible rows, rebuilt when the editor scrolls out of it or the layout changes.
final class NotePaperView: UIView {
    var ink: NotePaperInk? {
        didSet { applyInk() }
    }

    private let rules = CAShapeLayer()
    private let margin = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        layer.addSublayer(rules)
        layer.addSublayer(margin)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: NotePaperView, _) in
            view.applyInk()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("NotePaperView is built in code")
    }

    /// `band` and `ruleOffsets` are in the editor's content coordinates; every rule is pixel-snapped there and two device pixels wide.
    func show(band: CGRect, ruleOffsets: [CGFloat], scale: CGFloat) {
        let stroke = NotePaperRules.strokeWidth(scale: scale)
        let rulePath = CGMutablePath()
        for y in ruleOffsets {
            let snapped = NotePaperRules.snapped(y, scale: scale)
            rulePath.addRect(
                CGRect(x: 0, y: snapped - stroke / 2 - band.minY, width: band.width, height: stroke))
        }
        let marginPath = CGPath(
            rect: CGRect(
                x: NotePaperRules.marginX(scale: scale) - stroke / 2, y: 0, width: stroke,
                height: band.height),
            transform: nil)
        // The keyboard's inset change lays the editor out inside an animation block; the page must not glide after it.
        UIView.performWithoutAnimation { frame = band }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rules.frame = bounds
        margin.frame = bounds
        rules.path = rulePath
        margin.path = marginPath
        CATransaction.commit()
    }

    private func applyInk() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rules.fillColor = ink?.rule.resolvedColor(with: traitCollection).cgColor
        margin.fillColor = ink?.margin.resolvedColor(with: traitCollection).cgColor
        CATransaction.commit()
    }
}
