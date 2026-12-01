---
name: stride-ios
description: Use when writing, testing, reviewing or completing any change under mobile/ios/ in the Stride repository (Swift, project.yml, string catalog, asset catalogs, StrideTests, StrideUITests, StrideKit). Holds how a task goes here, which the swiftui-pro, swift-concurrency-pro, swift-testing-pro and swiftdata-pro skills cannot know - working a task, the mix tasks and hook modes, generated files, the skill review and the Stride review rules - and names its four topic skills (stride-ios-testing, stride-ios-versions, stride-ios-design, stride-ios-data). Load it alongside those skills, before the first change.
---

# Stride iOS

This skill adds what the general Swift skills cannot know about this repository
and this Mac. Load it together with the Swift skills that `~/.claude/rules/skill-routing.md`
names for the change. The rules files still come first:
[mobile/CLAUDE.md](../../../mobile/CLAUDE.md) and
[mobile/ios/CLAUDE.md](../../../mobile/ios/CLAUDE.md) say what the app must do;
this skill says how the work goes here and what has gone wrong before.

**Keep this skill current.** When an iOS task teaches something that is not in
the Swift skills or the CLAUDE.md files (a tool quirk, a failure and its cause,
a review rule, a design fact), add it to the matching section below in the same
task, as one or two plain sentences with the task id. Correct or delete a line
that has turned out wrong. Rules the app must follow belong in
`mobile/ios/CLAUDE.md`, not here. When the lesson is a line of Swift that a
pattern can catch, also add a rule for it to `lib/mix/ios/lessons.ex`, with a
breaking and a keeping line in `test/mix/tasks/ios/lessons_test.exs`, so
`mix ios.lessons` catches it next time instead of a review (W2803).

## The topic skills

This skill holds how a task goes here. The rest is split by topic so each
load stays small; load the ones the change needs, alongside this one:

- `stride-ios-testing`: the approved simulators, UI test gestures, the
  `Drawing` snapshot tests, test side effects and the break-it checks. Load it
  for any task that runs or changes tests, which is every task.
- `stride-ios-versions`: CI's Xcode and iOS against this Mac's, and the iOS 26
  and 27 quirks. Load it when a change touches UI tests or accessibility.
- `stride-ios-design`: adding strings in all seven locales, and the design
  artifact, its artboards, the token mapping and the component specs. Load it
  for any visible text or screen.
- `stride-ios-data`: the approval key, the cache and SwiftData, live updates
  and the decision flows. Load it when a change touches any of them.

Add a lesson to the topic skill it belongs to; this one keeps only what every
task needs.

## Working a task without extra rounds

W2796 (the review screen) needed four review rounds and ran hours past its
claim. Each round found something a first pass could have found. Do these
before the first review:

- **Map the artboard before coding.** List every visible element of the
  artboard and its states (counts, identifiers, times, colours, empty and error
  states) and give each a field in a content type the view only reads, as
  `ReviewContent` does. Round 1 found four design elements missing and the
  section logic in the views.
- **Dispatch the planner on a medium task**, as the decision matrix says.
  W2796 planned inline and missed what the planner would have listed.
- **Write the largest-text UI test first**, launched with
  `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`,
  before any audit filter. A filter written first hid a bar that covered half
  the screen until round 2.
- **Keep each audit filter to one container**, named by an identifier, with
  its measured pair in a comment. A broad one is a review finding.
- **Follow the leaner test plan** (the user chose it on 2026-11-28, after
  W2803 took hours): while working, run only the changed suites on the iOS 27.2
  iPhone 18 Pro; before completing, one pass of them on the iOS 27.2 iPad; the
  hook then runs the iPhone, and its `mix ios.test` record line goes into the
  completion. Leave iOS 26 to CI rather than chasing the 26.4 audit's
  misjudgements locally: CI's pull request gate runs no audit, and a failure
  only in its nightly `full` suite becomes its own small task. Break-its cover the unit tests a task adds or changes, in one
  batch; skip UI-test break-its. Put no side project inside a task.
- **Check each `behaviour_test_matrix` row against its test**: the named test
  must assert that behaviour itself. Round 3 found a test named for the
  section order that did not check it.
- **Read every new doc comment against the code** it describes; round 3 found
  one that said a row stacks "when it does not fit" while the code stacks at
  the accessibility sizes.
