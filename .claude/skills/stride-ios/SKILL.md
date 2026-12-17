---
name: stride-ios
description: Use when writing, testing, reviewing or completing any change under mobile/ios/ in the Stride repository (Swift, project.yml, string catalog, asset catalogs, StrideTests, StrideUITests, StrideKit). Holds how a task goes here, which the swiftui-pro, swift-concurrency-pro, swift-testing-pro and swiftdata-pro skills cannot know - working a task, the mix tasks and hook modes, generated files, the skill review and the Stride review rules - and names its four topic skills (stride-ios-testing, stride-ios-versions, stride-ios-design, stride-ios-data). Load it alongside those skills, before the first change.
---

# Stride iOS

This skill holds how an iOS task goes in this repository and on this Mac, which
the general Swift skills cannot know. Load it with the Swift skills that
`~/.claude/rules/skill-routing.md` names, before the first change. The rules files
come first: [mobile/CLAUDE.md](../../../mobile/CLAUDE.md) and
[mobile/ios/CLAUDE.md](../../../mobile/ios/CLAUDE.md) say what the app must do.

## The topic skills

The rest is split by topic. Load the ones the change needs, alongside this one:

- `stride-ios-testing`: simulators, UI test gestures, `Drawing` snapshot tests, test side effects, break-its. Every task.
- `stride-ios-versions`: CI's Xcode and iOS against this Mac's, the iOS 26 and 27 quirks. Any change to UI tests or accessibility.
- `stride-ios-design`: strings in all seven locales, the design artifact, its artboards, token mapping and component specs. Any visible text or screen.
- `stride-ios-data`: the approval key, the cache and SwiftData, live updates, the decision flows. Any change that touches them.

## Before you write

**Plan**
- List every element and state of the artboard and give each a field in a content type the view only reads, as `ReviewContent` does, before coding (W2796).
- Dispatch the planner on a medium task, as the decision matrix says (W2796).
- Plan a stub state and a UI test that shows each edge case the task names on the screen; a model test alone fails review (W2802).
- Plan for the claim's hour; when the completion comes after the claim expires, say so in the notes (W2796).
- Put no side project inside a task (W2803).

**Tests and runs**
- Follow the leaner plan: dispatch the `stride-ios-reviewer` rounds before the first simulator run, so their fixes ride on runs you make anyway; changed suites on the iOS 27.2 iPhone 18 Pro while working; one pass on the iOS 27.2 iPad only when a changed screen differs there; no whole-scheme run per task, since the nightly CI suite and one run before a TestFlight build cover it; leave iOS 26 to CI (W2803, W3012).
- Expect `mix ios.test` to leave the accessibility audits and the app's animations off, except in a test that keeps them (`launchSignedIn(keepingAnimations: true)`, D492); a change to visible UI runs its changed UI suites once with `--audits` on the iPhone 18 Pro before the whole scheme. The nightly full suite and the pre-TestFlight sweep audit everything (W3012).
- Before picking the changed suites, grep every test target for each value the change alters (such as `.notAllowed`) and add each suite that asserts it: LargeChangeTests still expected the old answer to a plan_required 403, and only the 40-minute whole scheme found it (W2969).
- Write the largest-text UI test first (`-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`), before any audit filter (W2796).
- Keep each audit filter to one container, named by an identifier, with its measured pair in a comment (W2796).
- Break-it only logic-heavy unit tests the task adds or changes (a model decision, a parser, a race guard), in one batch; skip break-its for simple or UI tests (user, 2026-12-03, after W3012 ran the whole scheme four times), apart from a UI test the task requires to fail without its fix (D492).
- Record every break in the completion notes, one per line with the test and `file:line` that caught it, before the first review (W2796).
- Break every ExUnit guard test the task adds or changes too, an added assertion in an old test included, before the first review: W2821's review found three guard tests with no break record, in a task whose charters had shown sibling guards passing with the thing they guard removed.
- Give each edge case a charter names its screen states as `ScreenCase` drawings when no UI test walks it: "offline then online on the review screen" had only a model test until the review asked for the offline saved copy to be drawn (W2821).
- Check that each `behaviour_test_matrix` row's test asserts that behaviour itself (W2796).
- Read every new doc comment against the code it describes (W2796).

