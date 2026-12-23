# Android pre-closed-test exploratory charters (2026-12)

**Task:** W2864, of the goal for the Android accessibility, localisation and
test pass (Phase 1c)
**Date:** 2026-12-23
**Run by:** Claude Opus 5.6, the agent that worked W2864

This is the record of the exploratory charters the phase 1 design asks for
before the Play closed test
([section 19.4](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#194-exploratory-and-beta)),
and of two more the task asks for: process death on the review screen, and the
gate that runs the UI flows. Those flows, of
[section 19.3](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#193-android), are
tests, not charters: [Android CI](../android-ci.md) lists them. The iOS app's
record is [iOS pre-beta exploratory charters](2026-12-ios-pre-beta-charters.md).

## Where the charters ran

Every charter ran on the developer's Mac:

- The server side ran as ExUnit probes against the test database, with
  accounts, boards, devices and keys made by the test fixtures. The probe file
  was deleted after its run.
- The app side ran in JVM tests against the shared API fixtures, and in the
  debug build with its stub sign-in on the Pixel 7 and Pixel Tablet emulators
  with API 37.
- Code reading chose what to probe. A finding below that was only read, not
  seen to happen, says so.

No production system and no real account was used, and the charters did not run
against the hosted review app. No device token, refresh token, approval key or
signature was printed, logged or kept.

## The charters

"Performed" means the charter's question was answered here. "Partial" means a
part of it needs a device, a service or a second person, listed under
[Not explored](#not-explored).

| Charter | What was explored | Outcome |
|---|---|---|
| Approving at the guard boundaries | Changes of 10 and 11 files, of 500 and 501 lines, and with a diff the server cannot read, each on a phone and a tablet, through the review detail and the approval challenge; the guard and its web button on both emulators | Performed |
| The token lifecycle | Two Android devices of one person: a refresh, the used refresh token sent again, a refresh under the other app's client, a revoke from the other device, and what the revoked device then tries | Performed |
| Quiet hours after a time-zone change | Which zone the server holds for a device, which one quiet hours read, the zone names the server takes, and when the app reports a new one | Partial |
| Now under rapid change: two reviewers on one task | A phone and a tablet with a challenge each for one review, the second decision after the first, a lost answer sent again, and late notes; two decisions that truly overlap, through the race tests in a throwaway database | Partial |
| Offline then online on the review screen | What the server answers to a copy shown before the gap, and what the screen allows from the moment the network returns until the reload answers | Partial |
| Process death on the review screen | The review, the file and the half-written notes after the system ends the app, with the review resubmitted meanwhile, and with a very large paste | Partial |
| A completion or a decision sent twice, with two reviewers | Approve, request changes, the agent's resubmission and `mark_reviewed` interleaved between a phone and a tablet reviewer, one after the other | Performed |
| What the guard counts as a change | Renames, binaries, word diffs and text that is no diff, from the upload through the queue and the detail to a signed approval | Performed |
| The rerun workflow and the emulator job's steps | The rerun step, the profile check and `check_flows.sh`, each run as written against made-up GitHub answers, SDK tools and results | Performed |
| The pull-request gate (not a section 19.4 charter) | 13 edits that could end the gate green without a flow, each run against the guard tests and undone: a device or a class dropped, the flows check silenced, a flow ignored or kept to a later Android; and a flow skipped by a failed assumption, run on the Pixel 7 emulator | Performed |

## What held

- A phone may approve 10 files and 500 lines and no more: 11 files, or 501
  lines in one file or in ten, answer `approvable_here` false and refuse the
  challenge. A tablet may approve each of them.
- A used refresh token signs its device out and leaves the person's other
  device signed in. That is the documented rule
  ([device sign-in](../api/oauth.md)); the Android app sends a refresh once and
  never repeats it by itself.
- A revoked phone could not spend the challenge it held, nor register a push
  token, and the tablet could not spend the phone's.
- One review is decided once. The second reviewer reads that it was already
  decided, and a decision sent again with its key and body gets its first
  answer. All four race tests passed.
- After a gap, a challenge for an edited change is refused as edited, one made
  before the edit no longer verifies, and notes for an earlier submission are
  refused as resubmitted.
- Quiet hours follow the push settings' zone, never the device's.
- After process death the picked review, the open file and the notes come back,
  and none of it to the next person who signs in.
- The guard tests refused 12 of the 13 edits to the gate. The other, an unused
  assumption import in a shared helper, skips nothing by itself. A flow that a
  failed assumption did skip left Gradle green, and `check_flows.sh` failed the
  run and said so ([Android CI](../android-ci.md#the-gates-flows)).

## Findings fixed in W2864

- **The app never reported a new time zone.** It sent the phone's zone at
  sign-in and never again, so after a journey a target's status stayed on the
  old day. The app now sends the zone at each launch, and again on a return to
  the front when it changed.
- **Notes could reach a version of the review their writer never saw.** After
  process death the Request changes sheet came back over the reloaded review
  and took that review's submission time, so notes about the earlier version
  passed the server's check. The sheet now keeps the time it was opened on, and
  the server refuses the notes when the review moved on.
- **Approve was enabled for a moment on an old copy.** When the network
  returned, the screen called itself online before the reload answered. The
  server would have refused a changed review, but the button now waits for the
  latest reload's answer.
- **A very large paste was saved whole at each keystroke.** Android limits what
  an app may save as it leaves the front. The saved copy of the notes now stops
  just past the longest the server takes; the screen keeps all of it. This was
  read in the code, and no crash was seen.
- **"1 file and 0 changed lines".** For a diff it cannot read, the server
  answers a large change with no lines counted, and the guard printed the zero.
  It now names the files alone.
- **A race test no run had noticed failing.** One test expected a plan
  downgrade to refuse an approval, which stopped being so when the app opened
  to every plan (W2824). The normal suite leaves the race tests out. The test
  is gone; the open plan has its own tests.
- **The emulator job blamed a missing profile for a failed download.** When the
  SDK tools could not be downloaded, or could not list their profiles, the job
  still said that no profile had the name. Each now has its own message.
- **A failed upload could cost the emulator job its second attempt**, and one
  module's failure ended the nightly run before the next module's tests. The
  upload may now fail alone, and the nightly run goes on to every module. Both
  were read in the workflow, not seen on GitHub.

## Findings in the server, fixed after W2864

These five were in server code older than W2864, which changed none of it. Each
was seen in ExUnit probes, and each is fixed in the commit that follows the
task, with its own tests.

- **A completion sent again erased a request for changes** (high), and a second
  reviewer could then approve the work without hearing of the first one's
  refusal. The same completion sent again while the task is in Review now
  changes nothing.
- **`mark_reviewed` replaced the reviewer's name** (high) with its caller's, so
  a second reviewer was told that the agent's user, or they themselves, had
  decided it. The task now keeps the person who decided.
- **A completion sent again while the review waited** (moderate) refused the
  approval in hand as resubmitted, though nothing had changed, and notified
  every reviewer twice. The first fix covers it.
- **A word diff of indented lines counted as no change** (moderate), so a phone
  could approve a change of any size. It now counts as a large change.
- **A sentence that started like one of git's header lines passed for a diff**
  (moderate), with the same result. It now counts as a large change too, as
  does a file or a hunk that shows no change.

Two cases stay, because the server tells a repeat from new work by what the
completion reports. A copy that arrives after the task went back to Doing asks
for a new review. Rework done while the task stays in Review, reported in the
same words, counts as a repeat.

## Left as it is

- **An open review does not follow the live channel.** The queue and Now do. A
  second reviewer who has the review open learns that it was decided when they
  act on it, and the server's refusal then shows. Following it needs a decision
  on what a review being read should do when it changes under the reader. The
  iOS app is the same.
- **Three of the fixes above have a twin in the iOS app.** It too reports its
  zone only at sign-in, allows Approve for a moment after the network returns,
  and prints the zero lines. This was read in its code, not run, and this task
  changed no Swift.
- **A foldable keeps the class it signed in with.** One signed in folded stays
  a phone when it opens, and one signed in open stays a tablet when it closes.
  The server reads the class from the device's sign-in.
- **The rerun workflow cannot tell a cancel from a shortage.** If GitHub reports
  a job that a person cancelled in the queue as one that never got a runner,
  the run starts once more. It also leaves a starved nightly run alone when a
  newer push has run the gate. `ios-rerun.yml` has the same rules. What GitHub
  reports for such a cancel was not observed.

## Not explored

- The hosted review app. The design asks for the charters there; a pass with
  test accounts is still owed before the closed test.
- A real Pixel, a real fingerprint and the verified App Link, which needs the
  release signing key's fingerprint on the server.
- A push delivered by Firebase, inside or outside quiet hours.
- Two people at two phones, and a walk through a lost network by hand. The stub
  sign-in answers from fixtures, so the debug build has no network to lose.
- The system ending the app on an emulator: the stub sign-in forgets who was
  signed in, so the JVM tests alone rebuild the app from its saved state.
- A real run of the changed workflow on GitHub.
