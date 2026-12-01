import SwiftUI

/// The ⌘ menu's Review section: the five review shortcuts, which a hardware
/// keyboard reaches on an iPad and an iPhone. Each is greyed when the shown
/// review cannot take it, and all are while no review shows.
struct ReviewCommands: Commands {
    @FocusedValue(\.reviewShortcuts) private var shortcuts

    var body: some Commands {
        CommandMenu(Text(.tabReview)) {
            ForEach(ReviewShortcut.allCases, id: \.self) { shortcut in
                Button {
                    shortcuts?.run(shortcut)
                } label: {
                    Text(shortcut.title)
                }
                .keyboardShortcut(shortcut.keyEquivalent, modifiers: [])
                .disabled(shortcuts?.isEnabled(shortcut) != true)
            }
        }
    }
}
