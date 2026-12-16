# Stride Android: skill review

Every finding the `stride-android-reviewer` agent
(`.claude/agents/stride-android-reviewer.md`) has made, kept for the next
review. The agent reads this file; read it too while writing Kotlin, so the
same finding is not made twice.

Add each new finding here in the task that fixed it: one line, with the task
id, the file and the rule, and the fix. When a finding is a line a pattern can
catch, add a rule to `lib/mix/android/lessons.ex` as well.

## Findings

W2966 (sign-in callback), fixed in the task:

- A shared "waiting" slot is cleared only for the attempt that set it
  (`cancel(attempt)` with `compareAndSet`), so a late cancel from an earlier
  press cannot end a newer one.
- A waiter that is replaced is told so (a result, not silence), so a caller
  suspended on its callback always resumes.
- An intent that may be null (no browser installed) falls back to the app's
  own screen; a callback never leaves the person with nothing on screen.
- Each route an activity can take is tested at the activity or through the one
  function it calls, not only in the model.
- A `listOf(...).forEach { assert }` over cases becomes a JUnit
  `Parameterized` class, one row per case; instrumented ones too.
- Percent-decoding encodes runs of plain text to UTF-8, never one `Char` at a
  time: each half of a surrogate pair became `?`.
- A release build refuses an `http` server outright, rather than turning it
  into an HTTPS redirect to a local host.
- Every declaration another module does not use is `internal`.
- A Gradle property that reaches `buildConfigField` is checked in the build by
  the same rules the Kotlin parser applies (host, scheme and port range), so a
  bad value fails there rather than at first injection. Parse it with the same
  parser (`java.net.URI`, imported: `java` alone names Gradle's extension in a
  build script), never a regex of its own: two regexes in a row let through
  URLs the parser refuses.
- A manifest guard test scans for every matching element (`Regex.scan`, one
  expected), matches the tag with any attributes and line breaks
  (`<intent-filter\b[^>]*android:autoVerify="true"[^>]*>`), and checks the
  element it sits in, so a second, reworded or moved filter fails it.
- A list copied into a second file (the local hosts in `ServerConfig`, the
  Gradle check and the debug cleartext domains) gets a guard test that the
  copies match; a comment saying they "cannot drift" is not one.
- A placeholder's comment ("until its first real types arrive") is updated
  when the real types land (W2966, again in W2826).
- An exported activity, a method and a constant no other module names are
  `internal` too; Kotlin compiles them public, so the manifest and Hilt still
  find them.
- A character-class assertion uses an ASCII regex (`[A-Za-z0-9_-]{43}`),
  never `isLetterOrDigit()`, which passes non-ASCII letters.
- A text search of a merged manifest looks for the attribute as Gradle writes
  it (`android:scheme="com.stridelikeaboss.app"`), never the URI form with its
  colon, which no manifest contains.
- When a task gives the app a value (the debug server URL, its redirect),
  README's development section says it too, not "will be documented".
- When a check refuses a setup the docs recommend (a LAN address for a
  physical phone), change the docs to the setup that works (`adb reverse
  tcp:4000 tcp:4000` with `http://localhost:4000`).
- Kept, not changed: a debug build pointed at the review app or production
  sends the HTTPS redirect, as the task's pitfall requires ("a debug build
  pointed at the review app or production uses HTTPS"); the callback then opens
  in the browser, which `docs/android-sign-in.md` says. The task's text wins
  over a reviewer's preference.
- `excludeFromRecents` on an activity a link can start cold hides the app's
  whole task, since that activity is the task's root; a trampoline uses
  `noHistory` and `finish()` alone.
- Hex digits in percent-decoding are ASCII only: `Character.digit` also reads
  Arabic-Indic and fullwidth digits. Test the decoder itself: `java.net.URI`
  already refuses such an escape, so a test through the callback cannot fail.
- A type stays `internal` until another module uses it, even when that forces
  a Parameterized test's constructor `internal` (still public on the JVM).
