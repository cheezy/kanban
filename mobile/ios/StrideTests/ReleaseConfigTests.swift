import Foundation
import Testing

/// What App Store Connect reads from a build before it reaches TestFlight
/// (docs/ios-release.md): the lowest version, the URL schemes, the privacy
/// manifests and the export compliance flag.
struct ReleaseConfigTests {
    private static let collectedType = "NSPrivacyCollectedDataType"
    private static let userDefaults = "NSPrivacyAccessedAPICategoryUserDefaults"

    // From 17.4 the browser window waits on the https callback, so the app
    // needs no scheme of its own, which any other app could register too.
    @Test(
        "the lowest version is 17.4 and no URL scheme is registered",
        arguments: ["Stride", "StrideNotificationService", "StrideWidgets"]
    )
    func lowestVersion(name: String) throws {
        let embedded = try BuiltBundle.embeddedExtensions()
        let built = try #require(name == "Stride" ? BuiltBundle.app : embedded[name])

        try #require(built.infoString("CFBundleName") == name)
        #expect(built.infoString("MinimumOSVersion") == "17.4")
        #expect(built.bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") == nil)
    }

    @Test("the privacy manifest declares no tracking")
    func noTracking() throws {
        let manifest = try BuiltBundle.app.privacyManifest()
        let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])

        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect(manifest["NSPrivacyTrackingDomains"] as? [String] == [])
        #expect(collected.isEmpty == false)
        for type in collected {
            #expect(type["NSPrivacyCollectedDataTypeTracking"] as? Bool == false, "\(type[Self.collectedType] ?? "")")
        }
    }

    // Other data types are what sign-in sends about the device (its name and
    // class, its model, its OS and app version, its language and time zone)
    // and the notification settings.
    @Test("the privacy manifest names what the app sends, each linked to the person and only to run the app")
    func collectedData() throws {
        let manifest = try BuiltBundle.app.privacyManifest()
        let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])

        #expect(collected.compactMap { $0[Self.collectedType] as? String }.sorted() == [
            "NSPrivacyCollectedDataTypeDeviceID",
            "NSPrivacyCollectedDataTypeEmailAddress",
            "NSPrivacyCollectedDataTypeName",
            "NSPrivacyCollectedDataTypeOtherDataTypes",
            "NSPrivacyCollectedDataTypeOtherUserContent",
            "NSPrivacyCollectedDataTypeUserID"
        ])
        for type in collected {
            let name = type[Self.collectedType] as? String ?? ""

            #expect(type["NSPrivacyCollectedDataTypeLinked"] as? Bool == true, "\(name)")
            #expect(
                type["NSPrivacyCollectedDataTypePurposes"] as? [String]
                    == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"],
                "\(name)"
            )
        }
    }

    // The app keeps the last board picked and whether the notifications prompt
    // was answered in its own defaults, and StrideKit the push token's digest.
    @Test("the privacy manifest says the app reads only the defaults it wrote")
    func accessedAPIs() throws {
        let manifest = try BuiltBundle.app.privacyManifest()

        #expect(try Self.declaredAPIs(in: manifest) == [Self.userDefaults: ["CA92.1"]])
    }

    // An extension sends nothing itself. It links StrideKit, whose push token
    // memory names the defaults, so its binary refers to them too.
    @Test(
        "an extension's privacy manifest declares no tracking and nothing collected",
        arguments: ["StrideNotificationService", "StrideWidgets"]
    )
    func extensionManifest(name: String) throws {
        let embedded = try #require(try BuiltBundle.embeddedExtensions()[name])
        let manifest = try embedded.privacyManifest()

        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
        #expect(manifest["NSPrivacyTrackingDomains"] as? [String] == [])
        #expect((manifest["NSPrivacyCollectedDataTypes"] as? [[String: Any]])?.isEmpty == true)
        #expect(try Self.declaredAPIs(in: manifest) == [Self.userDefaults: ["CA92.1"]])
    }

    // HTTPS, the Keychain, the approval signature and SHA-256 hashing (the
    // sign-in challenge, the push token's digest) are all the cryptography the
    // app uses, and each is exempt, so App Store Connect asks nothing.
    @Test("the encryption flag is false")
    func encryptionFlag() {
        #expect(BuiltBundle.app.bundle.infoDictionary?["ITSAppUsesNonExemptEncryption"] as? Bool == false)
    }

    /// Each required-reason API a manifest names, with its reasons. A manifest
    /// names each API once.
    private static func declaredAPIs(
        in manifest: [String: Any],
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> [String: [String]] {
        let types = try #require(
            manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]],
            sourceLocation: sourceLocation
        )

        return try types.reduce(into: [:]) { found, type in
            let name = try #require(type["NSPrivacyAccessedAPIType"] as? String, sourceLocation: sourceLocation)

            try #require(found[name] == nil, "\(name) is named twice", sourceLocation: sourceLocation)
            found[name] = try #require(
                type["NSPrivacyAccessedAPITypeReasons"] as? [String],
                sourceLocation: sourceLocation
            )
        }
    }
}
