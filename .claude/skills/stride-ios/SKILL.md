---
name: stride-ios
description: Use when writing, testing, reviewing or completing any change under mobile/ios/ in the Stride repository (Swift, project.yml, string catalog, asset catalogs, StrideTests, StrideUITests, StrideKit). Holds the Stride-specific iOS knowledge the swiftui-pro, swift-concurrency-pro, swift-testing-pro and swiftdata-pro skills lack - the mix tasks and hook modes, generated files, simulators, the design artboards, Xcode and iOS version quirks, and the Stride review rules for iOS tasks. Load it alongside those skills, before the first change.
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
`mobile/ios/CLAUDE.md`, not here.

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
- **Run all four test simulators in the first pass**: the iPhone and iPad on
  27.2, and both on 26.4, which stands in for CI's 26.5. W2796 ran 26.4 only
  after round 3, and it failed there.
- **Check each `behaviour_test_matrix` row against its test**: the named test
  must assert that behaviour itself. Round 3 found a test named for the
  section order that did not check it.
- **Read every new doc comment against the code** it describes; round 3 found
  one that said a row stacks "when it does not fit" while the code stacks at
  the accessibility sizes.
- **Record the break-it list in full** in the completion notes, one break per
  line with the test and `file:line` that caught it, before the first review.
- **Run credo on any Elixir you touch** right away (see Strings).
- **Plan for the claim's hour.** A medium screen with UI tests on four
  simulators takes longer; the completion still counts after the claim
  expires, but say so in the notes.

## Commands

- Build and test from the repository root with the mix tasks, always in the test
  environment: `MIX_ENV=test mix ios.test --simulator <UDID>` and
  `MIX_ENV=test mix ios.deploy --simulator <UDID>`. Without `MIX_ENV=test` the
  task compiles the `:dev` build that the user's running server reads.
  [docs/ios-mix-tasks.md](../../../docs/ios-mix-tasks.md) has the options.
  `ios.deploy` opens no Simulator window unless `--open`.
- To run some tests only, name them after the options:
  `MIX_ENV=test mix ios.test --simulator <UDID> StrideUITests/ShellUITests`.
  The task has no `--only` option (W2790).
- Pass a full UDID, never a name: a name can pick a simulator the user has not
  approved (see Simulators).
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
  under `mobile/` (or is `ios.yml` or this skill, `.claude/skills/stride-ios/`,
  since W2798) or is one of the app's string files:
  `lib/kanban/mobile/strings/msgids.ex`, `priv/gettext/mobile.pot`, a locale's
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

## Strings

- Xcode's generated symbol for a catalog string is internal, so the test targets
  reach it through `@testable import Stride`.
- Xcode names no positional argument (`.targetRiskSlip(_:_:)`), so call the
  labelled accessor in `L10n.swift` for any string with arguments.
- The shared locale `zh` is `zh-Hans` in the catalog and in `.lproj` names.
- Keep each locale's form of address: German uses the formal "Sie" ("Ihre"), French "vous", Spanish "tú" and Portuguese "você" forms. W2794 and W2796 let five German strings slip into "du"; the W2797 iPad pass in German caught a sixth and fixed all six. Grep a new `mobile.po` entry for `du|dein|dich` (German) or `tu|ton` (French) before you commit it.
- Status values arrive as API enums; map each to its `mobile` string in a view
  model.
- To add a string: add `dpgettext_noop("mobile", key, text)` (or
  `dpngettext_noop` for a count) to `Kanban.Mobile.Strings.Msgids.msgids/0` in
  `lib/kanban/mobile/strings/msgids.ex` (the review, diff and approval
  strings are in `Kanban.Mobile.Strings.ReviewMsgids`, split out in W2802 to
  keep `msgids.ex` under 400 lines; split again by screen when a file nears
  that), run `MIX_ENV=test mix gettext.extract --merge`,
  translate it in all seven `priv/gettext/<locale>/LC_MESSAGES/mobile.po` files
  with no fuzzy flag, run `MIX_ENV=test mix mobile.strings`, and commit all of it.
- `gettext.extract --merge` fuzzy-matches a new msgid to an unrelated old
  translation (W2796's "%{count} lines added" took another string's text).
  Replace each new block's msgstr and delete its `#, fuzzy` line in all seven
  files, then check no fuzzy flag is left.
- `test/kanban/mobile/strings_test.exs` pins the number of strings and plurals
  and the count of keys shared with the web domain. A key the web lacks goes in
  its `@app_only` list; bump the counts in the same change.
