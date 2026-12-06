import Foundation

/// A sheet over the shell: one a corner button opens, or the notifications
/// prompt.
enum ShellSheet: String, CaseIterable, Identifiable, Sendable {
    case newTask
    case settings
    /// The Turn on notifications prompt, once after the first sign-in.
    case notify

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .newTask: .shellNewTask
        case .settings: .shellSettings
        case .notify: .notifyTitle
        }
    }
}
