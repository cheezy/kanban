import os

@testable import StrideKit

/// What the server last took of a test's device, kept as long as the test.
final class InMemoryDeviceZoneMemory: DeviceZoneMemory {
    private let stored: OSAllocatedUnfairLock<String?>

    init(_ zone: String? = nil) {
        stored = OSAllocatedUnfairLock(initialState: zone)
    }

    func zone() -> String? {
        stored.withLock { $0 }
    }

    func record(_ zone: String?) {
        stored.withLock { $0 = zone }
    }
}
