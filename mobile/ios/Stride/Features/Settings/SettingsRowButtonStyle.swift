import SwiftUI

/// A Settings row that is a button (a preset, the time zone): its label as
/// the row draws it, on `surface-sunken` while pressed. It never fades the
/// label while off, which took the rows' `ink-3` lines below 4.5:1 offline;
/// the row's own text turns to `ink-3` instead (`SettingsRowText`).
struct SettingsRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? ColorToken.surfaceSunken.color : .clear)
    }
}
