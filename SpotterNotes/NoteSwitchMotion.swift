import Foundation

/// Which side a newly opened Note slides in from. Foundation-only and pure so `Tools/note-ios-test.swift` pins it.
enum NoteSwitchMotion {
    /// 1 slides in from the right, -1 from the left. A page turn wins over positions, since next wraps from the last Note to the first.
    static func direction(
        from old: UUID, to new: UUID, oldOrder: [UUID], newOrder: [UUID],
        navigation: NoteNavigationDirection?
    ) -> Int {
        if let navigation { return navigation == .next ? 1 : -1 }
        // Both positions come from the new order where possible, so a new Note at the front comes from the left.
        guard let target = newOrder.firstIndex(of: new),
            let source = newOrder.firstIndex(of: old) ?? oldOrder.firstIndex(of: old)
        else { return 1 }
        return target >= source ? 1 : -1
    }
}
