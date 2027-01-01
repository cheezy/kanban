import Foundation

extension LocalizedStringResource {
    /// The string in `locale`, so a view shows it in the locale of its
    /// environment, as a preview or a test in another language sets it, and not
    /// only in the device's.
    func resolved(in locale: Locale) -> String {
        var resource = self
        resource.locale = locale

        return String(localized: resource)
    }

    /// The string in `locale`, or in the app's own language when there is none,
    /// for text iOS shows outside a view, such as a notification.
    func resolved(in locale: Locale?) -> String {
        guard let locale else { return String(localized: self) }

        return resolved(in: locale)
    }
}
