import Foundation
import StrideKit

/// The person and this device, from `GET /api/me`.
struct SettingsAccount: Hashable, Sendable {
    let name: String
    /// The Organization's name, nil for a person in none.
    let organization: String?
    let deviceName: String
    let signedInAt: Date
    /// A member of an Organization, whose admin can sign the device out.
    let adminCanSignOut: Bool

    init(_ me: Components.Schemas.Me) {
        name = me.user.displayName
        organization = me.organization?.name
        deviceName = me.device.name
        signedInAt = me.device.signedInAt
        let role = me.organization.map { $0.role.value1?.rawValue ?? $0.role.value2 ?? "" }
        adminCanSignOut = role != nil && role != Components.Schemas.MeOrganization.RolePayload.Value1Payload.orgAdmin.rawValue
    }

    /// The person's avatar, from their name.
    var avatar: AgentAvatarContent { AgentAvatarContent(name: name, isPerson: true) }

    /// "Signed in 2 Nov 2026", with "your admin can sign it out" for a member of
    /// an Organization, in `locale` and `zone`.
    func signedInLine(in locale: Locale, zone: TimeZone) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.locale = locale
        style.timeZone = zone
        let date = signedInAt.formatted(style)
        let line: LocalizedStringResource = adminCanSignOut ? .settingsSignedInAdmin(date: date) : .settingsSignedIn(date: date)
        return line.resolved(in: locale)
    }
}