- **Record the break-it list in full** in the completion notes, one break per
  line with the test and `file:line` that caught it, before the first review.
- **Run credo on any Elixir you touch** right away (see Strings in `stride-ios-design`).
- **Plan for the claim's hour.** A medium screen with UI tests on four
  simulators takes longer; the completion still counts after the claim
  expires, but say so in the notes.

## Commands

- Run `MIX_ENV=test mix ios.lessons` after each round of Swift edits and before
  every simulator run. It checks the added lines against the lessons in these
  skills in about a second. `mix ios.test` and the hook run it first, but a hand
  `xcodebuild` run or a scratch script skips it. Its first run, on W2803, named
  the `.lineLimit(1)` chip label behind five failed "Text clipped" layout
  attempts. [docs/ios-mix-tasks.md](../../../docs/ios-mix-tasks.md#checking-the-lessons)
  has the options and the `// lesson-ok: <reason>` comment.
  The comment counts only on the flagged line or the line directly above it;
  W2815's sat two lines above, over a longer comment, and the check still
  failed.
- Build and test from the repository root with the mix tasks, always in the test
  environment: `MIX_ENV=test mix ios.test --simulator <UDID>` and
  `MIX_ENV=test mix ios.deploy --simulator <UDID>`. Without `MIX_ENV=test` the
  task compiles the `:dev` build that the user's running server reads.
  [docs/ios-mix-tasks.md](../../../docs/ios-mix-tasks.md) has the options.
  `ios.deploy` opens no Simulator window unless `--open`.
- To run some tests only, name them after the options:
  `MIX_ENV=test mix ios.test --simulator <UDID> StrideUITests/ShellUITests`.
  The task has no `--only` option (W2790).
- Ruby on this Mac fails with "Bad CPU type", so script a file edit with
  `python3 -I`, not `ruby -e` (W2813).
- Pass a full UDID, never a name: a name can pick a simulator the user has not
  approved (see Simulators in `stride-ios-testing`).
- Each task runs `xcodegen generate` first. After a hand `xcodegen` or
  `xcodebuild` run, every building `xcodebuild` call needs
  `-skipPackagePluginValidation`, because the OpenAPI generator is a build plugin.
- Wrap long runs in `timeout 900`, and run them in the background when they can
  pass two minutes. Run one simulator at a time; several at once overload this Mac.
- Re-running tests across devices: build once, test many. `mix ios.test`
  builds again for every simulator. For a sweep, run `xcodegen generate`, then
  one `xcodebuild build-for-testing -destination 'generic/platform=iOS Simulator'
  -derivedDataPath <dir> -skipPackagePluginValidation`, then
  `xcodebuild test-without-building -destination id=<UDID> -derivedDataPath <dir>
  -only-testing:...` per device. One simulator build serves the iOS 26.4 and
  27.2 runtimes, since the target is iOS 17. Order the runs to fail fast: the
  tests the change touches first, on every device, stopping at the first
  failure; the broad suites once, last. Fix every failure the run shows before
  the next run, never one per sweep. W2800 lost hours to full sweeps that each
  found one failure.
- The full log of each run is in `build/`. In xcresult output and the logs a
  failed test's `✘` is written `\x{2718}`, so search for that, not the symbol.
  A plain `xcodebuild test` log (a break-it run) writes the symbol itself,
  sometimes after a zero-width space, so search it for `✘ Test "` with no line
  anchor. Never filter on `: error:`: StrideKit's tests print CoreData
  `error:` lines on every run, which hide both compile errors and failed tests;
  match `\.swift:[0-9]+:[0-9]+: error:` instead (W2798).
- After changing `mobile/shared/` sources, run the generator in the test
  environment: `MIX_ENV=test mix mobile.strings`, `MIX_ENV=test mix mobile.tokens`,
  `MIX_ENV=test mix mobile.api`. Their staleness tests are in `test/kanban/mobile/`
  and `test/mix/tasks/mobile/`; run both folders, not just one.

## Hook modes

- `./ios_dev.sh` switches the Stride hooks to the iOS set and `./stride_dev.sh`
  switches back. In iOS mode `.stride.md` shows as modified; that is expected,
  so never commit or "fix" it.
- In iOS mode `after_doing` runs `MIX_ENV=test mix ios.test` on the iPhone
  simulator, then `bash test/ios_elixir_checks.sh`, then the task commit. It
  tests no iPad: run the iPad yourself before completing.
- `ios_elixir_checks.sh` stays fast only while every file changed against main is
  under `mobile/` (or is `ios.yml` or `ios-rerun.yml`, this skill or one of its topic skills,
  `.claude/skills/stride-ios/` since W2798 and `.claude/skills/stride-ios-*/`
  since W2803) or is one of the app's string files:
  `lib/kanban/mobile/strings/msgids.ex`, a screen's
  `lib/kanban/mobile/strings/*_msgids.ex`, `priv/gettext/mobile.pot`, a locale's
  `mobile.po` and `test/kanban/mobile/strings_test.exs`. Those add only
  `format --check-formatted` and `credo --strict` on the Elixir files among
  them (W2797). Any other file, including `strings.ex`, a doc or a web `.po`,
  runs the whole partitioned Elixir suite plus `mix format --check-formatted`,
  `credo --strict` and sobelow, about 280 seconds. So keep an iOS task inside
  `mobile/` and the string files when it can be, and when it cannot, write
  Elixir that passes credo the first time: no nested calls
  (pipe instead), and functions under credo's ABC size limit of 20 (split a
  render function into helpers early). W2787 and W2788 each lost a completion
  attempt to credo, and so did W2789: each `dpgettext_noop` call in a msgid list
  counts one toward the ABC size, so keep each list in `strings/msgids.ex` to about 15
  strings, and rerun `MIX_ENV=test mix gettext.extract --merge` and
  `mix mobile.strings` after moving one, since the `.pot` records line numbers.
  The nested-call rule covers tests too: write `stats(1, 1, nil) |> Subtitle.text()`,
  never `Subtitle.text(stats(1, 1, nil))`. When `after_doing` overruns, credo
  never runs on the task, so `after_goal` is the first to see such a call and
  stops before its push (W2801).
