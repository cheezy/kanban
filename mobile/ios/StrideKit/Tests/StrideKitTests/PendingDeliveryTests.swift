import os
import Testing
import UserNotifications

@testable import StrideKit

/// The extension's handler is called exactly once, whether its own content or
/// iOS's time limit gets there first.
@Suite(.timeLimit(.minutes(1)))
struct PendingDeliveryTests {
    /// The contents a handler was called with, in order; the lock lets the
    /// racing test call it from several threads.
    private final class Delivered: Sendable {
        private let contents = OSAllocatedUnfairLock<[UNNotificationContent]>(uncheckedState: [])

        var all: [UNNotificationContent] { contents.withLockUnchecked { $0 } }

        func record(_ content: UNNotificationContent) {
            contents.withLockUnchecked { $0.append(content) }
        }
    }

    private static func content(title: String) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = title
        return content
    }

    private let original = Self.content(title: "W2701 is ready for review")
    private let changed = Self.content(title: "W2701 is ready for review, with its category")
    private let delivered = Delivered()

    private func delivery() -> PendingDelivery {
        PendingDelivery(original: original) { [delivered] in delivered.record($0) }
    }

    @Test("the extension's content is delivered once")
    func finishOnce() {
        let delivery = delivery()

        delivery.finish(with: changed)
        delivery.finish(with: original)
        delivery.expire()

        #expect(delivered.all.map(ObjectIdentifier.init) == [ObjectIdentifier(changed)])
    }

    @Test("the time limit delivers the push as the server sent it")
    func expireDeliversTheOriginal() {
        delivery().expire()

        #expect(delivered.all.map(ObjectIdentifier.init) == [ObjectIdentifier(original)])
    }

    @Test("nothing is delivered after the time limit")
    func finishAfterExpire() {
        let delivery = delivery()

        delivery.expire()
        delivery.finish(with: changed)

        #expect(delivered.all.map(ObjectIdentifier.init) == [ObjectIdentifier(original)])
    }

    @Test("the content and the time limit racing still deliver once")
    func racing() async {
        let delivery = delivery()

        await withDiscardingTaskGroup { group in
            for index in 0..<50 {
                group.addTask {
                    if index.isMultiple(of: 2) {
                        delivery.expire()
                    } else {
                        delivery.finish(with: UNMutableNotificationContent())
                    }
                }
            }
        }

        #expect(delivered.all.count == 1)
    }
}
