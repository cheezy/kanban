import CoreGraphics
import Testing
@testable import Stride

@Suite("When a swipe on the diff pages")
struct DiffSwipeTests {
    @Test(
        "a movement far enough across, and mostly across, pages",
        arguments: [CGSize(width: -81, height: 0), CGSize(width: 120, height: 59), CGSize(width: -200, height: -99)]
    )
    func pages(movement: CGSize) {
        #expect(DiffSwipe.pages(width: movement.width, height: movement.height))
    }

    @Test(
        "a short or a mostly vertical movement does not page",
        arguments: [CGSize(width: -80, height: 0), CGSize(width: 40, height: 0), CGSize(width: 120, height: 60), CGSize(width: 0, height: -400)]
    )
    func doesNotPage(movement: CGSize) {
        #expect(DiffSwipe.pages(width: movement.width, height: movement.height) == false)
    }

    @Test(
        "a swipe from touch-down to lift turns the page its way",
        arguments: [
            (CGPoint(x: 300, y: 400), CGPoint(x: 140, y: 400), DiffSwipe.Turn.next),
            (CGPoint(x: 60, y: 400), CGPoint(x: 236, y: 420), DiffSwipe.Turn.previous),
            (CGPoint(x: 300, y: 400), CGPoint(x: 219, y: 360), DiffSwipe.Turn.next)
        ]
    )
    func turn(start: CGPoint, end: CGPoint, expected: DiffSwipe.Turn) {
        #expect(DiffSwipe.turn(from: start, to: end) == expected)
    }

    @Test(
        "a short or a mostly vertical swipe turns no page",
        arguments: [
            (CGPoint(x: 300, y: 400), CGPoint(x: 220, y: 400)),
            (CGPoint(x: 300, y: 400), CGPoint(x: 269, y: 400)),
            (CGPoint(x: 100, y: 100), CGPoint(x: 220, y: 160)),
            (CGPoint(x: 200, y: 600), CGPoint(x: 200, y: 200))
        ]
    )
    func noTurn(start: CGPoint, end: CGPoint) {
        #expect(DiffSwipe.turn(from: start, to: end) == nil)
    }

    @Test("a pan begins only when it sets out mostly sideways")
    func begins() {
        #expect(DiffSwipe.begins(velocity: CGPoint(x: -900, y: 100)))
        #expect(DiffSwipe.begins(velocity: CGPoint(x: 500, y: -249)))
        #expect(DiffSwipe.begins(velocity: CGPoint(x: 500, y: 250)) == false)
        #expect(DiffSwipe.begins(velocity: CGPoint(x: 100, y: -3000)) == false)
        #expect(DiffSwipe.begins(velocity: .zero) == false)
    }
}
