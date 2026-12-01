# Stride iOS: skill review

Every finding the earlier skill reviews made, kept verbatim; the hand review it describes is now done by the `stride-ios-reviewer` agent (`.claude/agents/stride-ios-reviewer.md`), which reads this file.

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
    - The `stride-ios-reviewer` agent's findings on W2972, all fixed in the
      task: (1) `isCutByScreenEdge` excused the home indicator's 34-point
      strip on every phone, though only the iPhone Duo's outer display, with
      no tab bar over it, proved it; now only in a window of its 466 by 678
      points (`duoOuterDisplay`). (2) `HyphenatingText` measured every word
      with a new `UIFont` in `body` on every pass, under the time zone
      picker's hundreds of rows; it now marks the text in its
      `onGeometryChange` and `onChange` actions into `@State`. (3) A measured
      width is a `Double`, not a `CGFloat`. (4) `ScreenModels` kept a model
      asked for while its route was off the stack, where nothing would drop
      it; it now keeps one only while `paths[tab]` holds the route. (5) A
      test's precondition (`paged != 1`) is a `try #require`, not an
      `#expect`. (6) "Next replaces the review" asserted only that the old
      route went; it now requires the queue loaded and checks the next review
      is on top with a model of its own. (7) The break characters are one
      parameterized test over "-", U+2010 and "/". (8) The lying-down stub's
      precedence with both arguments has a case. (9) A suite keeps no private
      `isPad` or wait helper beside `StubSignIn.swift`'s. A second round, after the hyphenation fix (D487, folded into W2972), found:
      (10) `upperCaseStyleMeasuresCapitals` compared `width(of:)` only with
      itself, so a constant would pass; it now also checks seven letters
      measure wider than six. (11) A doc comment said mono capitals run
      wider; they do not, but upper-casing can lengthen a word ("ß" to
      "SS"). (12) `width(of:at:)` built two fonts for every word measured;
      `measurer(at:)` builds one for a whole `mark()`. (13) A doc line ran
      long. (14) `Drawing`'s new row filter took a column range under the
      `in:` label the others use for a row range; it is `inColumns:`.
      (15) Two more private wait helpers, in `SettingsUITests` and
      `ShellUITests`, moved to `StubSignIn.swift` or XCUI's own
      `wait(for:toEqual:timeout:)`: check every changed suite for them, not
      only the one a finding names. A third round, run because the skill
      gate counts no reviewer run from before a compaction, found:
      (16) `FoldUITests.waitForLayout` skipped an iPad whose sidebar failed
      to come back after the turn upright, where the window is always
      taller than wide; only a phone may skip. (17) `settingsTitleHyphenates`
      kept its own 1-to-8-row check, which an r's arm passes; it now calls
      `expectFirstLineEndsInAHyphen` like the card and tile tests. When a
      shared check is made stricter, move every test that checked the same
      thing by hand onto it. (18) Finding 14 was fixed in `Drawing` but not
      in the helper that calls it: `expectFirstLineEndsInAHyphen` still took
      its column range as `in:`. Grep the whole diff for a renamed label.
      (19) A doc line in `backButton(previous:)` ran to 102 characters;
      finding 13 had fixed a different one. Its re-review found: (20)
      `FoldUITests` never checked the upright layout, so on a display
      already regular upright the turn's check passed with no change; it
      now checks the upright layout and skips a phone already showing the
      sidebar. Check the starting state of any test that proves a change.
      (21) The German Settings test's comment said only the iPhone Duo's
      outer display marks its titles, so its label checks looked unable to
      fail elsewhere. The W2972 break-it showed they fail on the iPhone 18
      Pro too, and the comment now names the devices. A comment that says
      where a check can fail must match the break-it record. Round four
      found: (22) the skip that finding 20 added could not be reached:
      `launchUpright` waited for `tabControl("Review")` first, and on a
      phone `tabControl` looked only in the tab bar and the Duo's column,
      never at a `sidebar-tab` row, so a phone already showing the sidebar
      failed there. `tabControl` now returns the sidebar row whenever one
      shows. Trace a new skip or guard back through every helper the test
      calls before it. Round five found: (23) that fix still chose its
      branch from `.exists` when called, before the caller's wait, while
      the app could still show its blank checking screen after sign-in;
      `tabControl` now waits for a tab bar, a sidebar row or a tab-symbol
      button before choosing. A helper that branches on what the screen
      shows waits for the screen first. (24) A test comment claimed the
      iPad's fold test sends both stub arguments; none does.