- `before_doing` fails on `mix hex.outdated` even when the update is "not
  possible" because another dependency caps it. igniter 0.9.0 was capped below
  0.9 by oidcc 3.9.2; the user chose an `override: true` in `mix.exs`, committed
  to main before the task branch (W2797). Ask before overriding another cap.
- `after_doing` commits with `git add -A`, so any untracked file not in
  `.gitignore` lands in the task commit. Keep scratch copies and notes in the
  session scratchpad.
- A completion the server refuses with a 422 has already run `after_doing`, so
  the task commit is made, merged into main and its branch deleted. Fix the
  payload and send it again from main; build every required field (the
  reviewer's integers, `actual_files_changed` from the commit range) before the
  first send (W2794).
- `after_doing` has an 890-second budget (the plugin's clamp, set in
  `.claude/settings.local.json`), and an overrun is a kill, not a refusal: the
  complete call goes through and the task is Done with nothing committed. On
  W2797 `mix ios.test` alone took 13 minutes on the iPhone, so the Elixir
  checks and the commit never ran, and `after_goal` refused to push the dirty
  tree. After every completion, check `git log -1` and `git status`; if the
  commit is missing, make it with the hook's own `git add -A` and commit
  command, run the skipped checks by hand, then finish `after_goal`. On W2798
  (12 minutes) `before_review` still ran after the kill: it switched to main
  with the work uncommitted and deleted the unchanged task branch, so the
  recovery commit is made on main. Run `bash test/ios_elixir_checks.sh` by hand
  before that commit. No `.hook-result-after_doing.json` is written for a
  killed run; `mobile/ios/build/ios.test.log` shows how far it got.
- Hook results are in `.stride/.hook-result-after_doing.json`. A failure that
  names a test outside `mobile/` may be a known flake: rerun that file alone with
  the hook's seed before changing anything. `inbox_channel_test.exs:315` (an
  unexpected telemetry message) and `forwarded_headers_rate_limit_test.exs:63`
  (requests across a minute boundary) have flaked.

## Generated files

- The widget extension builds the files it shares with the app from their own
  places: `project.yml` lists `Stride/Widget` and each design-system file the
  widget draws with (text styles, `ColorToken`, `DecisionKind`, `ElapsedTime`,
  `DecisionIdentifier`, `L10n.swift`) and the string, colour and image catalogs
  in `StrideWidgets`' sources. A file the widget starts to use that is not
  listed fails only the extension's build, so add it there in the same change;
  `WidgetProviderTests.bundleResources` checks the catalogs reach the
  extension (W2815).

