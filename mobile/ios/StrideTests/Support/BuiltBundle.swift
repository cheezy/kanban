import Foundation
import Testing

/// A built app or extension, read from disk.
struct BuiltBundle {
    let bundle: Bundle

    /// The app that hosts the tests.
    static let app = BuiltBundle(bundle: .main)

    /// The extensions embedded in the app, by name.
    static func embeddedExtensions(
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: BuiltBundle] {
        let directory = try #require(Bundle.main.builtInPlugInsURL, sourceLocation: sourceLocation)
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)

        // The test bundle itself is in the same directory, as an .xctest.
        return try urls.filter { $0.pathExtension == "appex" }.reduce(into: [:]) { found, url in
            let bundle = try #require(Bundle(url: url), sourceLocation: sourceLocation)

            found[url.deletingPathExtension().lastPathComponent] = BuiltBundle(bundle: bundle)
        }
    }

    func infoString(_ key: String) -> String? {
        bundle.object(forInfoDictionaryKey: key) as? String
    }

    /// The bundle's privacy manifest, `PrivacyInfo.xcprivacy`, which App Store
    /// Connect reads from the app and from each extension.
    func privacyManifest(sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: Any] {
        let url = try #require(
            bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
            "the bundle holds no PrivacyInfo.xcprivacy",
            sourceLocation: sourceLocation
        )
        let list = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)

        return try #require(list as? [String: Any], sourceLocation: sourceLocation)
    }

    /// The entitlements the target was built with, without the ones Xcode adds
    /// to every target.
    ///
    /// A simulator build's code signature holds none; the linker puts them in the
    /// executable as a property list.
    func entitlements(sourceLocation: SourceLocation = #_sourceLocation) throws -> [String: Any] {
        let url = try #require(bundle.executableURL, sourceLocation: sourceLocation)
        let executable = try Data(contentsOf: url)
        let key = try #require(
            executable.firstRange(of: Data("application-groups".utf8)),
            "the executable holds no app group entitlement",
            sourceLocation: sourceLocation
        )
        let start = try #require(
            executable[..<key.lowerBound].lastRange(of: Data("<?xml".utf8)),
            sourceLocation: sourceLocation
        )
        let end = try #require(
            executable[key.upperBound...].firstRange(of: Data("</plist>".utf8)),
            sourceLocation: sourceLocation
        )
        let list = try PropertyListSerialization.propertyList(
            from: executable[start.lowerBound..<end.upperBound],
            format: nil
        )
        let added = ["application-identifier", "com.apple.developer.team-identifier", "get-task-allow"]
        let entitlements = try #require(list as? [String: Any], sourceLocation: sourceLocation)

        return entitlements.filter { added.contains($0.key) == false }
    }
}
