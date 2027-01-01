import Foundation
import StrideKit

/// A row of the Settings sheet's Account group, in the order they show. Each
/// opens a page of the web in the browser, always a fixed address on the
/// Stride server and never one from an answer. The app deletes no account
/// itself.
enum SettingsAccountLink: String, CaseIterable, Sendable {
    case privacyPolicy = "privacy-policy"
    /// The privacy policy's section on deleting an account.
    case deleteAccount = "delete-account"

    var title: LocalizedStringResource {
        switch self {
        case .privacyPolicy: .settingsPrivacyPolicy
        case .deleteAccount: .settingsDeleteAccount
        }
    }

    var url: URL {
        switch self {
        case .privacyPolicy: StrideWeb.privacyPolicy
        case .deleteAccount: StrideWeb.accountDeletion
        }
    }

    /// The row's accessibility identifier.
    var identifier: String { "settings-\(rawValue)" }
}