**Commands**
- Run `MIX_ENV=test mix ios.lessons` after each round of Swift edits and before every simulator run; a `// lesson-ok: <reason>` counts only on the flagged line or the line directly above (W2803, W2815).
- Build and test from the repository root with `MIX_ENV=test mix ios.test --simulator <UDID>` and `MIX_ENV=test mix ios.deploy --simulator <UDID>`; never without `MIX_ENV=test`.
- Run a few tests by naming them after the options (`StrideUITests/ShellUITests`); there is no `--only` (W2790).
- Pass a full UDID, never a simulator name.
- Script a file edit with `python3 -I`, never `ruby -e` (W2813).
- After a hand `xcodegen` or `xcodebuild` run, add `-skipPackagePluginValidation` to every building `xcodebuild` call.
- Run anything over two minutes in the background, one simulator at a time, and never under a `timeout`: a long run is not a failure, and a killed run has to be run again. W2969's iPad pass was killed at 900 seconds after its unit tests had passed (user, 2026-12-02).
- For a sweep, build once (`build-for-testing`), then `test-without-building` per device, touched tests first, stop at the first failure, and fix every failure a run shows before the next run (W2800).
- Search logs for `\x{2718}` or `✘ Test "` and for `\.swift:[0-9]+:[0-9]+: error:`, never for `: error:` (W2798).
- After changing `mobile/shared/`, run `MIX_ENV=test mix mobile.strings`, `mobile.tokens` and `mobile.api`, then both `test/kanban/mobile/` and `test/mix/tasks/mobile/`.
- When an iOS CI run fails, dispatch the `stride-ios-ci-triage` agent with the run id; do not read the logs in the main context.

**Hooks**
- Switch hooks with `./ios_dev.sh` and back with `./stride_dev.sh`; never commit or "fix" the modified `.stride.md`.
- Keep the task inside `mobile/` and the mobile string files, so `ios_elixir_checks.sh` stays fast (W2797).
- Write Elixir that passes credo the first time: pipe instead of nested calls (tests too), ABC size under 20, about 15 strings per msgid list; run credo on it at once (W2787, W2788, W2789, W2801).
- After moving a msgid, rerun `MIX_ENV=test mix gettext.extract --merge` and `mix mobile.strings` (W2789).
- Ask before overriding another dependency's cap in `mix.exs` (W2797).
- Keep scratch copies and notes in the session scratchpad: `after_doing` commits with `git add -A`.
- Make a draft's scratch worktree on its own branch (`git worktree add -b <name> <path> main`), never on `main` itself: W2968's draft worktree sat on `main` and its two scratch commits moved the real `main` ref until a review caught it (W2976).
- Build every required completion field before the first send; after a 422, fix the payload and resend from main (W2794).
- Run `python3 -I .claude/skills/stride-ios/scripts/check_complete.py <payload.json>` on every completion payload and send only after it prints `payload ok`: it checks the stride-completing-tasks "REQUIRED BODY", which W2970's payload missed (`skills_version`, `issues_found`, `acceptance_criteria_checked`). Update the script when the plugin's contract changes (W2970).
- When `after_doing` fails on a test outside the task, read `.stride/.hook-result-after_doing.json` for the failing test and seed, rerun it alone with that seed, and find the cause before sending again; a cause in the test goes into the next task's branch, since a tracked change here voids the whole-scheme record (W2970: `agents_channel_test.exs:453` read skew; the Chrome fork deadlock).
- Run the whole scheme at most once in a task, and only for a real reason (a change to shared test plumbing such as `StubSignIn.swift` or `AccessibilityAudit.swift`); after a failure, fix it and rerun only the failed tests, never the whole scheme again. `after_doing` no longer checks a whole-scheme record (user, 2026-12-03, after W3012 ran the whole scheme four times).
- Never edit or remove the record or the run log that `mix ios.test` writes; only the user clears them (W2817).
- After every completion, check `git log -1` and `git status`; if the commit is missing, run `bash test/ios_elixir_checks.sh`, commit with the hook's command, then finish `after_goal` (W2797, W2798).
- Rerun a failing test outside `mobile/` alone with the hook's seed before changing anything; it may be a known flake.
- Give a new `docs/*.md` its `docs/README.md` entry in the same change, and run `test/kanban/docs_index_test.exs` and `docs_relative_links_test.exs` before any commit made outside the hooks: `docs/ios-ci.md` reached main without one and turned the Elixir CI red (c040045c, W2971).
- Keep Python's `__pycache__/` out of commits (it is in `.gitignore`): compiling `.claude/hooks/skill_gate.py` made one, and `after_doing`'s `git add -A` would commit it (W2971).
- Run `MIX_ENV=test mix credo --strict` on every new or changed test file before the first review, not only on `lib/`: W2971's new gate test had 13 nested calls, and `after_doing` would have refused it.