- A key whose msgid the web's `default` domain also has must read exactly as the
  web's translation in every locale, so copy those (grep `priv/gettext/<locale>/
  LC_MESSAGES/default.po`) instead of translating afresh. A new msgctxt whose
  msgid another mobile key already has comes out of `gettext.extract --merge`
  fuzzy with the old text; set its msgstr and drop the flag (W2790).
- The brand name "Stride" is the `sign_in_title` key; use `Text(.signInTitle)`
  rather than a verbatim string (W2790).
- The msgid lists moved out of `strings.ex` into `strings/msgids.ex` when
  `strings.ex` passed 600 lines; `Strings.msgids/0` delegates there, and the
  generated `L10n.swift` header names the new file (W2794).
- Editing `lib/kanban/mobile/strings/msgids.ex` runs credo on it in
  `after_doing` but not the whole suite (see Hook modes). Run
  `MIX_ENV=test mix credo --strict lib/kanban/mobile/strings/msgids.ex` as soon
  as you add strings: W2796's review, not the hook, found its new helpers over
  the ABC limit. Add a string to an existing `*_msgids` helper, or add a new helper to the
  list `msgids/0` passes to `Enum.concat/1`; a chain of `++` there went over
  credo's ABC size limit at eleven helpers (W2793).
- List server values, or a reading built of parts, with
  `.formatted(.list(type: .and, width: .narrow).locale(locale))`: "a, b, c" in
  English, 、 in Japanese and Chinese, "und" in German. `ListFormatStyle.ListType`
  has only `.and` and `.or` (there is no `.unit`), and `joined(separator: ", ")`
  reads wrongly in four of the seven locales (W2797).
- Format a count with its locale too: `n.formatted(.number.sign(strategy: .always()).locale(locale))`
  for "+3", and U+2212 before `n.formatted(.number.locale(locale))` for "−2",
  never `"+\(n)"` (W2797).

## Design

- The design is the Stride Mobile 1.0 artifact. A session's copy of its files may
  be cached under the scratchpad (`artifact-files/092b31aa-.../project/`);
  otherwise read it with the Artifact tool. `stride-mobile.css` holds the
  component specs, and the artboards (Main, Review, TabletReview, Targets,
  Agents and others) show each screen. The cached copy can lack artboards: list
  the live files with the Artifact tool (`action: "list"`, `scope: "files"`)
  before deciding one is missing. `project/Diff.dc.html` is published, though
  an older note here said it was not (W2797).
- To add an artboard: write `project/<Name>.dc.html` (copy a sibling's
  `<helmet>` fonts, its top bar and its `data-props` tweaks), add a `boards`
  entry with x, y, w 390, h 844 and a radius (48 iOS, 36 Android) plus its
  path in `order` in `canvas.json`, and an orange sticky note "... as built
  (Wnnnn)" beside it. The Android row's files are wrappers of a few lines
  (`<dc-import name="Board" platform="android" ...>`), so an Android board is
  a copy of one with the name changed. Publish with the artifact's `url`,
  `root` set to the folder that holds `project/`, `file_path` set to
  `canvas.json` and the new files in `files` (W2802: `Task` and `AndroidTask`).
- **Keep the design artifact current.** The artifact must always show the app
  as built plus what is still planned. When a task builds a screen or component
  differently from its artboard (layout, placement, a control, a state the
  design lacks), update the artifact's files in the same task and republish it
  to the same URL, reading the live version first; leave unbuilt parts as
  designed. Name the changed artboards in the completion notes (user request,
  W2790).
- `FlowLayout` aligns its items by their tops, so a small item beside a
  taller one (the priority dot beside the identifier) sits high. Wrap the pair
  in an `HStack` inside the flow so the dot centres on the identifier, as the
  task and review headers do (W2802).
- Map a CSS token to Swift through the generated catalog: `--ink-2` is
  `Color(.ink2)`, `--st-done-soft` is `Color(.stDoneSoft)`, and a CSS type
  style is `.textStyle(.body)`. Radii come from `DesignTokens.swift`.
- Component facts from `stride-mobile.css`, for the shared views:
  - `.verdict`: 18 high, mono 10.5, upper case, with a dot. Pass is
    `st-done-soft` on `st-done`, fail is `st-blocked-soft` on `st-blocked`.
  - `.pill`: 20 high, 11.5 at weight 600, soft background with the status ink.
  - `.bar`: 8 high, segments 3 apart with radius 2, done, review and doing
    colours, empty segments `surface-sunken` with a `line-2` border. Its label
    reads like "4 done, 1 in review, 2 in doing, 2 to do" or "6 of 6 done".
  - `.av`: 36 square with radius 8, a circle for a person; agent colours claude
    oklch(72% .15 47), codex (70% .13 277), cursor (72% .12 240), aider
    (72% .12 155), person (76% .08 240); small 22, extra small 28.
  - `.code` and `.ln`: mono 12 on a 20 line, a 34-wide line-number column in
    `ink-4`, added lines `st-done-soft`, removed lines `st-blocked-soft`. Token
    colours: keyword `st-review`, function `st-ready`, string `st-done`,
    attribute `stride-orange-ink`.
  - `.notice` (the offline banner, the large-change notice) is `st-doing-soft`
    with 14-point text (`.subheadline`) in `ink` and only its icon in
    `st-doing`; a title in it is weight 600. W2801 first drew the whole
    notice in `st-doing`, which the review caught against the artboard.
  - `.dcard` (decision card): padding 14, radius 14, `line` border, small
    shadow; kind dot, "holds up N" pill, identifier, priority dot labelled like
    "Critical priority", title 16 at weight 500, small agent avatar, verdicts.
- The design's `.toast` puts its Next action in `stride-orange` on `ink`,
  which falls to about 2.6:1 on the dark theme's light ink. The app and the
  artboard use `surface`, semibold and underlined, and
  `SharedViewAccessibilityTests` holds `surface` on `ink` to 4.5:1 (W2799).
- A notice two screens show lives in `DesignSystem/Views/NoticeView.swift`;
  Now's `NowNoticeView` wraps it, and Review's approve problem uses it (W2799).
- The tokens have no diff or syntax colours: the web's `--stride-diff-*`
  colours are dark-only and left out of the generated set
  (`mobile/shared/tokens/README.md`). Map diff lines and highlighted spans onto
  status tokens as above, and check their contrast in both themes.
- The API's verdict status is `passed | failed | not_assessed | null`, so a
  verdict pill needs a not-assessed state even where the design shows two.
- The shared views (W2789) are in `Stride/DesignSystem/Views`, their content
  types in `Stride/DesignSystem/Models` and their samples in
  `Stride/Debug/SharedViewSamples.swift`. Reuse them on a screen rather than
  drawing a pill or a card again. Every colour they use is a `ColorToken`
  case; `SharedViewAccessibilityTests` checks each text ink on its background
  at 4.5:1, so a new ink or background goes in its `textPairs` too.
- Deliberate departures from the artboards, all for contrast in dark mode:
  avatar initials use each family's soft and ink pair instead of a solid fill
  (`stride-orange`, `stride-violet`, `label-blue`, `label-green`,
  `label-gray`), and diff line numbers use `ink-3` (or the status ink), not
  `ink-4`. The progress bar adds a `st-blocked` segment the design lacks.
- There is no caption text style; the pill's 11.5 points is `.footnote` made
  semibold.
- A `LocalizedStringResource` resolves in its own `locale`, the device's
  unless set. So that a German preview or test reads German, the views read
  `@Environment(\.locale)` and resolve each string in it with
  `resource.resolved(in: locale)` (`LocalizedStringResource+Locale.swift`), or
  set `resource.locale` as `SignInPoint` does.
- `IosLarge.dc.html` and `AndroidLarge.dc.html` only import `Review.dc.html` at
  its `large` step, so the large-change notice and button are drawn, and
  edited, in `Review.dc.html` for both platforms. Keep its file rows summing to
  the fixture's `changed_lines` (W2801: they summed to 700 against 652). The
  same goes for a fixture variant that changes `size`: give it file rows that
  agree, or the stub screen shows a 14-file notice over a 3-file list (W2801's
  `FixtureAPI.largeReview`).
- The Sign in and Update required screens still use system colours and fonts;
  move a screen to the tokens when a task next changes it.

## Approval key

- The key is made at sign-in (W2786) and its public half (65-byte X9.63 point,
  unpadded base64url, 87 characters) goes only with the token exchange's
  `approval_public_key`; `PUT /api/me/devices/current` takes no key. So a new
  key always means a new sign-in, which `ApprovalSigner` asks for through
  `ApprovalKeyRegistering` (W2798).
- The signing string is `Kanban.Reviews.ApprovalSignature`'s five lines
  (`stride-approval-v1`, nonce, task id, `review_requested_at` verbatim or empty,
  `approve`), with no trailing line feed. The signature is CryptoKit's
  `derRepresentation` in unpadded base64url; the server refuses the raw r and s.
  `test/kanban/reviews/approval_test.exs` and the OpenAPI challenge description
  have strings to test against; no fixed key and signature vector exists, so
  verify with the public key instead.
- With `.biometryCurrentSet` `.or` `.devicePasscode` the passcode branch may keep
  the key working after a new face is enrolled, so the signer compares the
  enrolment hash stored with the key (`BiometryState`) before it asks. Treat an
  unknown state (lockout, Face ID off for the app) as no change.
- StrideKit has no strings of its own: user-visible text such as the Face ID
  reason ("Approve W2701") is passed in from the app.
- Face ID needs `NSFaceIDUsageDescription` in the app's Info.plist, or iOS
  refuses it to the app: the enrolment then reads as unknown and approvals fall
  back to the passcode, which no simulator test can show. It is the `mobile`
  string `info_plist_face_id_usage`, translated through `InfoPlist.xcstrings`,
  with its English value in `project.yml` (W2798's review found it missing).
  To test that the Info.plist has a key, read `Bundle.main.infoDictionary`, never
  `object(forInfoDictionaryKey:)`: the latter answers from `InfoPlist.strings`
  even when the built Info.plist lacks the key, so its test passed with the key
  removed (W2798's break-it). After a `project.yml` break, check the built
  `Stride.app/Info.plist` with `PlistBuddy` to see that the break took.
- One approval asks for at most one new sign-in: a key the signer has just made
  that the enclave refuses is an error, not a reason to sign in again (W2798).
- Map an error from opening the Secure Enclave key or signing with it through
  `ApprovalUnlockError(keyError:)`, not `try?`: the enclave can show its own
  passcode sheet, and closing it is a cancel, not an unusable key (W2798).
  That cancel can arrive as a CryptoTokenKit `TKError(.canceledByUser)` rather
  than an `LAError`, and `LAError.invalidContext` there is a failed unlock, not
  a bad key; only other errors replace the key. Confirm the real error type on a
  device when the approval flow is first tried there (W2798 round 2).
- Break-it records go with every test a fix adds or changes, not only the
  first round's, and each break is in product code: a break in a test helper
  (such as `Data+Base64URLDecoding.swift`) does not show the test catches
  anything (W2798 round 2).
- A Secure Enclave or `LAContext` path cannot run in a unit test: put it behind
  a small protocol (`ApprovalKeyUnlocking`) with an actor fake, and test the
  `LAError` mapping and the enrolment rules as pure functions.
- The approve body must carry the `review_requested_at` key, but the generated
  encoder drops a nil `Date`, so a review without the stamp gets a 400. Every
  task entering Review is stamped (`positioning.ex`), so W2799 left it as a
  known gap; fix it in the contract (a nullable string) if it ever bites.
- Resend an approval only when the request never reached the server:
  `CallFailure.isTransport(error)` unwraps a `ClientError` to its `URLError`.
  Send the same key and the same body once, then fail; a new tap starts from a
  new challenge (W2799).
- A new key's sign-in for an approval runs through `SignInKeyRegistrar`, which
  shares `OAuthSignIn.run` with the Sign in screen; a cancel is `false`, not an
  error, and the stub web authenticator's `deny` is a cancel too (W2799).
- `-StrideStubApproval match|nomatch|passcode` stands in for Face ID in a
  debug build; a stub sign-in defaults to `match`, so a UI test that needs a
  live Approve needs no extra argument. `passcode` throws `passcodeNotSet`, the
  one way a UI test can show the approve problem notice. A stub must do what
  the real signer does before its answer: `nomatch` fetches the challenge
  first, as `ApprovalSigner` does before Face ID, or a test pins the stub's
  behaviour instead of the app's (W2799).
- Test what a request carries, not only that it was sent: the fixtures accept
  any body, so a dropped `review_fingerprint` passed every test until
  `ApproveFlowTests.requestBodies` decoded the bodies. `FixtureAPI`'s
  `onRequest` hears each body before an offline failure, so a resend can be
  compared byte for byte. Compare a nonce or signature into a `Bool` before
  `#expect`, so a failure never prints it (W2799).
