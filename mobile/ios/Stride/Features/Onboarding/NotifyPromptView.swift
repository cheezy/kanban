import StrideKit
import SwiftUI

/// The Turn on notifications prompt (design 6.2, `IosNotify`): three example
/// notifications, what Stride sends, the two presets with Decisions only
/// chosen, quiet hours, and Turn on and Not now pinned below. At the
/// accessibility text sizes the buttons follow the choices instead, so a
/// pinned bar never covers half the screen. It closes only through its
/// buttons.
struct NotifyPromptView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @State private var model: NotifyPromptModel

    init(model: NotifyPromptModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                NotifySampleStack(samples: model.samples)

                VStack(alignment: .leading, spacing: 8) {
                    // A word too wide for its line breaks with a hyphen:
                    // German broke mid-word with none on the iPhone Duo's
                    // outer display at the largest text (D489, W2974).
                    HyphenatingText(text: LocalizedStringResource.notifyTitle.resolved(in: locale), style: .title)
                        .foregroundStyle(ColorToken.ink.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("notify-title")
                    HyphenatingText(text: LocalizedStringResource.notifyPromise.resolved(in: locale), style: .body)
                        .foregroundStyle(ColorToken.ink2.color)
                        .fixedSize(horizontal: false, vertical: true)
                }

                NotifyChoices(
                    mode: model.mode,
                    quietHoursEnabled: $model.quietHoursEnabled,
                    quietHoursDetail: model.quietHoursDetail(in: locale),
                    isEnabled: model.canAnswer,
                    choose: model.choose
                )

                if typeSize.isAccessibilitySize {
                    answers
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 12)
            // A readable column on an iPad's full width.
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(ColorToken.bg.color)
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize {
                answers
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 640)
                    .frame(maxWidth: .infinity)
                    .background(ColorToken.bg.color)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("notify-answers")
            }
        }
        .interactiveDismissDisabled()
        .task { await model.load() }
    }

    /// Why the last save failed, Turn on and Not now.
    private var answers: some View {
        VStack(spacing: 4) {
            if model.saveFailed {
                NoticeView(text: .notifySaveFailed, isProblem: true, identifier: "notify-save-failed") {
                    model.dismissSaveFailed()
                }
                .padding(.bottom, 8)
            }

            Button {
                Task { await model.turnOn() }
            } label: {
                Text(.notifyTurnOn)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.stridePrimary)
            .disabled(model.canAnswer == false)
            .accessibilityIdentifier("notify-turn-on")

            Button {
                model.notNow()
            } label: {
                Text(.notifyNotNow)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(NavButtonStyle(weight: .semibold))
            .disabled(model.canAnswer == false)
            .accessibilityIdentifier("notify-not-now")
        }
    }
}

#if DEBUG
#Preview("Light") {
    NotifyPromptView(model: NotifyPromptModel(api: FixtureAPI().client, authorizer: nil, state: NotifyPromptState()))
        .preferredColorScheme(.light)
}

#Preview("Dark, German") {
    NotifyPromptView(model: NotifyPromptModel(api: FixtureAPI().client, authorizer: nil, state: NotifyPromptState()))
        .environment(\.locale, Locale(identifier: "de"))
        .preferredColorScheme(.dark)
}
#endif