- An API field the contract writes as `anyOf` a known enum and any string
  generates a type with `.value1` (the known case) and `.value2` (the raw
  string); there is no `KnownOrString` helper. Read it as
  `field.value1?.rawValue ?? field.value2`, so an unknown value still reaches
  the view model, which maps it to nil or a fallback (W2803).
- A `static let` holding `[[String: Any]]` in StrideKit fails Swift 6 with
  "not concurrency-safe"; make it a computed `static var`, as
  `FixtureAPI.boardCards` is (W2803).
- Never edit these by hand or in Xcode: `Stride.xcodeproj` (from `project.yml`,
  ignored, never committed), `Stride/Resources/Localizable.xcstrings`,
  `Stride/Resources/InfoPlist.xcstrings` and `Stride/DesignSystem/L10n.swift`
  (`mix mobile.strings`),
  `Stride/DesignSystem/Colors.xcassets` and `DesignTokens.swift`
  (`mix mobile.tokens`), `StrideKit/Sources/StrideKit/openapi.json`
  (`mix mobile.api`).
- The generators are Elixir modules in `lib/kanban/mobile/` (`StringCatalog`,
  `StringAccessors`, `InfoPlistCatalog`, `IosDesignSystem`, `TypeScale`,
  `SwiftContract`), on
  purpose: a generated copy has an ExUnit staleness test. Write a new generator
  the same way rather than as a Swift script, even when a task names a script.
