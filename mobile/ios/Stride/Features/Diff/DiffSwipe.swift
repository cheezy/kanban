import CoreGraphics

/// When a sideways movement counts as a page turn.
enum DiffSwipe {
    /// Which way a swipe pages: leftwards to the next file, rightwards to the previous one.
    enum Turn {
        case next
        case previous
    }

    /// A movement pages when it runs more than 80 points across and
    /// more than twice as far across as up or down.
    static func pages(width: CGFloat, height: CGFloat) -> Bool {
        abs(width) > 80 && abs(width) > abs(height) * 2
    }

    /// The page turn of a finger that came down at `start` and lifted at
    /// `end`, or nil when the movement does not page.
    static func turn(from start: CGPoint, to end: CGPoint) -> Turn? {
        let width = end.x - start.x
        guard pages(width: width, height: end.y - start.y) else { return nil }

        return width < 0 ? .next : .previous
    }

    /// A pan begins only when it sets out mostly sideways, so a scroll never
    /// waits on it.
    static func begins(velocity: CGPoint) -> Bool {
        abs(velocity.x) > abs(velocity.y) * 2
    }
}
