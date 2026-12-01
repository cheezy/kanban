import Foundation
import StrideKit
import UIKit

extension DeviceDetails {
    /// This device, as the server records it at sign-in.
    @MainActor
    static func current(bundle: Bundle = .main) -> DeviceDetails {
        let device = UIDevice.current

        return DeviceDetails(
            name: device.name,
            deviceClass: deviceClass(for: device.userInterfaceIdiom),
            model: modelIdentifier(),
            osVersion: device.systemVersion,
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            // The app's own language, so the server writes to the person in it.
            locale: bundle.preferredLocalizations.first,
            timeZone: TimeZone.current.identifier
        )
    }

    /// The class the server records for a device of `idiom`: an iPad is a
    /// tablet, and every other device a phone. The server lets a tablet
    /// approve a change too large for a phone (`approvable_here`), so this
    /// follows the device, never the window: a large iPhone on its side has
    /// a regular width too, and an iPad in a narrow window is still a tablet.
    nonisolated static func deviceClass(for idiom: UIUserInterfaceIdiom) -> DeviceClass {
        idiom == .pad ? .tablet : .phone
    }

    /// Such as `iPhone17,1`: the hardware, where `UIDevice.model` says only
    /// "iPhone".
    private static func modelIdentifier() -> String? {
        #if targetEnvironment(simulator)
        if let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return model }
        #endif
        var system = utsname()
        guard uname(&system) == 0 else { return nil }

        let machine = withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        return machine.isEmpty ? nil : machine
    }
}
