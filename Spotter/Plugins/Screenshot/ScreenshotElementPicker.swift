import CoreGraphics
import Foundation

/// One Accessibility element on the hit-tested chain, in top-origin display space.
struct ScreenshotElementNode: Equatable, Sendable {
    let frame: CGRect
    let role: String?
}

/// Which element frames hover picking offers, narrowest first, and how a scroll walks between them.
enum ScreenshotElementPicker {
    /// Smaller than this is a glyph or a separator, not something anyone frames a screenshot around.
    static let minimumSide: CGFloat = 8
    /// Frames this close on every edge are one visual box; offering both makes a scroll step look dead.
    static let duplicateTolerance: CGFloat = 2
    /// A press that travels less than this is a click on the highlight, not a tiny region drag.
    static let clickTolerance: CGFloat = 4

    /// `chain` runs leaf-first; frames clip to the window (scrolled-off parts still report) and the window always closes the list.
    static func candidates(chain: [ScreenshotElementNode], point: CGPoint, window: CGRect) -> [CGRect] {
        var frames: [CGRect] = []
        for node in chain {
            let frame = node.frame.standardized.intersection(window)
            guard !frame.isNull, frame.width >= minimumSide, frame.height >= minimumSide,
                frame.insetBy(dx: -0.5, dy: -0.5).contains(point)
            else { continue }
            append(frame, to: &frames)
        }
        if window.width >= minimumSide, window.height >= minimumSide { append(window, to: &frames) }
        return frames
    }

    /// Having scrolled out to a card, a twitch onto a neighbouring label must not snap the highlight back down.
    static func retainedIndex(previous: CGRect?, in candidates: [CGRect]) -> Int {
        guard let previous, let index = candidates.firstIndex(where: { isSameBox($0, previous) })
        else { return 0 }
        return index
    }

    /// Positive steps widen toward the window, negative steps narrow toward the leaf.
    static func index(after index: Int, steps: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + steps, 0), count - 1)
    }

    /// Never Spotter itself: macOS answers a process's AX query about itself on the calling thread, running AppKit/SwiftUI off main.
    static func inspectsAccessibility(ofOwner ownerPID: Int32, selfPID: Int32) -> Bool {
        ownerPID > 0 && ownerPID != selfPID
    }

    static func isClick(from start: CGPoint, to end: CGPoint) -> Bool {
        abs(end.x - start.x) < clickTolerance && abs(end.y - start.y) < clickTolerance
    }

    static func isSameBox(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) <= duplicateTolerance && abs(a.minY - b.minY) <= duplicateTolerance
            && abs(a.maxX - b.maxX) <= duplicateTolerance && abs(a.maxY - b.maxY) <= duplicateTolerance
    }

    private static func append(_ frame: CGRect, to frames: inout [CGRect]) {
        if let last = frames.last, isSameBox(last, frame) {
            frames[frames.count - 1] = frame
        } else {
            frames.append(frame)
        }
    }
}

/// A trackpad streams small fractional deltas, so it needs a larger budget per step than a notched wheel.
struct ScreenshotElementScrollStepper {
    static let wheelThreshold = 1.0
    static let continuousThreshold = 4.0
    private var accumulated = 0.0

    mutating func steps(delta: Double, continuous: Bool) -> Int {
        let threshold = continuous ? Self.continuousThreshold : Self.wheelThreshold
        if accumulated != 0, (accumulated > 0) != (delta > 0) { accumulated = 0 }
        accumulated += delta
        let steps = Int(accumulated / threshold)
        accumulated -= Double(steps) * threshold
        return steps
    }

    mutating func reset() { accumulated = 0 }
}