- Check a count with `try #require` before indexing the array it counts.
  `#expect(keys.count == 2)` then `keys[1]` passes on the real code, but a
  break that sends once crashes the test host with "Index out of range"; the
  run restarts, skips the rest of the suite and prints a passing total for
  what is left (W2799).
- Once approved, the review screen asks nothing more (a refresh or reconnect
  would turn the toast into "gone") and `Cache.forget` drops its cached copy,
  so it never reopens offline as still waiting (W2799).
- Stopping new loads is not enough after a decision: a load already on its
  way lands afterwards, and a 404 then hides the toast or a 200 caches the
  review again. Move the shown-request number past it (`shownRequest =
  requests`) when the decision lands. To test such a race deterministically,
  hold the request with `FixtureAPI`'s async `hold` until the decision is
  done, as `ApproveFlowTests.loadOnItsWay` does, never with a sleep (W2799).

## Simulators

- Look at the app with the simulators installed in Xcode, through
  `xcrun simctl`, not the Claude app's simulator tool; the user asked for this
  on 2026-11-28. Set the state with launch arguments (`simctl launch <UDID>
  com.stridelikeaboss.app -StrideStubSignIn allow -StrideStubOpenTask bare`,
  `-AppleLanguages "(de)"`, `-UIPreferredContentSizeCategoryName
  UICTContentSizeCategoryAccessibilityXXXL`) and `simctl ui <UDID> appearance
  dark`, then `simctl io <UDID> screenshot <file>` and read the image. simctl
  cannot tap, so a step that needs a tap is a UI test or a stub argument.
  `-StrideStubSignIn allow` still waits for a tap on Sign in, so a simctl
  look stops there until a stub signs in on launch (W2802).
- Each device the Claude app's simulator tool uses for the first time shows the
  user a consent prompt, which blocks them when they are away. Use only these
  approved devices for screenshots and taps, and reuse them for test runs:
  - iPhone 17, iOS 27.2: `87188572-876A-4E60-8006-88D450B95063` (the user's
    live panel; leave it in English at the normal text size when done)
  - iPad (A16), iOS 27.2: `D3ADE155-857E-4F58-9421-084941FD2180`
  - iPhone 18 Pro, iOS 27.2: `6181ED90-41ED-4B18-B15F-2BDCE941B603`
  - iPhone Duo, iOS 27.2: `36216F0B-E373-43FB-AD2D-7B865897C011`
  - iPhone 17, iOS 26.4 (CI repro): `65FEB951-BC19-4DB3-B21F-694E01C50091`
  - iPad (A16), iOS 26.4: `DAA6D668-0204-4934-BA97-63084A1DD624`
  - iPhone 15, iOS 17.5 (the app's minimum; for test runs, and the simulator tool
    asks the user once before its first screenshot): `BCAC81DE-3D1B-4AF3-AE84-0A4EFE02192B`
  - iPhone 16, iOS 18.6 (the same): `D3A49076-FA01-4039-B8AB-7C67EA1B077C`
- Plain `xcodebuild` needs no consent, so `mix ios.test` runs on any simulator;
  only the simulator tool needs an approved one. Never work around the prompt.
- Boot a simulator with `xcrun simctl bootstatus <UDID> -b` before a run. A run
  that hangs with "Invalid connectionUUID" is a CoreSimulator boot hang, not a
  prompt.
- Keep the test simulators booted between suites (the user asked on
  2026-11-28): booting costs about half a minute per device per run, and
  `simctl bootstatus <UDID> -b` returns at once on a booted one. Run tests on
  one device at a time even with several booted. Leave them booted after a
  task too, and keep `simctl shutdown` out of every script, break-it and
  diagnostic scripts included: W2802's break-it script shut the iPad down
  after `fast.sh` had stopped doing so. Shut one down only when the Mac is
  short of memory.
- A task's verification step may name an iPhone 16; use the approved iPhone 17
  and iPad (A16) instead and say so in the completion notes.
- Test and look at every changed screen on the iPad as well as the iPhone:
  upright and on its side, light and dark, the largest text size, German, and a
  narrow split view where the screen allows. German at the largest size can fit
  an iPad without scrolling, so check scrolling on a phone.
- At the largest text in German, Sign in sits below the fold on an iPhone;
  scroll a little before tapping Anmelden. The first tap after a fresh launch
  can land before the screen takes touches, so check it took (W2802).
- To open a screen no other screen links to yet in a UI test, add a debug-only
  stub argument (`-StrideStubOpenTask top|comments|archived|bare|gone`) that sets
  `AppRouter.launchRoute`, which the router pushes once the shell first shows.
  Never push it in `atLaunch`: `follow(.signIn)` clears every path, so a route
  pushed at launch is gone before the user signs in (W2802).

## Gestures

- A SwiftUI `DragGesture` inside a `ScrollView`, even as `.simultaneousGesture`,
  stops a fast vertical flick that starts on it from scrolling on iOS 18 and
  later, while a slow drag still scrolls, so slow manual checks and XCUI's
  `.fast` drag both miss it. Page sideways with a `UIGestureRecognizerRepresentable`
  `UIPanGestureRecognizer` instead, whose delegate's `gestureRecognizerShouldBegin`
  passes only a mostly sideways velocity, as `DiffPagingSwipe` does; it needs
  no other delegate method (W2797).
- Never return true from `shouldRecognizeSimultaneouslyWith` for every
  recognizer: iOS 26 and 27's swipe back from anywhere on a pushed screen then
  takes the right swipe too and leaves the screen. A `UISwipeGestureRecognizer`
  representable never paged under XCUI's `swipeLeft()` at all. Break-check each
  delegate method you add: W2797's two extra ones turned out to do nothing.
- To test a flick, drag with `press(forDuration: 0, thenDragTo:, withVelocity:
  XCUIGestureVelocity(5000), thenHoldForDuration: 0)` and check how far a
  header moved: the broken gesture moved it 0 points, the fix about 2,000
  (`DiffUITests.testAFastFlickOnTheCodeScrolls`, W2797).
- SwiftUI makes a representable's recognizer lazily, on the first touch and
  again after the content changes. To see what one does, `NSLog` from it in a
  scratch copy and read `xcrun simctl spawn <UDID> log show --last 2m --style
  compact --predicate 'process == "Stride" AND eventMessage CONTAINS "TAG"'`;
  the xcodebuild log holds the test runner's output, not the app's (W2797).

## Snapshot tests

- There is no snapshot library and no stored reference image. "Snapshot test"
  here means `Drawing` (`StrideTests/Support/Drawing.swift`): it hosts a view in
  a `UIWindow` at a given appearance, text size and size, draws it to a bitmap,
  and the test asserts on the pixels (`corner`, `darkest`, `lightest`,
  `drawnRows`, `drawnWidth`). Do not add a snapshot package for a task that says
  "snapshot"; extend `Drawing`.
- `drawnRows` and `drawnWidth` compare against the top-left pixel, so they only
  measure a view that does not paint the whole window. `firstDrawnRow` and
  `lastDrawnRow` find a view's top and bottom; before W2797's flip (below)
  `lastDrawnRow` found its top, which is why it once seemed to land near the
  bottom of a 1600-high window for any view.
- A `CGContext` bitmap has its origin at the bottom left, so `Drawing` flips it
  before `drawHierarchy`; until W2797 it did not, and row 0 was the bottom of
  the window. The window keeps its safe area, so a view starts under the
  status bar's inset, which differs between models: give a part that a test
  samples at fixed points `.ignoresSafeArea()`, as `SnapshotTests.reviewPart`
  does. `inkBands` counts none when its point matches the corner, so a point
  that misses the shape fails instead of counting the whole column.
- `inkBands(x:y:)` counts the bands of ink inside a filled shape, such as a
  verdict tile, from a point on its fill: one band when the mark and the name
  sit side by side, two when they stack. Use it to test a layout that must
  stack at the accessibility sizes; the accessibility audit does not report
  a word broken mid-line (W2796).
- `darkest(in:)` reads one band of rows, such as a button's line, to tell
  enabled ink from disabled; a view's top line starts at `firstDrawnRow`
  (`replyCancelWaitsWhileSending`, W2797).
