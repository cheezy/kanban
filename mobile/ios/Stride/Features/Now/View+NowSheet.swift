import SwiftUI

extension View {
    /// Shows the sheet a Now card's button opened: a reply or a failed hook's
    /// attempt. The shell calls it outside the switch between the tab bar and
    /// the sidebar, so a fold keeps a reply open with its keyboard, as it does
    /// New task and Request changes (W2974 review); a preview, which has no
    /// shell, calls it on the screen it shows.
    func nowSheet(_ actions: NowActions) -> some View {
        sheet(item: Bindable(actions).sheet) { sheet in
            switch sheet {
            case .reply(let reply):
                ReplySheet(reply: reply) { await actions.send(reply) }
            case .attempt(let attempt):
                HookAttemptView(attempt: attempt)
            }
        }
    }
}