**Generated files**
- Never edit `Stride.xcodeproj`, the `.xcstrings` catalogs, `L10n.swift`, `Colors.xcassets`, `DesignTokens.swift` or `openapi.json` by hand; run their generator.
- Write a new generator as an Elixir module in `lib/kanban/mobile/` with a staleness test, even when a task names a script.
- Give a mix task test that calls a generator a tmp `root:`, and give every explicit-path `generate/1` test each new output (W2787, W2798).
- List each file the widget starts to use in `project.yml`'s `StrideWidgets` sources in the same change (W2815).
- Read an `anyOf` enum-or-string field as `x.value1?.rawValue ?? x.value2`; `class` is `_class`; read the schema in `openapi.json`, not DerivedData (W2797, W2803).
- Make a StrideKit `[[String: Any]]` constant a computed `static var` (W2803).
- Use the generated type styles such as `.textStyle(.body)`; sizes come from `type_scale.ex`, never a Swift literal `lesson:hard-coded-font`

**SwiftUI**
- Use `TimelineView(.everyMinute)`, never `.periodic(from: .now, by:)` (W2797) `lesson:periodic-timeline`
- Bind to the model's property and react in `onChange`, or take the selection and a closure; no `Binding(get:set:)` (W2803) `lesson:manual-binding`
- Use `NavigationStack`, `clipShape(.rect(cornerRadius:))`, `foregroundStyle`, `ignoresSafeArea`, `tint` and the two-parameter `onChange` `lesson:deprecated-swiftui`
- Start async work with `.task`, which is cancelled when the view goes, not a `Task` in `onAppear` `lesson:task-in-on-appear`
- Never name a generic parameter `Body`; use `Content` (W2797) `lesson:generic-body`
- Give the model every decision, even a one-line Bool, and test it; a system callback in a view only hands its value to a model (W2802, W2813).
- Put a layout decision over the data in a computed property on the content value, with a unit test (W2797).
- Pass a subview the values and closures it uses, never the whole view model (W2797).
- Measure text (`UIFont`, `NSAttributedString.size()`) in an `onGeometryChange` or `onChange` action into `@State`, never in `body`, which runs on every pass: `HyphenatingText` measured every word of every time zone row (W2972 review).
- Measure a column's width for a layout choice on a frame with zero minimums (`.frame(minWidth: 0, maxWidth: .infinity)`): a frame with only `maxWidth` grows to content wider than the column, and a width that picks the content then grows it without end; the iPad review workspace hung in layout (W2817).
- Check the data version and the request counter in a failure handler, and the counter after every `await` in a reload, the cache store too (W2797).
- Disable a sending sheet's Cancel button while it sends, not only the swipe to dismiss.
- Disable a button whose action is not built yet; never give it an empty closure (W2797).
- Join translated sentences through one catalog string with placeholders, never `joined(separator: " ")` (W2797).
- Pick the expanded layout with `sizeClass == .regular`.
- Take a screen's model that holds what the person typed, chose or paged to from the router (`ScreenModels`, kept per tab and route), never `@State` built in the view: a fold of an iPhone Duo, a narrow iPad window or a split view swaps the tab bar for the sidebar and builds every screen again (W2972). Keep a model only while its route is on the stack: `keep(_:)` runs only when a stack changes, so a model stored for a route off it would never go (W2972 review).
- Keep one type per file; put a shared view in `DesignSystem/Views` under a neutral name and reuse it, such as `DecisionIdentifier` (W2797).
- Use `Array(x.enumerated())` with `id: \.offset` in a `ForEach` over values that can repeat (W2797).
- Give hardware-keyboard shortcuts as a `CommandMenu` whose buttons read a `@FocusedValue` the shown screen sets with `.focusedSceneValue`, each `.disabled` when it cannot act and all off while a sheet is open, so a letter typed in a field is only typed; a shortcut that does what a button does calls the button's own action, Face ID included (`ReviewCommands`, W2818).
- Set a shortcut's focused value on every screen that shows what it acts on, a pushed one too, and hand nil from a covered one so the screen on top wins: F worked only in the iPad's workspace until the phone's file screen set its own (`DiffModel.shortcuts(keys:)`, W2818 review).
- Make a value handed to `.focusedSceneValue` (or any view input) that holds a closure `Equatable` on its state alone: a new closure on every body pass made the focused value change on every pass, the screen drew itself again without end, and a UI test timed out on the frozen review after 290 seconds (`ReviewShortcuts`, `ReviewQueueKeys`, W2818).
- Make a type's shared default a computed `static var` when the type holds a closure: a `static let` of a non-`Sendable` value fails Swift 6's `#MutableGlobalVariable` check, and the first changed-suite run spent its build on that error (`ReviewQueueKeys.unqueued`, W2818).
- Format an elapsed time through `ElapsedTime.text(since:at:in:width:)`, and pick test times away from the half (W2809).
- Give a new overload a label when its argument enum shares a case name with another's (W2813).
- Render server text with `Text(verbatim:)` or a `String`, never a `LocalizedStringKey`.