- `Drawing` takes no locale; wrap the view in
  `.environment(\.locale, Locale(identifier: "de"))`, as the previews do.
- CI runs the drawing suites `SnapshotTests` and `SharedViewSnapshotTests`
  (W2789) on both iPhone and iPad: `ios.yml` skips them in its unit step and
  runs them alone in its Snapshot step. A new drawing suite under another name
  runs on the iPhone only unless `ios.yml` gets matching skip and only-testing
  lines, so put drawing tests in one of those suites or update the workflow and
  the "Keep the names CI uses" bullet of `mobile/ios/CLAUDE.md`.
- A view smaller than the window is centred in it, and a view taller than the
  window is cut off. To draw a component, pad it, give it a width, top-align it
  with `.frame(maxHeight: .infinity, alignment: .top)` and pass a tall
  `height:` (`SharedViewSnapshotTests` uses 2700; `drawHierarchy` draws nothing past about 8192 pixels, 2730 points at 3x);
  `lastDrawnRow` tells whether it reached the bottom. A card's shadow reaches
  5 points past its edge, so allow for it in a `drawnWidth` check. German's
  short time is "0:00", not "00:00": match times loosely.
- The drawing tests cannot see an ellipsis. To look at views, a temporary
  test (deleted before the task commit) can draw them with
  `UIGraphicsImageRenderer` into a PNG in the session scratchpad, which the
  simulator writes to directly; W2789 found a truncated agent name that way. A
  `Text` beside an image in an `HStack` truncates at the largest sizes unless it
  has `.fixedSize(horizontal: false, vertical: true)`.
- To prove text wraps rather than truncating, draw it at two widths and expect
  more drawn rows in the narrow one.
- `FixtureAPI(isOffline:)` takes a `@Sendable` closure read on every request,
  so a test can take the device offline part way through, with an
  `OSAllocatedUnfairLock<Bool>` as the switch; `unreachable:` fails chosen
  operations from the start (W2790).
- A UI test audits dark mode by setting `XCUIDevice.shared.appearance = .dark`
  and putting the old value back in `addTeardownBlock`, since the simulator
  keeps it after the test (W2790).
- The test bundle carries `mobile/shared/strings` and `mobile/shared/tokens`
  but not the fixtures; `FixtureAPI` reads `mobile/shared/fixtures` through
  `#filePath` and exists only in debug builds.
- To edit a fixture for one test, `StrideTests/Support/DecisionFixtures.swift`
  reads it through `FixtureAPI.fixture(named:)` (internal, so `@testable import
  StrideKit`), changes the JSON object and decodes it through the client, so the
  test reads exactly what the app would (W2793).
- To hold an answer while something else lands, block `FixtureAPI(isOffline:)`'s
  closure on a `DispatchSemaphore` and signal it once the other event has shown;
  the closure runs off the main actor, so the test's main-actor waits still run
  (`NowModelTests.liveDuringReloadKept`, W2793).
- `FixtureAPI(answering:)` picks a body at send time from the operation id;
  nil falls through to `replacing:` and then the fixture. Use it when one test
  needs different answers from the same operation, such as a queue before and
  after a review is decided elsewhere (`ReviewQueueModelTests`, W2795).
- `FixtureAPI(status:)` picks a status per call from the operation id and is
  read before `statuses:`, so a test can answer 409 once and the fixture
  after it (`DiffModelTests.filesChanged`, W2797).
- The fixtures hold one file diff, `lib/example/greeting.ex`, and answer it
  for every index, so a diff test reads the position from the target and the
  content from the fixture (W2797).
- `DecisionFixtures.reviewsData(editingItems:)` edits `listMyReviews`, whose
  `data` is a bare array, as `data(editingItems:)` edits `listMyDecisions`'
  `data.items` (W2795).
- A new lazy list of cards joins `lazyLists` in `AccessibilityAudit.swift`, and
  its rows reuse the `card-identifier` and `card-age` identifiers, so the
  existing audit filters (`isUnderBarsContrast`, `isOnLazyCard`,
  `isOnCardMonoText`) cover it with no new filter (the Review queue, W2795).

- To prove a repeated state was not delivered, count deliveries in the type
  under test (`LiveChannel.deliveries(of:)`) rather than waiting a while and
  checking nothing arrived, which only passes slowly (W2797).

## Test side effects

- `AuthStoreKeychainTests` removes the app's install marker, which signs the
  simulator's app out.
- `UpdateRequiredUITests` taps the App Store link; a simulator has no App Store,
  so Safari stays open with "address is invalid". Close it and relaunch the app
  if the user's panel shows it.
- `LargeChangeUITests` opens the web review in Safari. It waits for
  `XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")` to run in the
  foreground and terminates it in a teardown block, so no Safari is left over
  the app (W2801).

## Versions

- CI (`.github/workflows/ios.yml`) pins Xcode 26.6 and iOS 26.5; this Mac has
  Xcode 27.2 and runtimes 27.2, 26.4, 18.6 and 17.5. Say in the completion
  notes that CI's Xcode was not run locally. Run the iOS 26.4 simulators when
  a change touches UI tests or accessibility, and the iOS 17.5 and 18.6
  iPhones when it adds an `#available` branch or an API newer than iOS 17.
- Xcode 26.6 (CI) and Xcode 27.2 (here) disagree on name lookup inside the
  `#require` and `#expect` macros: a local that shares its name with a
  function the expression calls resolves to the local, which Xcode 26.6
  refuses and Xcode 27.2 accepts, so CI failed to build `ApprovalSignerTests`
  twice though every local run passed. Never name a test's local after a
  function or helper the same test calls (W2802).
- In a `@MainActor` test suite a `static let` is main-actor isolated, so a
  `@Sendable` closure such as `FixtureAPI(answering:status:)` cannot read it;
  mark the constant `nonisolated` (W2802).
- Xcode 27.2's `xcodebuild -downloadPlatform iOS -buildVersion 17.5` answers
  "not available for download", but Settings › Components lists iOS 17 and 18
  runtimes and installs them. The newest iPhone an iOS 17.5 runtime takes is
  the iPhone 15.
- The first runs on iOS 17.5 and 18.6 (W2797) failed four tests from earlier
  tasks, each a real difference from iOS 26 and 27, now fixed:
  - A pushed screen's back button is `BackButton` only from iOS 26; on 17 and
    18 it has no identifier and the label "Back". Match either.
  - iOS 18's audit fails a `NavigationLink` row whose content is its own
    `.accessibilityElement(children: .contain)` with an identifier and no
    label ("Element has no description"). Give a linked card no container of
    its own; the link reads its parts as one button.
  - The iOS 17 and 18 audit reports medium-weight Geist text as clipped when
    it is whole ("Prüfungen" in the Now filter, German, largest text). Regular
    weight passes; stacking, lifting the line limit and the scale factor, and
    passing the weight in the font did not. The variable font is the likely
    cause. It is filtered before iOS 26 only (`isNowFilterLabelClippedBeforeIOS26`).
  - `Drawing` drew upside down (see Snapshot tests), so a point the verdict
    tile test meant to sample on the tile was blank background, and a 4-pixel
    corner that iOS 17.5 antialiased differently added a band.
- A UI test that ends in "Lost connection to the application" may be a crash
  inside XCTest, not the app: read the newest `Stride-*.ips` in
  `~/Library/Logs/DiagnosticReports`. On iOS 17.5 one was a segfault in
  `XCTAutomationSupport` after the system quarantined the app's logging for
  volume (W2797).