- Every intent an exported activity can receive is tested, an intent with no
  data included; a `savedInstanceState` branch in an activity that finishes in
  `onCreate` never runs and is removed.
- An ExUnit `for` over cases inside one test becomes a module-level `for`
  around `test`, one named test per value.

W2838 (Review queue), fixed in the task:

- A tablet column draws its own row (the board's `.rq`), never the phone's
  card stretched: build the row as a `core:designsystem` component from the
  board's rule, with no gap or side padding between rows.
- A pane header whose title and count share a line is a `FlowRow`, so the
  count moves under the title at 200% German instead of breaking the title
  mid-word.
- A pill the board draws as one summary ("all passed") comes from a property
  of the content model with its own test, never an `if` in the composable.
- A `CacheKey` or other declaration widened for a test goes back to
  `internal` once no other module names it.
- A repository's statuses are tested through `ApiClient.create` and
  MockWebServer, one test for every status the contract lists for the call
  (400, 401 refused, 403 `plan_required`, 403 forbidden, 406, 426, 429, empty
  200), not only the ones the screen words differently.
- A style the board draws at another size (`.chip` 11.5 px) gets that size in
  `AndroidRoles`, never the nearest slot's.
- A border-box rule's border sits outside its padding: pad by the board's
  padding plus the 1 dp line (`.chip`, `.rq`'s bottom line).

## What the iOS reviews found that Kotlin can repeat

The iOS skill reviews (`.claude/skills/stride-ios/references/skill-review.md`)
found these, and each has a Kotlin form. The agent checks them:

- A view model's failure handler checks the data version as well as its
  request counter, so a failed reload never marks a newer list offline.
- A sheet or dialog that sends disables its Cancel action while sending.
- Two translated sentences are joined through one string with placeholders,
  never with `" "` or `", "`: Japanese and Chinese put no space between
  sentences.
- The expanded layout is picked by the window size class
  (`currentWindowAdaptiveInfo()`), and an unknown class gets the compact one.
- A button whose action is not built yet is disabled, never enabled with an
  empty lambda.
- One top-level composable screen or class per file; a composable two features
  share goes in `core:designsystem` under a neutral name.
- Tests: never compare a function's output with the same function; a loop
  over cases becomes a parameterized test; a wait helper fails when it times
  out; no `Thread.sleep` or `delay` to wait for state.
- A UI assertion must be able to fail: `assertDoesNotExist()` on a node a lazy
  list never composed proves nothing.
- Two kinds of node with one test tag make `onNodeWithTag` pick the wrong one.

W2826 (generated API client), fixed in the task:

- A generated method whose return type is `kotlin.Any` cannot decode with
  kotlinx.serialization: map its schema (`schemaMappings` in
  `StrideApiClient.kt`) and test every fixture through the generated APIs'
  own methods (`GeneratedClientStrideApi`), not only through the models.
- A type the module's interface takes is the module's own, never an enum
  nested in a generated API class; a test checks the two hold the same values.
- Only core:network names the generated `apis` and `infrastructure` packages
  (`android_project_test.exs` checks it); other modules see `StrideApi`.
- An interface copied from a contract by hand gets a test that its method
  names equal the contract's `operationId`s, compared as lists with one name
  per method, never sets, so an overload shows as a repeat.
- A fake that takes keys by name refuses a name that matches nothing, so a
  misspelt key cannot leave a test passing on the default answer.
- A convention plugin that configures another plugin's extension waits for it
  with `pluginManager.withPlugin`, so the order a module applies them in does
  not matter; its `dependencies` block goes inside too, since `implementation`
  exists only once the Android plugin is applied (missed again in W2834's
  `RoomConventionPlugin`).
- A fake decodes every body the real client decodes, even one the caller drops
  (`oauthRevoke`), and refuses a replacement for an operation with no body.
- A set of operations written out by hand is derived instead (the bodiless
  ones are those with no fixture), and a test over it is Parameterized on the
  derived rows.
- A folder a test reads goes in through a `CommandLineArgumentProvider` with a
  relative `@InputDirectory`, never an absolute `systemProperty`, so the cache
  key does not depend on the checkout.
- A claim the build makes ("release builds carry neither") gets a guard test.
- A doc comment says what exists now; what a later task adds is named with
  that task's id.

W2827 (token store), fixed in the task:

- A Keystore call sorts what it throws in one place (`keystoreCall`):
  `GeneralSecurityException` is "for good" unless a cause in its chain is a
  transient `android.security.KeyStoreException`; `ProviderException`,
  `IllegalStateException`, `IllegalArgumentException` and a failed `KeyStore`
  load (`KeyStoreException`, `NoSuchAlgorithmException`,
  `CertificateException`) are "not now". Every sorted type has a test row.
- A broad catch of `IllegalStateException` rethrows `CancellationException`
  first, even in an inline helper no suspend call reaches yet. W2834 missed it
  in each catch around the cache's open, where a cancelled open read as a
  damaged file and reset the cache; each catch gets its own rethrow and test.
- A check on an SDK class whose constructor is hidden is tested on
  Robolectric with the real class built by reflection, and an older release
  by setting `Build.VERSION.SDK_INT` through `ReflectionHelpers`; a stand-in
  exception leaves the real check untested.
- A key's settings the task promises (size, mode, padding, purposes, no user
  authentication) get an instrumented `KeyInfo` test; a round trip passes
  with a 128-bit key too.
- A ciphertext too short to hold the IV and tag is a bad tag ("for good"),
  checked before `GCMParameterSpec`, whose `IllegalArgumentException` would
  read as "not now" and keep a truncated file forever.
- A dependency used only inside the module is `implementation`, never `api`
  with a comment saying the app needs it; `TokenPair`, `TokenStore`'s methods
  and helpers like `mayPass` are `internal` or `private` until another module
  uses them.
- A doc comment and a skill line say which call a failure clears and which it
  fails (a read clears, a write keeps the pair), and name the task that builds
  a caller they rely on (W2828 retries `clear()`).
- A break-it entry's `test` is the `file:line` of a line of the test's own
  (its `@Test` or `fun` line; W2828's record keys the `fun` line), with a
  Parameterized row as a `[row]` suffix naming the row as JUnit prints it
  (one entry and break per row, W2828), and is rekeyed when a doc comment
  above the test moves it.

W2828 (API client, refresh and Update required), fixed in the task:

- Each `src/main` choice a test cannot see gets a test and a break: the
  client's `limitedParallelism` dispatcher (`AppGraphTest` checks
  `Dispatchers.IO` still runs a task while every client thread is busy), the
  real graph's `X-Stride-App` against `BuildConfig`, the store link's null
  row, and `FLAG_ACTIVITY_NEW_TASK` on the store intent (removing it crashes
  `startActivity` from an application context, so assert it instead).
- A pause is tested through an injected sleep that records what it was asked
  for (`ApiClient.readRetry(sleep)`), never a wall-clock window.
- A `MockWebServer` shared by a class's tests cannot start again after
  `close()`: make a new one in `@Before`, before `hilt.inject()` reads its
  port.
- A store's writers that only one caller may use get a `@RequiresOptIn`
  annotation (`@SessionWriter`), opted in by that caller and the fakes, and a
  module whose API takes the store's type exposes it with `api(...)`.
- A test's name says what it proves: rename it when a fix changes what it
  checks.
- 426 fixtures carry the server's body (`"error":"app_update_required"`).
- A doctest line that generates a test per function gets one break-it entry
  per function, the second keyed `[function/arity]`.
- When a task changes what a convention plugin adds, every row that states it
  (`references/build.md`) changes too.
- Narrowing a class to `internal` breaks a `src/androidTest` file that names
  it, and only the emulator run compiles those: after a visibility change run
  `./gradlew :app:compileDebugAndroidTestKotlin` (`LaunchTest` exposed
  `MainActivity` until it was made `internal` too).

W2830 (the generated Compose theme), fixed in the task unless it says
otherwise:

- A shared file a module's tests read is a declared input of its `Test`
  tasks (an `@InputFile` `CommandLineArgumentProvider`), never a relative
  path: Gradle called the test up to date after the file alone changed.
- A generated type only its own module builds gets an `internal constructor`
  and an `internal companion`, and the generator's header names every source
  file to change instead of the generated one.
- A generated `TextStyle` sets `lineHeightStyle` (centred, `Trim.None`), and
  a generator refuses a weight the style's font family does not declare
  (`AndroidDesignSystem.font_weights/0`, held equal to `StrideFonts.kt` by a
  test): Compose draws an undeclared weight as a faux bold.
- A test that checks many cases collects the failing ones and asserts the
  list is empty; an ExUnit `for` with an `assert` inside is the same loop as
  `.forEach {`.
- No section-divider comment in Elixir either (`# ---- colours`), and no
  KDoc or `@doc` that restates the name it sits on.
- Colours a screen would otherwise write (the main button's) live in a
  `core:designsystem` defaults object with a test in each theme, the disabled
  state included.
- A doc that says which state Material draws (a plain `Card` is
  `surfaceContainerHighest`) is checked against the pinned library's token
  classes, not memory.
- A theme task documents the values it sets (roles, slots and their
  departures from the design) and no others: a list of every component value
  the theme does not give was reviewed for completeness for three rounds and
  then cut to the rule (read the component's rule in `stride-mobile.css`
  when building it).
- A `@doc` says the order the list is really in (`type_slots/0` is in
  Material's order, not largest first), a test that holds within each group
  says so in its name, and a task's "rerun it whenever" line names every
  source the generated file's header names; left low after round 6, the task
  reviewer rated the first important.

W2831 (the strings in seven locales and the per-app language list), fixed in
the task:

- When a task gives a generator a second source that decides what a file
  holds (`@ios_only` in `android_strings.ex`), the header of the file it
  already wrote names that source too, and a test asserts each name; check
  every generated header of the branch against W2830's header rule before
  round 1, not only the new file's (found in round 2).
- A test helper that checks format specifiers passes a bare percent in a text
  English gives no arguments (the generator writes that string
  `formatted="false"`) and fails only a numbered `%N$` there.
- A test's doc comment names what the files are generated from (the mobile
  gettext domain), not the sibling output they are compared with.
- A `for` with an `assert` in a test the branch changes is replaced even when
  an earlier task wrote the loop (W2966's and W2830's rule).
- A task that adds a generated file adds it to the Generated files line of
  `stride-android/SKILL.md` and to the reviewer agent's list.

W2829 (the Sign in screen, AppAuth and the approval key), fixed in the task:

- A wrapper around the generated client handles a 2xx answer with no body,
  which the client reads as null and casts to the answer's type; each call
  that sorts failures has a test of an empty 200.
- A break-it entry fails the test on its own assertion: an entry whose break
  throws in the test's helper, or leaves the assertion the test is named for
  passing, is redone with another break.
- A test that a string is base64url matches a pattern over the whole string
  after its length, never a filter on `isLetterOrDigit`, which keeps letters
  of every script.
- A test's name says what the code asks for, not what Android does later
  ("asks Android to invalidate it on a new biometric enrolment").
- Code that decides whether a name shows anything counts the variation
  selectors (U+180B to U+180F, U+FE00 to U+FE0F, U+E0100 to U+E01EF) alone as
  showing nothing, and keeps one that follows a character it colours.
- A suspend read goes into a `val` before `state.update { }`, whose lambda
  can run again.
- A size, weight, line height or letter spacing the type scale lacks (the
  artboard's 36 px title, a 13.5 sp segment) is added to the generated styles
  through `AndroidRoles` or `StrideTextStyles`, never drawn in the nearest
  slot or with `.copy(` in a screen (W2836).
- A card on `surfaceContainerLow` has the design's 1 dp `outlineVariant`
  border.
- Every state of a new screen is shot in light and dark, at 100% and 200%, on
  the phone and the tablet, and the class comment says so.
- A guard that a debug-only type stays out of other sources takes the
  mentions main may make out of each source and asserts none is left, so it
  does not depend on how a provider is worded; each half of the guard is its
  own test with its own break.
- A skill line or reference that states what the task changes (the approval
  key's unlock by API level, the permission lists, the goal's built tasks,
  the table of tests and its example entry) is changed with it, and a
  credited task id is checked with `git log -S`.

W2832 (the shared components in core:designsystem), fixed in the task:

- Every place a component departs from its artboard (a colour pair, a row
  laid out differently, a wrapping row) says so in the component's KDoc, and
  the artboard gets its "as built" note with the user's word.
- A component's order, gaps and paddings are read from its rules in
  `stride-mobile.css` (`.dcard`, `.issue`, `.actions`, `.blocks`), not from
  the picture: verdicts before the issue, 4 dp between verdict pills, 6 dp in
  the identifier and agent rows, the issue's warning icon, 8 dp between
  buttons and 4 dp above them.
- Each decision kind takes the status colour its artboard gives it (Released
  `stReady`, Ready empty `stBacklog`), and the kind label is `ink3`.
- A decision the composable would make (show the holds-up pill, a circle or
  a rounded square, the bar's pieces when there are no tasks, which piece is
  outlined, the done fraction) is a property of the content class, tested
  there.
- A formatter, a list reading or a text measurement made in a composable is
  in a `remember` keyed on what it reads (locale, time zone, density, style).
- A row of buttons a screen passes in wraps (`FlowRow`) so two German labels
  stack at 200%, and the screenshot galleries draw it with buttons 48 dp tall
  and centred labels, as the Android `.btn` is.
- A test that cannot fail is replaced by one that can: a card's 48 dp touch
  bounds passed a card squeezed to 24 dp, since Compose gives every node with
  a click action a 48 dp touch area, so the test measures an empty card's
  laid-out height, which only `Card(onClick)` keeps at 48 dp.
- An enum that a task maps from an API value gets `fromApi` in that task, with a test of every
  value and an unknown one, and the shared galleries have light, dark and
  200% German previews in the debug source set.
- An expected value comes from the design (`RoundedCornerShape(5.dp)`, the
  `.av-sm` radius), never from the product constant it checks.
- A test class's KDoc names the rules it asserts, never "each rule", and a
  test's name names every thing it asserts.
- A KDoc that quotes what TalkBack reads says which parts are left out and
  which always read ("0 of 9 done").
- A count a progress bar's state already reads (the goal's in-progress
  count, its fraction) is shown but cleared from TalkBack, and its test
  asserts on the merged tree: the unmerged tree keeps the text under a
  parent's `clearAndSetSemantics`, so a test there passed while TalkBack read
  it twice. A cleared node a test must find takes its tag inside the block,
  `clearAndSetSemantics { testTag = … }`.
- A card's padding adds its 1 dp border: the design's boxes are
  `border-box` (`.app *`), and Material draws a card's border over the
  content, so `.dcard`'s 14 is 15 dp from the card's edge, measured in a test.
- The goals of the Agents board draw as one `.section`, with a 16 + 1 + 14 dp
  rule between goals and dotted ink-3 counts, not as one card per goal.

W2834 (the Room cache and connectivity), fixed in the task:

- Every declaration of a new module is checked against its uses in other
  modules before the first review, members and constructors included: a key,
  a method or a flow no other module names yet stays `internal`, and a result
  type another module only reads gets an `internal constructor`
  (`@ConsistentCopyVisibility` on a data class). Applying the rule to one kind
  of declaration took three rounds.
- A test of a concurrency guard fails when the guard moves outside its lock:
  queue the calls on the lock in a known order (`CoroutineStart.UNDISPATCHED`)
  rather than racing many and hoping; a race of whole rows SQLite writes in
  one transaction cannot fail.
- A timing constant (`WhileSubscribed(5_000)`) gets a virtual-time test just
  under and just past it, its value written out in the test.
- A Room fallback's argument (`dropAllTables = true`) gets a test that reads
  `sqlite_master` for a table the older schema did not have.

W2833 (the app shell), fixed in the task:

- A sheet takes its colours, paddings, grabber and buttons from the board it
  belongs to (AndroidCapture for New task), never from another screen's sheet;
  read that board's `.sheet`, `.grabber`, `.row` and `.btn` rules, with their
  `[data-platform="android"]` overrides, before drawing it.
- A board's `.btn.btn-text` on Android is 48 dp tall, 20 dp at the sides and
  semibold: Material's `TextButton` (40 dp, 12 dp, medium) needs
  `heightIn(min = 48.dp)`, `contentPadding` and the weight, and a test on its
  laid-out size.
- A placeholder screen still draws what its board shows of it: the title alone
  on its row and the dismiss button where and as the board labels it.
- A KDoc that states a value (a padding, a colour, a size) matches the code.
  A value the tokens or type slots lack is added in the task, never named as a
  departure: the follow-up below added `--scrim` and the 12 sp label.
- Each branch in the changed `src/main` lines is broken on its own, not only
  through the tests written for it: a return to the front after a stop, a
  second start with no stop, and `isChangingConfigurations` each got a test
  only once broken alone.

W2833's follow-up (the shell drawn as its boards do), fixed in the change:

- Robolectric's insets are 0, so a test of the system inset dispatches one
  to the shown screen (`ViewCompat.dispatchApplyWindowInsets` with
  `WindowInsetsCompat`), never passes it as an argument the screen does not
  use, and asserts what sits below; without it, dropping the inset passes
  every test.
- A guard whose branch changes nothing a test can see (`if (!onBar)` around
  items a `NavigationSuiteType.None` suite never draws) is removed.
- A Material component that stands in for a board's element takes every value
  the board's rule sets, not its defaults: the rail is `.rail`'s 88 dp on
  surface-2 with 24 dp padding, a 12 dp gap and an icon-only 56 dp New task
  heading it, drawn by hand when the component cannot take them.
- A destination's label takes `.m3-dest`'s colours, ink when selected and
  ink-3 otherwise; `NavigationBarItemDefaults` gives secondary, ink-2 here.
- A screen beside a rail that pads the start inset consumes it
  (`consumeWindowInsets(NavigationRailDefaults.windowInsets.only(Start))`), as
  `NavigationSuiteScaffold` does, so the inset is padded once.
- A hand-drawn group of tabs gets `selectableGroup()`, as Material's rail does.
- A title's line height and letter spacing come from the board (`.app`'s 1.45
  and -0.01 em) through the slot's generated values, never a `copy` in a
  screen or a moduledoc sentence naming the difference.
- A generated file's header names every source of what it holds: a type slot's
  size, weight, line height and letter spacing come from `android_roles.ex`.
- A test name, a test class's KDoc and a `@doc` claim only what the tests
  assert, and a fix that widens what a test checks renames it.

W2835 (the live channel), fixed in the task:

- A class that sorts a call's failures gets tests through the real client
  against MockWebServer for each status the contract names (an empty 2xx, a
  403 body, a 426, a refused refresh, a 401 after a good refresh), beside its
  fake-API tests: the fake throws what we think the client throws.
- A client that must not send the API's token has a test that the request it
  sends carries no `Authorization` header.
- A decode test asserts the fixture's own values (ids, names, counts), never
  a second decode of the same text.
- A library only one file may name gets a guard test, and a dependency only
  one module may take gets one test that it is `implementation` and another
  that no `api` configuration names it.
- A KDoc says what the code does, never what a later task will do with it
  ("for a screen that says so", "the screens listen").
- A KDoc on a module, a class or a test class gives its purpose and its one
  rule in a sentence or two. It never lists its cases, bindings, answers or
  callbacks, and never says "each" or "every" over them: the test names list
  the cases. Where the rule is meant for every member (every library callback
  hands its work to the lane), change the code until it holds with no
  exception rather than listing the exceptions. This replaces four lines from
  W2833 to W2835 that asked a KDoc to name every rule, binding, answer or
  callback: each rewording drew the next completeness finding, and they cost
  5 of W2835's 7 reviewer runs.
- A button whose action the app does not build yet is disabled, never enabled
  with nothing behind it; the model answers whether it can be tapped
  (`NowCard.canTap`), and only a button offline says it needs a connection
  (W2836).
- A decision a composable reads (a button's state, a chip's selection, whether
  a card shows buttons) is a property of the model with its own test, never a
  comparison in the composable (W2836).
- Draw a notice the design system already has rather than a second copy in a
  feature (W2836, again in W2837: `StrideNotice` now draws both the offline
  notice and Now's action notice, its tone a `StatusTone` the model gives).
- A board's row with `justify-content: space-between` and `gap` keeps the gap
  when the parts nearly fill it: an arrangement with `spacing` equal to the
  gap, tested across widths (W2836).
- A board value a child inherits (`.app`'s line height and letter spacing)
  goes into the component style too, and a generated Kotlin line over ktlint's
  120 characters is written wrapped as ktlintFormat leaves it (W2836).

W2837 (Now's card actions and their sheets), fixed in the task:

- A field the board draws as `.input` takes its colour (`surface`, focused and
  unfocused) and its 14 by 16 dp padding through
  `OutlinedTextFieldDefaults.DecorationBox`; Material's defaults are neither.
- A main button in a sheet is the board's `.btn.btn-primary`, its 20 dp side
  padding and its dashed disabled border included; reuse the drawing a
  feature already has (`PillButton`) rather than Material's `Button`.
- A disabled text button is `ink-3` through `disabledContentColor`, never
  Material's 38% `onSurface`.
- A box's padding adds its 1 dp border (border-box): the attempt box's rows
  sit 15 dp in, measured in a test (again after W2832).
- Every state a sheet or notice can show (sending, too long, failed, loading,
  not reported, the problem notice) has a board, or an "as built" note added
  with the user's word, and its eight screenshot forms.
- A screen asks for navigation through the view model's effect channel, never
  a `?.let … ?:` route in the composable, and an enabled action never reaches
  a `-> Unit` branch.
- A formatter a composable calls is kept in a `remember` keyed on what it
  reads, or the model gives the formatted text.
- An editable field is labelled by a label drawn inside its `decorationBox`,
  which merges into the field's node; never a `contentDescription` on it
  (ATF's EditableContentDescCheck), and its tests assert the label on the
  field node, not the mechanism. Wrap a decoration box under a label in a
  `Box(propagateMinConstraints = true)`: a `Column` lets it shrink to its
  text.
- "Open on the web opens in a Custom Tab" names a browser that serves Custom
  Tabs (the `CustomTabsService` query, with its `<queries>` entry), falling
  back to the plain browser only when none does; test a default browser
  without them.
- A class that sorts a call's failures has a MockWebServer test for every
  status the contract names for each call (401 refused, 403, 404, 409, 422,
  426), not only the ones the screen words differently.
- An implementation class another module only builds gets an internal
  constructor and a public factory returning its interface, and a result type
  another module only reads a `@PublishedApi internal` constructor.
- Each edge case the acceptance criteria name (a reply over 10,000 code
  points) has a screen test, not only a view-model test.
- What a board note promises (the next action clears the notice) holds for
  every action, opening a review, a web page or a board included.
- A new outcome the screen words differently (a full or missing Backlog) is
  added to the "as built" note that lists the screen's sentences, with the
  user's word, in the same task; the note otherwise still says "any other
  failure" reads the old sentence.
- A server rule copied into Kotlin (`VisibleText`, `DeviceName` from
  `@not_visible`) gets an ExUnit guard that reads both sources and compares
  the code points, and a row per listed code point and range end, written as
  `\u` escapes, never literal invisible characters.
- Every arm of a `when` over an outcome has a test, the arm that maps an
  outcome a call should never get (a reply answered Backlog unavailable)
  included.
- A test class's doc claims only what its tests assert.
- A card an action or a filter takes off the screen comes off the header's
  counts that count it too, never below zero, on every path that hides it
  (the action's own update and a pushed list), each with a test (W2837).
- A KDoc sentence reads as English once its `[name]` links render as plain
  words (W2837).

W2839 (the Review screen), fixed in the task unless it says otherwise:

- A file copied from a sibling screen keeps only the imports it uses: three
  files carried 40 unused ones into round 1, which `ktlintCheck` refuses.
- Each board value is mapped before round 1, the disabled `.btn` included:
  its `surface-sunken` fill, `ink-3` text and dashed border on both bar
  buttons, the `.btn`'s padding 0 20 and 6 dp icon gap, the largest-text
  `.inline-actions`' min height 44 and padding 12 16, the regular-weight
  Exploratory value and the `.pill`'s 11.5 size as a `StrideTextStyles` style.
  Rounds 2 and 3 each found board values round 1 had not reached.
- A board that draws a pushed screen with no `.m3-navbar` hides the shell's
  navigation bar while that screen, or one pushed over it, is on top
  (`ShellState.showsNavigationBar`).
- A bar the board pads to `.safe-bottom` adds the system navigation-bar inset
  to its own bottom padding; only `.m3-navbar` and `.sheet` let the inset
  stand for it.
- A decision a composable would make (the bar pinned, a line after pitfalls,
  a tile row's filler) is a `UiState` or content property with a test.
- A formatter a composable calls (a relative date, `MeasureFormat`,
  `ListFormatter`, `NumberFormat`) is in a `remember` keyed on its inputs and
  the locale; a count is formatted in the locale's digits.
- A declaration only its own module calls (`SecureWindow`,
  `ReviewConflict.fromBody`) is `internal`.
- Rows a design draws 44 high with a 2 dp gap overlap their 48 dp touch
  areas, which the emulator's Accessibility Test Framework check measures as
  46: the file row is 46 dp, and its test asserts the laid-out pitch of 48,
  not `touchBoundsInRoot`'s height, which cannot fail. The 2 dp against
  AndroidReview's `.file` waits on the user's word for an "as built (W2839)"
  note, recorded as a follow-up.

W2841 (ApprovalSigner), fixed in the task:

- Every new declaration in `core:auth` is `internal` until another module
  uses it, the signer's constructors and result types included.
- A catch list that keeps a stored key, or sorts a signature failure, covers
  `IllegalStateException` and `IllegalArgumentException` as `open()` does,
  after rethrowing `CancellationException`, in every function that calls the
  Keystore (`delete()` and `signed()` too), each with a test.
- A fake that records calls records each one the test's order depends on
  (`delete` in `FakeKeys`), and the test asserts the whole order.
- Each catch of a Keystore call has a test that reaches it (an
  `UnrecoverableKeyException` from `getKey` for `open()`'s
  `GeneralSecurityException`).
- A mapping from a callback's result (`unlockedWith`) is a function with a
  test of each input, the null one included.
- A job cancelled from outside the test is cancelled whatever the code does:
  assert what the cancel must cause (the prompt closed, the job completed),
  never `isCancelled`.
- A prompt the system draws departs from a board that draws app buttons
  beside it only with the user's "as built" note on the board, cited in the
  design table as the user's waiver.
- A guard on a lifecycle state has a test on each side of its threshold: a
  stopped activity alone let `STARTED` become `RESUMED` unseen, so a paused
  activity that is still started has its own test.
- A value a class passes on to a platform call (the `strongBox` flag into the
  Keystore's spec) is read where the platform receives it: a recording
  `AndroidKeyStore` provider in the test, not only the flag the class holds.
- A default argument only tests use is still one a later caller can forget;
  the StrongBox flag's default stays, pinned by a test, since the task's last
  review round had run (round 4, the user's cap).