**Concurrency and safety**
- Never log, print or snapshot a device token, refresh token, approval key or signature; the app does not log `lesson:logging`
- Use an actor, a value type or `OSAllocatedUnfairLock`; `@unchecked Sendable` hides a race `lesson:unchecked-sendable`
- Use `@MainActor` and `await`, not `DispatchQueue.main` `lesson:main-queue`
- `Mutex` needs iOS 18: use `OSAllocatedUnfairLock`, or `HeardRequests` in a test (W2813) `lesson:mutex-before-ios-18`
- Write `try await`, never `await try` (W2809) `lesson:await-try`

**Swift Testing and UI tests**
- Never `try!`: handle the error, or make the test `throws` `lesson:force-try`
- Write `== false` inside `#expect`, not `!` (W2797) `lesson:expect-not`
- Never index through `?? []`; use `try #require(x.dropFirst(n).first)` (W2797) `lesson:index-through-default`
- Record an issue; never `preconditionFailure` in an injected closure (W2797) `lesson:precondition-in-test`
- Pass a closure, not a key path, to a predicate inside `#expect` (W2809) `lesson:expect-key-path-predicate`
- `#require` a helper's preconditions with a `sourceLocation` parameter; a wait helper records an issue on timeout; release a semaphore gate with `defer` (W2797).
- Never compare a function's output with the same function; turn a loop over cases into `@Test(arguments:)` (W2797).
- Never nest `#require` inside `#require`; bind the inner value first, and `try #require` a range's bound before building the range (W2797).
- Put test doubles in `StrideTests/Support/` and shared UI steps in `StrideUITests/StubSignIn.swift`, never a private copy (W2797).
- Answer only the first `FixtureAPI` call with the error, and assert the number of calls (W2797).
- Make every UI assertion able to fail: an off-screen lazy-list element never `exists`; match Back by `identifier == "BackButton"`; give each kind of element its own identifier; wait for an element before asserting `isEnabled` (W2797).

**Review**
- Dispatch the `stride-ios-reviewer` agent after the last Swift change and before `stride:task-reviewer`, fix every finding (the low ones too), and dispatch it again after the fixes; the skill gate refuses the task-reviewer dispatch on a Swift branch until it has run after the last Swift change (W2797).
- An edit only in `StrideTests/`, `StrideKitTests/` or `StrideUITests/` counts as a code fix but does not earn review round two.
- Dispatch the last `stride-ios-reviewer` round with the Agent tool, never by resuming an earlier run through SendMessage: the gate counts only a dispatch that starts after the last Swift change, and refused W2970's task review after a resumed round 4 came back clean (W2970).

## Skill map

The skill gate needs these skills loaded before an edit of each path; a file
needs every row it matches. The map is `.claude/skill-map.json`, and
`test/kanban/claude_skill_gate_test.exs` keeps this table in step with its
iOS and Phoenix rows.