- Before auditing an element a UI test scrolled to, scroll until the window's
  frame contains the element's frame, not just until it is hittable: a
  half-visible button is hittable, and the iPad audit failed its contrast
  (W2801, after the fixture's file list grew).
- The clipped-text check reaches sections off the screen by scrolling to
  them, so the audit at the top of a long screen already covers its end. In
  the second audit at the end, skip `.textClipped` as well as `.dynamicType`:
  on the iPad on iOS 27.2 it scrolled back up a 14-file review and failed the
  summary's heading as clipped on every run, though the heading shows whole
  there (W2801). Read the issue's frame against the screen by hand before
  filtering anything.
- The iPhone 18 Pro (iOS 27.2) audits differently from the iPhone 17 on
  the same 402-by-874 screen: it failed `ReviewUITests` on main (a section
  heading just above the review's bar reported clipped, and text just above
  the Approved toast's shadow reported low contrast) while the iPhone 17
  passed. Run a task's UI tests on the 18 Pro too, and when one fails there,
  run main's copy on it before blaming the change (W2801).
- The iPad 26.4's contrast audit judges a lone `Text("•")` list bullet from a
  tight crop and fails it in `ink-3` and in `ink-2` alike, though it is hidden
  from VoiceOver inside a combined element and the 27.2 runs pass it. Draw a
  decorative marker as a shape: `TaskTextList` lays a `@ScaledMetric` `Circle`
  over a hidden "•", which keeps the first line's baseline (W2802).
- iOS 26 and 27 report a contrast failure on plain text when a
  `performAccessibilityAudit` call also resizes text, because the screen is
  still scrolling; `app.auditAccessibility()` runs the contrast check alone
  first. On an iPad the contrast audit fails a lone mono digit from a tight
  crop although its pair passes: the attempt sheet's exit code "1" is `ink` on
  `surface`, and a Now filter count is `ink-3` (`ink-2` when selected) on
  `surface-sunken`. Read the failed test's "Element Screenshot" with `xcrun
  xcresulttool export attachments` to see which text it judged, then ignore
  only that element by an identifier on its container, as `isOnNowFilterCount`
  and `isOnAttemptRowValue` do (W2794). The same goes for a semibold
  footnote status pill: the diff header's "flagged" pill (`st-blocked` on
  `st-blocked-soft`, about 7:1 in dark) failed in dark on the iOS 27.2 iPad
  and both iOS 26.4 simulators while the iOS 27.2 iPhone passed it, so a run
  on the iPhone alone, as `after_doing` does, misses it; `isOnFlaggedPill`
  ignores it by its identifier (W2797). The issue text says only "Contrast
  failed for SwiftUI.AccessibilityNode"; the element screenshot names it.
  Each failing audit here reported a single issue, so a new filter can
  uncover the next misjudged element: after adding one,
  rerun the whole suite on every simulator. In W2797 the pill's filter
  uncovered a diff line judged from its lone line number "1" on both iPads
  (`isOnDiffLineOnIPad`), and on iOS 26 the file screen's "Back to verdicts"
  and a review section's heading just above the tab bar at the largest
  text (`diff-bottom-bar` and `card-section-heading` in
  `isOnReviewContrastMisjudgedOnIOS26`). Export the attachments of a run
  you keep: `mix ios.test` reuses its derived data, and a later run removes
  the earlier result bundle. iOS 26 reports some SwiftUI `Link`s as buttons, so a UI test finds a
  link as a link or a button (commit 7975ed01).
- `performAccessibilityAudit` reaches every element of a scrolled screen by
  itself, scrolling as it goes, and leaves the screen near the top, so an audit
  after each scroll step undoes the step. At the largest text, repeating the
  full audit also ran out of time ("Audit failed to complete in time", code
  -56, even after a retry). Audit once at the top, scroll to the end, then
  audit again with `auditAccessibility(skipping: .dynamicType, ...)`.
  `app.swipeUp()` moves a largest-text screen only a few lines; drag from 75%
  to 10% of the height with `press(forDuration:thenDragTo:)` (W2796).
- To audit a screen in both appearances, set `XCUIDevice.shared.appearance`
  and launch the app fresh for each, so the audit never reads a screen still
  changing colour. iOS 26.4's contrast audit failed the review's bar buttons
  (once from a crop of the Approve button's lower edge), its header avatar and
  its `ink-2` "Flagged first" on every run, from a fresh launch too, while iOS
  27.2 passed them and their pairs reach 4.5:1; `ReviewUITests` ignores those
  three containers on iOS 26 only (a `guard #available(iOS 26, *)` and a `guard #unavailable(iOS 27)`; Swift rejects both in one statement. Until W2797 it had only the second, which also let iOS 17 and 18 skip them). CI runs the
  XCUITests on iOS 26.5, so run the 26.4 simulators before completing (W2796).
- On the iOS 26.4 iPad, `ShellUITests.testEachTabOpensWithVoiceOverLabels`
  failed contrast on the Review queue's "3 waiting" on main as well, and
  `NowUITests.testRepliesToAReleasedTask` fails now
  and then on the keyboard's prediction bar ("TUIPredictionViewCell is missing
  useful accessibility information"), a system view (W2796).
- The audit's Dynamic Type check flags text inside a `LazyVGrid` or a
  `ViewThatFits` as partly unsupported, because both drop or swap a view as the
  text grows. Use an eager `Grid` or `VStack`, or an `AnyLayout` chosen by
  `dynamicTypeSize.isAccessibilitySize` (W2796).
- The Dynamic Type pass reports "Text clipped" with the element's frame at the
  normal size, although its larger text pushed the rest of the section under a
  bottom bar. Check the containing section's frame against the bar, as
  `isUnderReviewBottomBar` does; padding the text changes nothing (W2796).
- Switching `XCUIDevice.shared.appearance` and auditing straight away gave
  "Contrast nearly passed" on the navigation title, read mid-change. Launch
  the app fresh in each appearance instead, as the bullet on auditing both
  appearances says (W2796).
- On an iPad `app.navigationBars.buttons.firstMatch` can be the sidebar
  toggle, not Back. Match the back button by `identifier == 'BackButton'` or
  its label (W2796).
- A label that is a bare path ("mobile/ios/Stride/Assets.xcassets/Logo.png")
  fails "Label not human-readable". Build a reading in the view model, such as
  "Logo.png in mobile/ios/Stride/Assets.xcassets, 3 lines added", and give the
  row that label (W2796).
- `.accessibilityElement(children: .ignore)` gives VoiceOver one element, but
  XCUI and the audit still see the children: the audit failed a diff line's
  thin "−" marker (7.3:1 in dark) from a 7-by-16-point crop.
  `.accessibilityHidden(true)` on that child did not take it out of XCUI or the
  audit, as W2793 found for a sidebar count: search this skill before trying a
  fix it may already rule out. Merge such a glyph into a neighbouring text
  instead, as `DiffLineContent.gutter(in:)` puts the marker after the line
  number, so there is no element of its own to fail (W2797).
- Each audit call stops at the first issue it fails on, so one fix can
  uncover the next: W2797's diff screen failed a marker's contrast, then a
  blank hunk gutter as clipped text, then a header count's hit area, then a
  heading half under the pinned bottom bar. Dump every issue the handler sees
  in one run (below) rather than fixing them one run at a time.
- The hit-area check holds every element on a screen with screen-wide
  `.accessibilityAction(named:)` actions (or under a gesture) to 44 points, so
  short plain texts fail: the diff header's "+3 −1" (35 by 16), "Elixir" and
  even the 163-wide path. `.isStaticText` and moving the swipe onto the code
  block did not help, and padding each text to a 44 by 20 frame only moved the
  failure to the next text. `.accessibilityRespondsToUserInteraction(false)` on
  each text that is not a control fixed them all (`DiffHeader`, `DiffNoteRow`,
  W2797).
- Anything pinned above a bar covers the text scrolled behind it too: on a
  phone the review's problem notice failed contrast on the row behind it,
  while the iPad, with the content short of the notice, passed. Wrap such a
  notice in an `.accessibilityElement(children: .contain)` with an
  identifier and add it to `pinnedBars` (`review-problem-notice`,
  `review-approved-toast`, W2799), and excuse only text behind it
  (`frame.minY < bar.frame.maxY`), or the buttons below it go unaudited.
- A `.contain` container with an identifier around a single child that is
  itself a `.contain` element with an identifier takes over the child's
  identifier: wrapping the review's notice-or-toast stack hid
  `review-approved-toast` from XCUI whenever the toast showed alone. Name
  each notice on its own view instead (W2799).
- An audit filter that tells a pinned bar's own buttons apart by whether an
  element's middle lies inside the bar also lets through a heading half under
  the bar. Test membership instead: look for the element's label among the
  bar's descendants, as `isUnderBarsContrast` does (W2797).
- An audit failure names only the kind of issue. `XCUIApplication.audit` in
  `AccessibilityAudit.swift` prints an `AUDIT-ISSUE:` line for every issue it
  does not ignore, with the element's identifier, type, frame and label, so a
  failing run says what failed; grep the log for `AUDIT-ISSUE` rather than
  running again to find it (W2800). For more, print
  `issue.element?.debugDescription`, or `app.debugDescription` before the audit,
  in a one-off run in the scratch copy (W2797).
- A navigation title that is a file name ("greeting.ex") fails "Label not
  human-readable" at the largest text. A title takes no accessibility label,
  and a principal toolbar `Text` would clip at the accessibility sizes, so
  `isFileNameTitle` ignores that one issue only on a navigation bar title that
  `diff-path`'s reading ("greeting.ex in lib/example") names (W2797).
- An iPad audit failure on a count inside a tile can name the count as its own
  node without the tile's identifier; match it by frame containment in the
  tile, as `isOnCriteriaTile` does (W2796).
- A filter that skips issues under a pinned bar also hides the bar's own
  faults. Pair it with a largest-text test that launches with
  `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`
  and audits while scrolling; it found the review bar taking half the screen
  and splitting "Approve" mid-word. At accessibility sizes put such a bar's
  buttons, stacked, at the end of the scrolled content (W2796).
- A failed audit says only "Contrast failed for SwiftUI.AccessibilityNode". To
  see which element, export the run's attachments with `xcrun xcresulttool
  export attachments --path <xcresult> --output-path <dir> --test-id
  '<Suite>/<test>()'`; the "Element Screenshot" image shows the element. Give it
  an identifier and ignore only that issue, with its measured contrast. When
  many elements fail at once, list them all in a scratch copy of the test with
  `performAccessibilityAudit(for: .contrast) { print(...); return true }`; the
  audit stops at the first failure otherwise. In W2793 every text in the cards
  failed because `.shadow` sat on the whole card; shadowing only the
  background shape fixed it (W2793).
- A scratch test's `print` does not reach the `xcodebuild` log; write the
  dumped issues to a file in the scratchpad instead, which the simulator can
  reach (W2793).
- The audit's Dynamic Type check reports as "partially unsupported": text in a
  style that follows `caption2`, which stops shrinking at 11 points (the
  `label` style now follows `caption`); and every element of a `LazyVStack`
  row that its larger text pushes off the screen, because the lazy stack lets
  go of the row. Prove the second by swapping in a `VStack` in a scratch copy.
  "Hit area is too small" fires on any small element with its own label that is
  not text; the `.isStaticText` trait fixes a dot or pill that is not a
  control (W2793).
- The contrast check measures pixels, so thin small text can fail on an iPad
  (2x) and pass on an iPhone (3x): the Now filter's 11-point mono count in
  `ink-3` on `surface-sunken` failed there though the tokens reach 5:1, and
  still failed in `ink-2` (about 9:1), because the audit judges it from a
  7-by-16-point crop. A darker ink does not fix that: ignore such an issue
  narrowly, by its frame and text, as `isOnNowFilterCount` does, or by an
  accessibility identifier, as `isOnCardMonoText` does for the cards' "D21"
  identifiers, and run the UI tests on the iPad before calling an audit fix
  done (W2793).
- The iPad (A16) shows the split view's sidebar upright and on its side, and
  iOS 27's audit fails the contrast of one sidebar row title or another from
  run to run (the Now row with its count on its side, the Review row upright),
  as iOS 26 did in dark; `isOnSidebarRow` ignores only the titles and the
  count, whose token pairs a unit test holds. An `.accessibilityHidden` text
  still shows in XCUI's tree and in audit issues. Dump the issues'
  identifiers in a scratch copy before writing an ignore, rather than
  guessing from the element screenshot (W2793).
- The simulator keeps the rotation a screenshot session left, and the home
  screen looks the same upright and upside down: open the app and take a
  screenshot to see which way up it is before a UI test run. An upside-down
  iPad fails the audits like an upright one (W2793).
- `xcodebuild build-for-testing` alone did not report the strict-concurrency
  errors in the test files that `mix ios.test` then failed on (W2793); trust
  only a full `mix ios.test` run.
- `SignInUITests.testFitsTheLargestTextInGerman` can still flake on the iPad in
  a full run with "Potentially inaccessible text"; rerun
  `StrideUITests/SignInUITests` alone before suspecting the change (W2792).
- An iPadOS sidebar `List(selection:)` sometimes fills the selected row with
  the tint and draws white text on it, and other times greys it, so the audit
  passes one run and fails the next. In dark the tint `stride-orange-ink` is
  light, and white on it is about 1.6:1. Draw the selection yourself, as the
  design's `.side a.on` does: rows as plain buttons, `stride-orange-ink` on a
  `stride-orange-soft` row background, and the `.isSelected` trait (W2790).
- To see which element an audit flagged, export the failure's attachments:
  `xcrun xcresulttool export attachments --path <xcresult> --output-path <dir>
  --test-id "ShellUITests/<test>()" --only-failures`. The xcresult path is in the
  `mix ios.test` output; the export holds the issue text and screenshots of the
  app and the element (W2790).
- Text inside a navigation-bar toolbar item does not grow with Dynamic Type, so
  the audit reports "Dynamic Type font sizes are partially unsupported" for it
  (the avatar's initials, W2790). Put such controls in the screen, as the
  design's corner row does, and hide the bar on the tab's first screen.
- A text bar button on iOS 26 and 27's glass fails the contrast audit even in
  `ink`, black on white to the eye ("Contrast failed for
  SwiftUI.AccessibilityNode"), so a sheet's Close button sits in the sheet's
  content with its title, as `ShellSheetView` does (W2790). The audit's element
  screenshot is in the xcresult: `xcrun xcresulttool export attachments
  --path <xcresult> --output-path <dir> --test-id "<Suite>/<test>()"`.
- On iOS 26 and 27 a tab bar item reports its SF Symbol name ("tray") as its
  identifier, so find a tab by its label, matching the start because Now's label
  may carry the badge (W2790).
- A `NavigationSplitView` sidebar row is a `Cell` with no label; its text is a
  child `StaticText` (with the badge as its value). Find it with
  `app.cells.staticTexts`, and a phone's tab with `app.tabBars.buttons`
  (W2790).
- In a sidebar, a list `.badge` fails the contrast audit on the selected row
  (faint as standard, white on red with `.badgeProminence(.increased)`). On a
  row that is not selected the audit also fails any count drawn in it (black on
  grey, and an ink-on-surface pill alike), and the row's own `StaticText`, whose
  frame is the whole cell; a longer settle changed nothing, and
  `.accessibilityHidden` does not keep the count out of the audit. `AppShell`
  draws an ink-on-surface pill (`sidebar-count`), gives the tab's label the
  count as its `accessibilityValue`, and `ShellUITests.ignoringSidebarIssue`
  ignores contrast only on that pill and on the `sidebar-tab` row with a
  value, selected or not: on iOS 27.2 the selected Now row fails too. On iOS
  26.4 in dark the audit also fails a plain unselected row (white on near
  black) below the selected one, though 27.2 passes it and a 2-second settle
  changed nothing, so that ignore checks `UIDevice.current.systemVersion` and
  `XCUIDevice.shared.appearance`. CI runs iOS 26, so run a new UI audit on the
  26.4 simulators in both appearances (W2790).
- While a split view's detail column shows its navigation bar, the contrast
  audit fails the sidebar's selected row even without a count. But hiding the
  detail bar always leaves no way back once the sidebar toggle hides the
  sidebar, since the toggle then lives in that bar. `AppShell` binds
  `columnVisibility` (start it at `.all`: `.automatic` starts an upright iPad
  with the sidebar hidden) and shows the detail bar (`showsDetailBar`) only
  while it is `.detailOnly` (W2790). Combining the row with `.accessibilityElement(children:
  .combine)` moved the "text clipped" report to an element without the
  identifier (W2790).
- To see what an audit issue is about, print `issue.auditType.rawValue`,
  `issue.detailedDescription` and `issue.element?.debugDescription` in the
  handler; `mix ios.test` filters prints, so read them in
  `mobile/ios/build/ios.test.log` (W2790).
- On an iPad a form sheet leaves the screen behind it dimmed and out of
  VoiceOver's reach, and the audit reports that text as "Potentially
  inaccessible text" (`.elementDetection`) with a nil element. `ShellUITests`
  ignores only that issue, only on an iPad (W2790).
- The audit's Dynamic Type pass reports a sidebar row as "Text clipped" on
  every run, though the same rows at the largest size pass. `ShellUITests`
  ignores `.textClipped` on the `sidebar-tab` identifier only (W2790).
- A tab's first screen in a split view's detail column takes only the width of
  its content, so its background is a narrow strip and its title centred: give
  the content `.frame(maxWidth: .infinity, alignment: .leading)`, as `TabRoot`
  does (W2790).
- A `SignInModel` built with `phase: .starting` and no services moves itself to
  signed out as soon as the root view's task runs; a drawing that needs the
  blank screen uses `.signedIn(.checking)` (W2790).
- A key path cannot use `Dictionary`'s `subscript(_:default:)`, so
  `$model.paths[tab, default: []]` does not compile; give the state a type with
  a plain subscript, as `TabPaths` does (W2790).

## Cache and SwiftData

- StrideKit's `Cache` (W2791) keeps JSON payloads in one generic SwiftData
  entity rather than typed models, so an API change needs no migration; a
  payload a build cannot decode reads as nil and is deleted.
  [docs/ios-cache.md](../../../docs/ios-cache.md) has the design.
- The app supports iOS 17, so `#Unique`, `#Index`, `ModelContainer.deleteAllData()`,
  `Mutex` and AsyncSequence primary associated types are out without
  `#available`; run the iOS 17.5 iPhone to check the branch that lacks them.
- `ModelContainer` is Sendable and a `ModelContext` is not: open a fresh context
  inside each synchronous actor method and never let it or a model leave. A plain
  actor is used instead of `@ModelActor`, which on iOS 17 runs on the main queue
  when made there.
- Keep `AsyncStream` tests deterministic with `.bufferingNewest(1)`: a source
  that yields several states before the reader starts delivers only the last,
  so drive each change after the reader has taken the previous one. The same
  buffer hides a missing de-duplication: a repeat reported just before a change
  is overwritten either way. Report the repeat alone while the reader waits and
  the change a moment later (W2791's break-it run caught a test that missed this).
- A docs edit is outside `mobile/`, so a task that adds `docs/ios-*.md` runs the
  whole Elixir suite in `after_doing` (see Hook modes).
- A child entry is stored only while its parent is cached: `.reviewFile`
  needs `.review(taskID:)`, or `store` throws `parentNotCached`. So a model
  that refreshes the parent (after a 409) stores it before the child, and an
  offline test loads the parent first. Storing the parent under a new
  generation drops its other generations' children (W2797).

- `ReviewContent` is declared `Hashable`, as the review's other value types
  are, so a value type added to it must be `Hashable` too, not just
  `Equatable`; the build fails on `ReviewContent` itself, not on the new type
  (W2801). No route carries it: `AppRoute`'s cases carry a task identifier
  (`task`, `goal`), a review's numeric task id (`review`), a
  `ReviewFileTarget` (`reviewFile`) or a board id and optional column
  (`board`).

## Live updates

- The socket token from `POST /api/me/socket_token` works for one connect and
  60 seconds, so `LiveChannel` builds a new SwiftPhoenixClient `Socket` for each
  connect and lets the library reconnect nothing: its own reconnect resends the
  used token and is refused with a bare 403 (W2792).
- A revoke closes the socket with a plain 1000 and no message, so a client
  cannot tell it from a drop; it shows only when the next token request fails
  as `signedOut` (W2792).
- Test an actor that runs its own loop through injected closures (token, connect,
  pause, sign-out) and a fake connection the test sends events on, then wait
  with `eventually` from `FakeLiveServer.swift`, which polls every 10 ms, rather
  than sleeping a fixed time (W2792).
- SwiftPhoenixClient's `Message.payload` for a `phx_reply` is already the
  reply's `response`, so a join refusal's reason is `payload["reason"]`, not
  `payload["response"]["reason"]`. Test the socket code through the `Socket`
  initialiser's `transport:` closure with a fake `PhoenixTransport` that answers
  through its delegate with JSON arrays, not by mocking the library (W2792).
- An actor that keeps the last state it was sent (here `LiveChannel.latest`)
  must drop it on a sign-out, or the next person's first listener gets the last
  person's data; the review flagged it as a security finding (W2792).
- `listMyDecisions`'s items carry `summary` as an object; to make a second,
  different state from the fixture change `since` with `FixtureChange.firstItem`
  (W2792).
- A screen that both fetches and follows a channel needs a version counter: a
  fetch that set out before a live list arrived must not replace it, and a
  session counter drops anything that set out before a sign-out (`NowModel`,
  W2793).

## Decisions

- An item's `details` is an `anyOf` of five shapes, and their optional fields
  let more than one shape decode the same JSON, so pick `value1` to `value5` by
  the item's `kind`, never by the first that is non-nil (W2793).
- A `hook_failed` decision is a goal's `after_goal` attempt (identifier `G…`),
  so View attempt opens the goal; `claim_expired` items may have a null agent,
  and `ready_empty` items have no task, identifier, title or `since` (W2793).
- `approve` and `request_changes` are offered on review items but never shown
  on a Now card; they belong to the review screen, behind Face ID (W2793).
- The fixture's `web_url`s must be on the configured Stride host
  (`www.stridelikeaboss.com`), or `StrideWeb.isStridePage` refuses them and the
  card has no Open on web button; `listMyReviews.json` still names
  `stride.example` (W2794).
- The web pages the app opens in the browser, `StrideWeb.review(taskID:)` and
  `StrideWeb.task(boardID:taskID:)` (`/boards/:id/tasks/:id/edit`), are paths
  the app's associated domains also claim (`KanbanWeb.AppLinksController.components/0`).
  `openURL` on a path the app claims hands the link back to the app, not
  Safari, so both carry `web=1` (`StrideWeb.onTheWeb`) and the AASA
  components start with `exclude` entries for those two paths with
  `"?": {"web": "1"}`. Keep a new web page the app opens out of the app the
  same way, with a test in `app_links_controller_test.exs`. The Simulator
  cannot prove it, since universal links need the deployed site; check it on
  a device once the server is deployed (W2802).
- A read-only task (`AppRoute.task(TaskTarget)`) carries the board id with the
  task id, because the web fallback needs both, and `opensAtComments` for a
  mention. A 404 from `GET /api/me/tasks/:id` forgets its cached copy, so it
  never reopens offline (W2802).
- A `hook_failed` card's `task_id` is its goal's id, so View attempt asks
  `getMyGoalAfterGoal` with it. The answer has no output field at all (W2794).
- To test an action's failure, give `FixtureAPI` a `statuses` entry with a
  replaced body that matches that status's schema (a 403 on a comment is
  `PlanRequired`, a 422 on a move is `MeTaskRefusal`); a status without a body
  the schema needs fails to decode and reads as a plain failure. `onSend`
  hears each operation with its request body, so a test can check what was
  sent (W2794).
- `Optional.map` takes no async closure, so collect an optional `HTTPBody`
  with `if let`, not `body.map { try await ... }` (W2794).
- `FixtureAPI` is keyed by operation id alone, so every `getMyReview` answers
  task 4812 whatever id was asked; vary the review in a test with
  `DecisionFixtures.reviewData(editing:)`, which edits the decoded JSON (W2796).
- `GET /api/me/reviews/:task_id` never answers 409; the 409 states come from
  the decision calls, so `ReviewModel.show(_:)` takes a `ReviewConflict` and
  the tests build one directly. An `edited` conflict reads as Resubmitted
  (W2796).
- A file row opens `.reviewFile(ReviewFileTarget)`, which shows `DiffView`
  and pages through the review's other files with a stored diff; a file with
  no stored diff (`index` nil) does not open (`ReviewContent.fileTarget(for:)`,
  W2797).
- Resolve a catalog string in a test with
  `LocalizedStringResource.resolved(in: Locale(identifier: "en"))`, not
  `String(localized:)`, which follows the simulator's language (W2796).
- `FixtureAPI`'s `onRequest` hears each request's headers before an offline
  or unreachable call fails, so a test can read the `Idempotency-Key` of a
  request lost on the way. The test target does not import `HTTPTypes`, so read
  a header with `headers.first { $0.name.canonicalName == "idempotency-key" }`
  in a closure whose types are inferred, and label `onRequest:` explicitly: a
  trailing closure lands on `answering` (W2799).
- To lose exactly one call, have `isOffline` read what `onRequest` recorded:
  `onRequest` runs first, so the last operation heard is the one being sent
  (W2799).
- The approve 422 is a `oneOf` with no discriminator; the generated decoder
  tries `TooLargeForPhone`, `SignatureRejected` and `ApprovalFailed` in turn,
  and each one's `error` enum keeps them apart, so a test body needs the exact
  `error` value (W2799).
- A `NavigationStack` destination that replaces the last route with another
  of the same case at the same depth (Review's Next) keeps the old view's
  identity, so its `State(initialValue:)` model and everything shown from it
  stay. Key such a destination with `.id(<route's id>)`; a unit test of the
  router's path cannot see this, only a UI test can (W2799).
- Request changes needs no approval key, so `ReviewModel` makes its
  `RequestChangesFlow` from the API alone; a test that expects it off builds
  the model with `api: nil` or a conflict, not by leaving out a signer (W2800).
- Mirror a server-side "blank" rule on the client by Unicode properties, not
  by `trimmingCharacters`: the server's `[\s\p{Z}\p{Cc}\p{Cf}\p{M}]` is
  `isWhitespace` plus the space, line and paragraph separator, control, format
  and mark general categories, so a zero-width space, a lone combining accent
  or a BOM keeps Send off, as the server would refuse it (W2800).
- A pitfalls verdict has no tile, but its note is still a finding the
  Request changes sheet offers, so `ReviewContent` keeps every failed verdict's
  note in `findings`, while `tiles` keeps only the four (W2800).
- Present a sheet that a model owns with `.sheet(item: $model.changesSheet)`
  on the `@State` model, the sheet's model `Identifiable` through a stored
  `UUID`; the Cancel button's `dismiss()` sets the item to nil, and the model
  closes it on success by setting it to nil itself (W2800).
- `HeardRequests` and `RequestGate` in `StrideTests/Support` replace the
  copies a decision test once kept private; give a new decision's tests a
  file-private extension for its own operation's keys rather than copying
  them again (W2800).
- A `JSONSerialization` body built in a test crashes on a Swift `Optional`
  boxed as `Any`; write a verdict's note as a `String`, or `NSNull()` for null
  (W2800).
- A weak-self closure that returns an optional must not read
  `self?.f() ?? fallback`: the optional chain flattens, so f's own nil (a send
  that went through) becomes the fallback. Write `guard let self else
  { return fallback }; return await self.f()` (W2800).
- A test body for a documented error status must match the contract's schema
  for it (a 403 is `PlanRequired`): the client refuses a body it cannot
  decode, and the flow then reads the answer as failed (W2800).
- Before adding a pair to `SharedViewAccessibilityTests.textPairs`, check
  that it is not there already: ink3 and ink2 on surface are listed, and the
  diff loop pairs every highlight ink, strideOrangeInk among them, with
  surface on a context line (W2800).
- Never show a disabled control with `.opacity`: the audit fails its faded
  text (a sheet's Send at 0.4 did on the iPad). Draw it in `ink3`, as the
  design's `.btn[disabled]` does (W2800).
- `.buttonStyle(.plain)` fades a disabled label by itself, so an `ink3`
  foreground still fails the audit there (ink3 on surface is 5.49:1 in light
  and 8.16:1 in dark before the fade). Give a text button that can be off
  `NavButtonStyle` (a sheet's Cancel and Send) or `ChipButtonStyle` (a chip);
  both read `isEnabled` and draw ink3 without fading.
  `SharedViewSnapshotTests.disabledButtonsReadInInk3` pins it (W2800).
- An iPad's form sheet is 660 points high in an 1180-point screen, so at
  the largest text a sheet's lower content scrolls past its edge, and the
  audit judges it against the dimmed screen behind and fails its contrast.
  Ignore it with `isPastSheetEdge`, which applies on an iPad only, then drag
  the sheet in its side margin (a text field covering the middle scrolls on
  its own) until each later part, down to the last line, is inside the
  sheet's frame, and audit at each stop, so no row past the edge goes
  unaudited; any sheet audit on an iPad also needs `isBehindFormSheet`
  (W2800). Gate every device-specific filter to its idiom, or it hides the
  same issue on the phones, where nothing explains it.
- Never put `.lineLimit(1)` on server text a person must read, such as a
  task title: the Dynamic Type audit grows it and reports "Text clipped".
  An iPad's wider sheet hid it, and both iPhones (27.2 and 26.4) failed.
  Let it wrap with `.fixedSize(horizontal: false, vertical: true)` and stack
  it under its identifier at the accessibility sizes through `AnyLayout`
  (W2800, `RequestChangesSheet.task`).
- Two nav buttons sharing a row can break a word on an iPhone at the largest
  text even where the iPad fits them: German "Abbrechen" beside "Senden"
  split as "Abbrech / en" on the iPhone 18 Pro at AX XXXL, and the audit did
  not catch it. At the accessibility sizes give each button its own line,
  and pin it in the UI test by asserting the buttons are stacked and their
  heights match, since a broken word adds a line (W2800). Look at every
  sheet on a phone in German at the largest size, not only on the iPad.
- Fix an audit failure in the app rather than filtering it, even one that
  is older than the task, and even one in system UI the app brought up. A
  sheet that focused its field on opening brought the keyboard up, and the
  iOS 26.4 audit on an iPad failed the empty slots of its suggestion bar
  ("Element has no description", type Other, 172x49, in
  `SystemInputAssistantView`); the fix was to stop focusing the field, which
  the design never drew and which also spares VoiceOver a jump into the
  editor. The Review queue's "3 waiting" failed contrast there on main too,
  in ink-3 and still in ink-2 (11:1), while the Now header's "4 waiting on
  you · 3 tasks held up", in the same style and place, passed: the iOS 26
  iPad audit misjudges a very short run of thin glyphs. A brighter ink did
  not fix it; the Now header's longer string "3 waiting on you" did, and the
  two headers now read alike (W2800). Compare a failing text with a passing
  one in the same style before changing its colour.
- To find such a failure's element, print each unignored issue and dump
  `XCUIApplication().debugDescription` at the first one, in the scratch copy;
  an element with no identifier is found by its frame in the dump.
- The audit's failure says only "Contrast failed", with no element. To find
  it, wrap the issue handler in the scratch copy's `AccessibilityAudit.swift`
  to print each unignored issue's `element?.identifier`, label and frame,
  and run that one test there (W2800).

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

## Break-it checks

- Run deliberate breaks in a scratch copy of `mobile/` in the session scratchpad,
  with its own `xcodegen` and `xcodebuild test` and its own simulator, so the
  real tree stays readable for reviewers. Restore Elixir breaks byte for byte.
- A scratch copy keeps its derived data, and an incremental build never removes
  a deleted `.lproj`: after a break that renames a locale, `LocalizationTests`
  fails on every later break. Clean that copy's build or ignore that test there.
- Write the break-it list before the review, one break per test, and run them in
  one script (W2789's `bi89.py` pattern: a fresh copy per break, `-only-testing`
  on the changed suites, a baseline run first and a restored run last). In W2789
  it found a test whose sample never reached the clamp it claimed to check, and a
  parameterized test that only round-tripped its own raw values.
- Have the break script print the `: error:` lines when its baseline fails: in
  W2789 an `#expect(widths.reduce(0, +) + 3 * 4 == 312)` on `[CGFloat]` did not
  compile, and the last 4000 characters of the log hid why. Give such a sum a
  typed `let` first.
- A broken `AsyncStream` that never ends makes a run take minutes; use a time
  limit trait on such tests.
- To run one Swift Testing test, `-only-testing:` (and `mix ios.test`) needs
  the function name with its parentheses, `StrideTests/ApproveFlowTests/requestBodies()`
  (quoted in bash). Without them xcodebuild runs "0 tests in 1 suite" and
  reports TEST SUCCEEDED, so a break looks missed; treat a 0-test run as a
  broken filter, never as a pass. XCTest names take no parentheses, and their
  failures print as `File.swift:69: error: -[...]` with no column, so grep for
  `Test Case .* failed` too (W2799).
- Script the breaks: one entry per test with the file, the exact text, its
  replacement and the test's name copied from its `@Test("...")`, checked to
  occur once before any build. Record every test that failed, not only a match:
  in W2797 two breaks read as missed because the expected name was a guess,
  while the right tests had failed. Run each break with `-only-testing:` on its
  own suite, so a build costs seconds, and end with a run of every touched suite
  restored (W2797).
- Read a failed test's name from the log as the whole quoted string after
  `Test "`; cutting it at a word such as " with" also cuts "without" and turns a
  caught break into a false miss (W2792). Pick breaks that fail fast, such as
  yielding the wrong event, over ones that make a test wait for its time limit. A test stopped by its time limit logs `recorded an
  issue ... Time limit was exceeded` and may never print a `failed` line before
  the run ends, so a break-it parser must count that line as caught (W2791).
- Every test a task adds or changes needs its own break-it record, including a
  test changed by a review fix and a new pair in `SharedViewAccessibilityTests`;
  W2801's round-2 review sent back seven tests that had none. A status ink is
  tighter on its soft fill than on `surface` in both themes, so a token break
  that fails a new ink-on-surface pair also fails the ink-on-soft pair: say so
  in the record rather than claim the new pair alone caught it (W2801).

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
  the view only reads it.
- Each edge case the task names needs a test that shows it on the screen, not
  only in the model: W2802's "Long descriptions" and the empty lines each
  needed a stub state (`bare`) and a UI test, and a model test alone was
  marked failed. Plan the stub states with the screen, not after review.
