import Testing

@testable import Stride

/// One screen in one state, built against the fixtures, for
/// `ScreenSnapshotTests` to draw. A new screen or state gets a case here.
struct ScreenCase: Sendable, CustomTestStringConvertible {
    /// The screen's name, such as "Review", shared by all its states.
    let screen: String
    /// The state's name, such as "loading".
    let state: String
    /// The token the screen fills its window with, or nil for the system's
    /// background, which Sign in and Update required use.
    var background: ColorToken? = .bg
    /// The height of a phone's drawings: tall, so a scrolled screen shows
    /// whole, or a phone's for a screen that centres itself or pins bars to
    /// its edges. A screen only an iPad shows is drawn in the iPad's window
    /// instead.
    var height = 2_700
    /// Whether the state shows text. A loading skeleton shows only blocks.
    var hasText = true
    /// How the screen lays out on an iPad, or nil when the iPad test leaves
    /// this state to the phone's drawings.
    var pad: PadLayout?
    /// Whether the German test draws this state.
    var inGerman = false
    /// Builds the screen with its model already in the state.
    let build: @MainActor @Sendable () async throws -> ScreenSubject

    init(
        _ screen: String,
        _ state: String,
        background: ColorToken? = .bg,
        height: Int = 2_700,
        hasText: Bool = true,
        pad: PadLayout? = nil,
        inGerman: Bool = false,
        build: @escaping @MainActor @Sendable () async throws -> ScreenSubject
    ) {
        self.screen = screen
        self.state = state
        self.background = background
        self.height = height
        self.hasText = hasText
        self.pad = pad
        self.inGerman = inGerman
        self.build = build
    }

    var testDescription: String { "\(screen), \(state)" }

    /// Whether only an iPad shows this screen, so every test draws it in a
    /// regular width.
    var isOnlyOnPad: Bool { Self.padOnly.contains { $0.screen == screen } }

    /// Every case a phone shows, which the tests draw in a phone's window.
    static let all: [ScreenCase] = [
        signIn, updateRequired, shell,
        now, reply, attempt, notifyPrompt,
        reviewQueue, review, diff, requestChanges,
        boards, task,
        agents, targets, goals, target, goal,
        capture, settings, timeZone,
    ].flatMap(\.self)

    /// Every case, those only an iPad draws too.
    static let everywhere: [ScreenCase] = all + padOnly

    /// The cases the iPad test draws in a regular width.
    static let onPad: [ScreenCase] = everywhere.filter { $0.pad != nil }

    /// The cases the German test draws.
    static let german: [ScreenCase] = everywhere.filter(\.inGerman)

    /// The screens with more than one state, whose states must each draw
    /// their own view: a phone's screens and the iPad's review workspace.
    static let screens: [String] = {
        var seen: [String] = []
        for name in everywhere.map(\.screen) where !seen.contains(name) && states(of: name).count > 1 {
            seen.append(name)
        }

        return seen
    }()

    static func states(of screen: String) -> [ScreenCase] {
        everywhere.filter { $0.screen == screen }
    }
}