| Paths | Skills |
|---|---|
| `mobile/ios/**` | `stride-ios`, `stride-ios-testing` |
| `mobile/ios/Stride/**/*.swift`, `mobile/ios/StrideWidgets/**/*.swift`, `mobile/ios/StrideNotificationService/**/*.swift` | `swiftui-pro:swiftui-pro` |
| `mobile/ios/StrideTests/**`, `mobile/ios/StrideUITests/**`, `mobile/ios/StrideKit/Tests/**` | `swift-testing-pro:swift-testing-pro` |
| `mobile/ios/StrideKit/Sources/**/*.swift` | `swift-concurrency-pro:swift-concurrency-pro` |
| `mobile/ios/**/*.swift` when the text matches `import SwiftData\|@Model\b\|ModelContext\|ModelContainer\|FetchDescriptor` | `swiftdata-pro:swiftdata-pro` |
| `mobile/ios/Stride/Features/**`, `mobile/ios/Stride/DesignSystem/**` | `stride-ios-design` |
| `mobile/ios/StrideUITests/**` | `stride-ios-versions` |
| `mobile/ios/StrideKit/Sources/StrideKit/{Approval,Cache,Live,Push}/**`, `mobile/ios/Stride/Features/Review/**`, `mobile/ios/Stride/Widget/**` | `stride-ios-data` |
| `lib/**/*.ex`, `test/**/*.ex`, `test/**/*.exs`, `config/**/*.exs`, `priv/**/*.exs`, `**/*.heex`, `mix.exs` | `stride-development-guidelines`, `elixir-phoenix-guide:elixir-essentials` |
| `test/**/*.ex`, `test/**/*.exs` | `elixir-phoenix-guide:testing-essentials` |
| `lib/kanban_web/**`, `**/*.heex` | `phoenix-framework`, `elixir-phoenix-guide:phoenix-liveview-essentials` |
| `priv/repo/migrations/**` | `elixir-phoenix-guide:ecto-migrations-safety` |
| `assets/**` | `stride-development-guidelines` |

Exempt: `**/*.md`, `docs/**`, `.stride/**`, `.claude/**`, `mobile/ios/build/**`, `mobile/ios/**/*.xcstrings`, `mobile/ios/Stride/DesignSystem/L10n.swift`.

## References

- [references/working-a-task.md](references/working-a-task.md): how W2796's four review rounds happened; read when planning a task.
- [references/commands.md](references/commands.md): the mix tasks, sweeps and log searches in full; read before a test run or a generator.
- [references/hook-modes.md](references/hook-modes.md): the hook modes, the Elixir checks and completion recovery; read when a hook fails or a completion looks wrong.
- [references/generated-files.md](references/generated-files.md): every generated file, its generator and the client's traps; read before touching the contract, tokens, strings or the widget.
- [references/skill-review.md](references/skill-review.md): every finding earlier skill reviews made, verbatim; the `stride-ios-reviewer` agent reads it, and read it while writing Swift.
- [references/review-rules.md](references/review-rules.md): what Stride's task reviewer counts against an iOS task; read before the review.

## Keep this skill current

- When an iOS task teaches something the Swift skills and CLAUDE.md files lack, add it in the same task as one line here (with the task id, and `lesson:<id>` when `mix ios.lessons` enforces it) and its story in the matching reference file, or in the topic skill it belongs to. Rules the app must follow go in `mobile/ios/CLAUDE.md`.
- When the lesson is a line of Swift a pattern can catch, add a rule to `lib/mix/ios/lessons.ex`, with a breaking and a keeping line in `test/mix/tasks/ios/lessons_test.exs` (W2803).
- Correct or delete a line that turned out wrong.
- The project skill gate (`docs/claude-skill-gate.md`, `.claude/hooks/skill-gate.sh`) warns on an edit made before the skills in the Skill map are loaded, and still refuses the task review until they are; when it warns, load the skills it names; never turn it off, since only the user does (W2971).
- Edit a mapped file with the Edit or Write tool. A `python3` or heredoc script that writes counts every path it mentions as a target, so a script that mentions a Swift path needs the Swift skills even when it writes a doc (W2971).
- Change `.claude/hooks/skill-gate.sh` in one write, never in steps: it runs on the call that edits it, and a half-edited copy refused every Edit, Write and Bash call in two sessions until the filesystem MCP tool, which is not hooked, rewrote it (W2971).
