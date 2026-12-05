# iOS pre-beta exploratory charters (2026-12)

**Task:** W2821, the last task of goal G543 (Phase 1b.11: iOS accessibility,
localisation and test pass)
**Date:** 2026-12-05
**Run by:** Claude Fable 5.2, the agent that worked W2821

This is the record of the exploratory charters the phase 1 design asks for
before the beta
([section 19.4](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#194-exploratory-and-beta)),
and of one more charter on the pull-request gate that runs the
[section 19.2](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#192-ios) UI flows.

## Where the charters ran

Every charter ran in this repository's test environment on the developer's
Mac:

- The server side ran as ExUnit probes against the test database. Each probe
  made its own accounts, boards, devices and tokens from the test fixtures and
  was deleted after its run.
- The app side ran in Swift Testing against the shared API fixtures, and in the
  UI tests against the app's stub server, on the iPhone 18 Pro and iPad (A16)
  simulators with iOS 27.2.

No production system and no real account was used. The charters did not run
against the hosted review app either: the session was cleared for the local
test environment only, which is the stricter choice. No device token, refresh
token, approval key or signature was printed, logged or kept.

## The charters

Each session had a budget of probes. "Performed" means the session reached its
end with what it set out to observe. "Partial" means the budget ran out first.
"Not performed" means a part the charter names could not be observed from the
test environment, so that part goes back to a person; what the session did
observe still counts.

| Charter | What was explored | Probes | Outcome |
|---|---|---|---|
| Approving at the guard boundaries | Reviews of 10 and 11 files and of 500 and 501 changed lines, built from odd path spellings, entries without a path, hunk headers that misstate their length and a capped diff, each as a phone and as a tablet, through the review detail, the decisions list, the approval challenge and the approve route | 12 of 12 | Partial |
| Offline then online on the review screen | What the server answers either side of a gap: a stale detail, an old file list, an expired challenge, and a decision retried under its idempotency key after the review moved on or access was lost. On the app side, what the review's model does when the connection returns | 11 of 12 | Performed |
| Push during quiet hours after a time-zone change | A device whose reported zone changes while the person's push settings zone stays, at the edges of quiet hours and across a daylight-saving change | 12 of 12 | Performed |
| Now under rapid change: two reviewers on one task | Two reviewers' devices deciding one task at the same moment while both follow the live Now channel, with a retry and a resubmission in between | 15 of 16 | Not performed |
| The token lifecycle | Two devices of one person: sign-in, two refreshes at once, a refresh retried after its answer was lost, and a revoke from the other device or the web, then everything a revoked device might still try: its tokens, the live socket, an unspent approval challenge, a replayed decision and a queued push | 12 of 12 | Partial |
| The pull-request gate (not a section 19.4 charter) | Every way the iOS workflow's gate could end green without running a section 19.2 flow on both an iPhone and an iPad | 5 of 8 | Not performed |

Two charters are "not performed" for these reasons:

- **Two reviewers on one task.** The test environment runs each probe inside
  one database transaction, so two decisions that truly overlap cannot be
  observed there. The project's own race tests, which run against a real
  database outside that transaction, were run instead and passed (5 of 5).
  Everything the session could observe in order held: one decision wins, the
  other is told the review is already decided, and each decision writes one
  audit event and sends one webhook.
- **The pull-request gate.** No run of the workflow on GitHub could be
  observed, since nothing is pushed until the goal completes. The session read
  the workflow and its guard tests and tried edits against them.

## Charters across the goal's three tasks

W2821 is the last task of its goal, so five more charters looked at the seams
between the goal's three tasks: the accessibility and localisation pass
(W2819), the screen drawings (W2820) and the gate (W2821). These sessions can
read source and run ExUnit probes; they cannot drive a simulator or GitHub.

| Charter | What was explored | Probes | Outcome |
|---|---|---|---|
| States no blocking check renders | The screens and states the audits cover, against the drawn screen cases and the gate, which runs with the audits off | 12 of 12 | Partial |
| Guards on a change confined to `mobile/` | Edits to copies of the workflow, the UI and drawing suites and the generated strings, run through the guard tests and matched against each workflow's trigger paths | 12 of 12 | Partial |
| The mobile strings in all seven locales | The string generator and the catalog on the committed strings and on odd entries: reordered placeholders, a literal percent sign, plural forms | 10 of 12 | Performed |
| The drawing suites in CI | The suites and screen-case lists on disk against the workflow's two test steps and their guard | 10 of 12 | Performed |
| The documents the three tasks edited | The CI and drawings documents, both mobile rules files, the iOS skills and this record, against the workflow, the suites and the guards | 12 of 12 | Partial |

## What held

- Quiet hours stayed on the person's push settings zone through every change
  of the device's zone, as the design says.
- No stale review screen could approve work it had not shown: a changed file
  list or a moved-on review is refused before a decision lands.
- With two reviewers, a review was never decided twice.
- Everything a revoked device tried was refused: its access and refresh
  tokens, a new socket token, joining the live channel again, an approval
  challenge it had not spent, a replayed decision and a push queued before the
  revoke. One device's sign-out never touched the person's other device.
- A refresh retried after its answer was lost, and two refreshes of one token
  at once, sign the device out. That is the documented rule
  ([device sign-in](../api/oauth.md)); the charter confirmed it and raised
  whether a phone on a poor network should get a short grace window.
- The committed strings are in step everywhere: the seven locale copies, the
  string catalog and the generated accessors.
- Every drawing suite runs on both devices, no suite runs twice or never, and
  all 23 lists of screen cases are drawn.
- The six gate test names agree in the workflow, the CI document, the guard
  test and the Swift files.

## Findings fixed in W2821

- **A review that went away could still be acted on.** When a reload answered
  that the review no longer waits, the app kept the old review behind the
  "no longer available" state. The keyboard's approve and request-changes
  shortcuts still acted on it, it could still be opened on the web, the
  next-file shortcut still paged it and an open Request changes sheet stayed.
  Nothing can act on such a review now, and the sheet closes
  ([iOS App Shell](../ios-app-shell.md)).
- **The gate's guard tests could pass with a flow missing.** A gate test that
  was skipped, commented out or renamed, and eight edits to the workflow that
  drop a flow, all passed the guards. The guards now pin the lines that could
  drop a test, and the workflow itself stops when a test it names has no
  declaration ([iOS CI](../ios-ci.md)).
- **More ways past the guards, from the goal's charters.** A drawing suite
  named only in a comment, a further skipped unit suite, a gate test inside a
  block comment or `#if false`, a skip in a gate suite's set-up, a UI test
  class not named after its file (which no nightly shard would run) and a
  renamed drawing suite all passed. The guards now read each step's whole
  test selection with its comments left out and compare the suites and
  classes on disk with the lists they pin
  ([iOS Screen Drawings](../ios-screen-drawings.md)).
- **Stale claims in the iOS skills and the CI document.** Three skill
  references still said the `after_doing` hook checks a whole-scheme test
  record, two lines disagreed about the iOS 26 simulators, and one named a
  helper that no longer exists. They are corrected.
- **Clearing a device's time zone was undocumented.** Sending an empty or null
  `time_zone` clears it, and the device's target status is then read in UTC.
  That is the intended behaviour; it is now documented and has a test
  ([the device routes](../api/me_devices.md)).

## Left as it is

The guard tests over the workflow and the app's test suites are ExUnit tests,
and the Elixir workflow skips a pull request that changes only `mobile/`. So
on such a pull request only the gate step's own name check runs, and the
guards run on the next change outside `mobile/` and on main. That is how the
workflows are built today, and [iOS CI](../ios-ci.md) says so; changing it is
a decision about CI cost, not a fix for this task.

## Other findings

The charters also found 16 things in code this goal did not change. All 16
were fixed after the goal closed, each with a test that fails without its fix:

- **The phone's large-change guard (8).** A stored diff the guard cannot read
  as a unified patch, a stored diff with no usable path, a truncation marker
  with whitespace around it, and a named file list that holds anything but
  paths now make the change large on a phone instead of small. A hunk header
  that misstates its length no longer changes the count, file names ending
  like a location (`data/t:1`) stay separate files, and list markers are no
  longer counted as files
  ([reviews API](../api/me_reviews.md#size-and-approvable_here)).
- **Retries and expired challenges (2).** The retry of a decision that landed
  is answered with its first result even past the rate limit, and an expired
  challenge keeps reading `expired` for a day
  ([approval API](../api/me_review_approval.md)).
- **Two reviewers (2).** A request for changes now reaches `me:inbox` and open
  boards, and a request for changes and an approval in the same second are
  two notifications ([channels](../api/me_channels.md)).
- **The mobile strings (4).** The generator checks each translation against
  `mobile.pot`'s own text, names the locale and key for every domain it
  refuses, keeps the count in a French or Portuguese `one` form, and the
  French strings use one apostrophe throughout.

## Not explored

- The hosted review app. The design asks for the charters there; these ran in
  the local test environment only, so a pass against the review app with test
  accounts is still owed before the beta.
- A real device, the Apple push service and real Face ID.
- A real run of the gate on GitHub.
- The review screen going offline and coming back, walked by hand. The model
  is tested, and the screen's two states, the saved copy under the offline
  banner and the review that went, are drawn
  ([iOS Screen Drawings](../ios-screen-drawings.md)).
- How iOS draws any catalog string: no session could run a simulator.
- One lower-ranked charter the planning step proposed: the app's stub server
  against the real routes' contract.