- A mix task test that calls a generator must pass a `root:` in a tmp dir, or it
  writes into the repository (W2787). When a mix task gains an output, every
  test that calls its `generate/1` with explicit paths needs the new path too,
  or that test writes the real file (W2798's `:info_plist`).
- The app's text sizes live in `lib/kanban/mobile/type_scale.ex` and reach
  Swift through `tokens.json`; never write a type size as a Swift literal.
- In the generated client a schema property named `class` is `_class` (a
  diff span's `span._class`), and an `anyOf` of an enum and a string reads as
  `x.value1?.rawValue ?? x.value2`. DerivedData's `Types.swift` can be stale
  after a contract change; read the schema in `openapi.json` instead (W2797).

## Skill review before completion

- Before dispatching the task reviewer, and again before completing, review
  every new and changed Swift file against `swiftui-pro`, `swift-testing-pro`
  and `swift-concurrency-pro`, and fix every finding, the low ones too. The
  user asked for this after W2796's skill review found more than twenty issues
  that loading the skills while writing had not prevented (W2797).
- Apply what that review found while writing, not after:
  - A model's failure handler checks the data version as well as its request
    counter, so a failed reload never marks a newer live list offline
    (`NowModel`, `ReviewQueueModel`).
  - `TimelineView(.everyMinute)`, never `.periodic(from: .now, by:)`, which
    takes a new start date on every body pass.
  - A sheet that sends disables its Cancel button while sending, not only the
    swipe to dismiss.
  - Join two translated sentences through one catalog string with
    placeholders (`now_ready_empty_body`), never `joined(separator: " ")`:
    Japanese and Chinese put no space between sentences (W2797).
  - Pick the expanded layout with `sizeClass == .regular`, so an unknown size
    class gets the compact one.
  - A button whose action is not built yet is disabled, never enabled with an
    empty closure; the review bar waits on `ReviewModel.canDecide` (W2797).
  - One type per file, and a view two features share goes in
    `DesignSystem/Views` under a neutral name, not `Now…` (W2797).
  - Tests: `#require` for a helper's preconditions, with a `sourceLocation`
    parameter; a wait helper records an issue when it times out; a semaphore
    gate is released with `defer`; never compare a function's output with the
    same function; never index through `?? []`, which crashes the test host,
    but `try #require(x.dropFirst(n).first)`; a loop over cases becomes
    `@Test(arguments:)`; write `== false` inside `#expect`, not `!`; never
    `preconditionFailure` in an injected closure.
  - A UI assertion must be able to fail: an element off screen in a lazy list
    never `exists`, so `XCTAssertFalse(...exists)` on it proves nothing. Match
    Back by `identifier == "BackButton"`.
  - Two kinds of element with one identifier make `firstMatch` pick the wrong
    one: the diff's file notes and inline notes now have their own (W2797).
  - The second review of W2797 still found these, so check them as you write:
    - A layout decision over the data (tiles two to a row, which tiles have a
      note) is a computed property on the content value with a unit test
      (`ReviewContent.tileRows`, `failedNotes`), not a `stride` or `filter`
      in the view body.
    - A subview takes the values and closures it uses (`canDecide`,
      `approvableHere`, `approve`), never the whole view model.
    - Reuse the shared view (`DecisionIdentifier`) rather than repeating its
      text, colour and identifier in a feature's header.
    - Never name a generic parameter `Body`, which shadows `View.Body`; use
      `Content`.
    - A `ForEach` over values that can repeat (notes, rows) uses
      `Array(x.enumerated())` with `id: \.offset`.
    - A model's async reload checks its request counter after every `await`,
      the cache store too, so a page or a newer request mid-store wins; test it
      with a blocking `now` in `Cache` (`DiffModelTests.pageDuringReload`).
    - Test doubles go in `StrideTests/Support/` (`IdleConnection`), shared UI
      test steps in `StrideUITests/StubSignIn.swift` (`launchSignedIn`,
      `openFirstReview`, `tabControl`, `scroll(untilHittable:)`), never a
      private copy per suite.
    - Inside `#expect`, pass a predicate a closure, never a key path:
      `#expect(groups.allSatisfy(\.showsEmpty))` failed W2809's build with
      "call can throw, but it is not marked with 'try'". Write `try await`,
      never `await try`, which builds with a warning. `mix ios.lessons`
      checks both.
    - Format an elapsed time through `ElapsedTime.text(since:at:in:width:)`
      in `DesignSystem/Models`, which the decision cards and the Goal rows
      share, rather than a second `Duration.UnitsFormatStyle` (W2809). It
      rounds its one unit, so 90 minutes reads "2h", not "1h": pick a test's
      times away from the half (70 minutes for "1h").
    - Two overloads of one name whose argument enums share a case name make
      every call with that case ambiguous: `open(_: RouteDestination)` beside
      `open(_: NowDestination)` failed `NowCardTests` with "ambiguous use of
      'web'". Give the new one a label (`open(destination:)`) (W2813).
    - `Mutex` needs iOS 18 and the app targets iOS 17: use
      `OSAllocatedUnfairLock`, or `HeardRequests` to record requests in a
      test. `mix ios.lessons` checks it (W2813).
    - Never nest `#require` inside another `#require`: the build fails with
      "recursive expansion of macro" (inside `#expect` it compiles). Bind the
      inner value first (W2797).
    - `try #require` a range's bound before building the range from it; a
      UI test waits for an element to exist before asserting on `isEnabled`.
    - A `FixtureAPI` that gives every call the same error answer hides a
      retry or a fallback: the second ask fails the same way, so the test
      still passes. Answer only the first call with the error (count calls in
      `onSend`, then pick in `answering` and `status`) and assert the number
      of calls. In W2797 the "409 for a path the new list lacks" test passed
      with a fallback to the first file until it did this.

## Stride review rules for iOS tasks

- Stride's fix-path classifier matches only lower-case `test/` and `tests/`
  paths, so an edit in `StrideTests/`, `StrideKitTests/` or `StrideUITests/`
  counts as a code fix. A fix there alone still does not earn review round two;
  only a code-path fix, a critical finding or a security finding does.
- Never log, print or snapshot a device token, refresh token, approval key or
  signature, and never put one in a snapshot test's fixture data.
- Render server text as plain `Text` (no Markdown, no links): use
  `Text(verbatim:)` or a `String` value, never a `LocalizedStringKey` built from
  server text.
- The reviewer counts even a one-line decision in a view as business logic:
  `canOpenOnWeb: model.webTaskURL != nil` and a scroll guard on
  `model.state == .task` in `.task(id:)` both failed W2802's pitfall. Give the
  model the Bool or the target (`canOpenOnWeb`, `pendingScroll`) and test it;
  the view only reads it. A system callback in a view (`onOpenURL`) only hands
  its value to a model and acts on the answer: W2813's `RootView` switched on
  `Route(url:)` and was the review's critical finding, now
  `RouteInbox.receive(url:)`, which returns the page to open.
- Each edge case the task names needs a test that shows it on the screen, not
  only in the model: W2802's "Long descriptions" and the empty lines each
  needed a stub state (`bare`) and a UI test, and a model test alone was
  marked failed. Plan the stub states with the screen, not after review.
