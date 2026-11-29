import SwiftUI
import UIKit

/// The sideways swipe, as a UIKit pan that never stands in a scroll's way.
@available(iOS 18, *)
struct SidewaysPan: UIGestureRecognizerRepresentable {
    let next: () -> Void
    let previous: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    /// Measures the swipe from where the finger came down, not from the pan's
    /// own translation. SwiftUI makes this recognizer on the first touch after
    /// each page, and a pan's translation starts where it begins recognizing:
    /// when the main thread is busy at touch-down, as it is while the next
    /// file loads, the pan begins late and a full swipe measured 31 points,
    /// under the 80 a page needs, so the swipe was dropped.
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard recognizer.state == .ended, let touchDown = context.coordinator.touchDown else { return }

        switch DiffSwipe.turn(from: touchDown, to: recognizer.location(in: nil)) {
        case .next: next()
        case .previous: previous()
        case nil: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// Where the touch that may become a swipe came down, in the window.
        /// The window, not the view, so a scroll during the swipe does not move it.
        private(set) var touchDown: CGPoint?

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if recognizer.state == .possible {
                touchDown = touch.location(in: nil)
            }
            return true
        }

        /// Only a movement that sets out mostly sideways, so an up or down
        /// flick never waits on the pan.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }

            return DiffSwipe.begins(velocity: pan.velocity(in: pan.view))
        }
    }
}
