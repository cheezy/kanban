import Foundation

/// Where `DeviceZone` keeps the time zone the server last took from this
/// device. Its calls are synchronous, so the actor reads and records with no
/// suspension a sign-out could slip into.
public protocol DeviceZoneMemory: Sendable {
    func zone() -> String?
    func record(_ zone: String?)
}

/// The app's memory: the standard defaults, so a start in the same zone sends
/// nothing.
public struct DefaultsDeviceZoneMemory: DeviceZoneMemory {
    private let key: String

    public init() {
        self.init(key: "device.sentTimeZone")
    }

    /// A test passes a key of its own, so it never touches the app's.
    init(key: String) {
        self.key = key
    }

    public func zone() -> String? {
        UserDefaults.standard.string(forKey: key)
    }

    public func record(_ zone: String?) {
        UserDefaults.standard.set(zone, forKey: key)
    }
}
