# Android Review

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Review screen in `:feature:review`, the one a
review card on Now or a row of the [Review queue](android-review-queue.md)
opens: where the review comes from, the order it shows its parts in, what a
409 shows, how it stays out of screenshots and the recent apps, and what it
shows offline. The endpoint is `GET /api/me/reviews/{task_id}` in the
[API reference](api/README.md), the cache is in [Android Cache](android-cache.md),
and the screen follows the iOS app's review screen and the AndroidReview,
AndroidDecided, AndroidResubmitted and AndroidLargestText boards of the Stride
Mobile 1.0 design artifact. On a window of 600 dp and wider the Review
destination shows the same review beside the queue, in the
[review workspace](android-review-workspace.md).

## Where the review comes from

core:data's `ReviewSource` is what the screen reads, and `ReviewRepository` is
the one the app builds (`ReviewModule` in `:app`):

- `load` reads the cache epoch, asks `GET /api/me/reviews/{task_id}` through
  `StrideApi` and hands the answer to the screen, which says whether it showed
  it. Only an answer the screen showed is cached, under `CacheKey.review`,
  which keeps the last 20 reviews opened.
- A 404 calls `forgetReview`, which removes the cached review and its files,
  and answers `ReviewLoad.Gone`. Any other failure becomes a `DecisionError`,
  so nothing of the client's reaches the view model.
- `cached` reads the copy the cache kept, with its fetch time, and `online` is
  `Connectivity`'s state.

`Review.kt` turns the response into a `Review`. It keeps `review_fingerprint`
and `files_version` as they came, since a decision names the version it was
made on. The summary is the server's text, shown as sent: never parsed as
Markdown or links.

## What the screen shows

`ReviewViewModel` builds a `ReviewUiState` and the composables only draw it.
`ReviewContent` turns a `Review` into the rows, in the order of section 6.4 of
the [design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md): the title with its
identifier, priority and goal, the summary, the verdict tiles (passed of
assessed, with the failed section's note under them), the checks (pitfalls,
project checks, security review, exploratory testing), the files, and the
action bar. An exploratory result with no structured count reads "See notes
on the web".

The files list puts the flagged files first and keeps the server's order
otherwise. A file with no `index` has no stored diff: it shows no counts and
does not open. A row that opens is a 48 dp touch target and sends
`ReviewEffect.OpenFile` with the task and the file's index, which the app's
`ShellViewModel.openReviewFile` pushes as `ShellRoute.ReviewFile`; the bar
title stays Review over the review, and the file screen
([Android Diff](android-diff.md)) titles it with the file's name.

With a hardware keyboard, J and K show the next and the previous review of the
queue, A does what a tap on Approve does and R opens Request changes
([keyboard shortcuts](android-review-workspace.md#keyboard-shortcuts)).

At 200% font scale the action bar scrolls with the content instead of staying
pinned, so the list keeps room to read (`LARGEST_SCALE`, 1.5).

Two departures from the AndroidReview and AndroidLargestText boards were
approved by the user after W2839. File rows are taller than the board's 44 dp:
the user approved 46 dp, and W2862 raised them to 48, because each row is a
target of its own, which must be at least 48 dp. Both Approve buttons draw the
Android fingerprint glyph, as AndroidReview's bar does, where
AndroidLargestText's inline Approve shows iOS's Face ID glyph.

## Deciding and a 409

Request changes and Approve are enabled only from the `UiState`'s
`canApprove` and `canRequestChanges`. Both are disabled while a notice
shows, offline, while an approval is on its way and after the review was
decided here. A
decision names the version of the review on screen: an approval by its
`review_fingerprint` and `review_requested_at`, a request for changes by its
`review_requested_at`.

## A change too large for a phone

The large-change guard shows when the server says the review is not
`approvable_here`, or after a 422 `too_large_for_phone` for the same
`review_requested_at`: a resubmission is judged again from its own
`approvable_here`, as the iOS app does. The view model decides it, never the
phone's own count of files or lines. While the guard shows, Approve on tablet
or web stands where Approve would, as the AndroidLarge board draws it, and
Request changes stays. The button opens the web's Review page on the task,
`/review?task=<id>&web=1` on the server the build signs in to (`StrideWeb` in
`:app`), in a Custom Tab; `web=1` keeps the link on the web, as the iOS app's
does. It is off under a notice and once the review is decided here, and stays
on offline, where the browser may still reach the web.

## Approving

Approve runs `ApproveFlow` (feature:review), following the AndroidApprove
board and the server's contract in
[api/me_review_approval.md](api/me_review_approval.md):

1. It asks for a new challenge for the version on screen, sending its
   `review_fingerprint` and `review_requested_at`.
2. `ApprovalSigner` ([Android sign-in](android-sign-in.md#signing-an-approval))
   shows the BiometricPrompt over the activity on screen, through the app's
   `ActivityUnlocker`, with the prompt text from `ApprovalPrompts`:
   "Approve W2701", the task's title, and what approving moves. A closed
   prompt changes nothing on screen.
3. It sends the signed approval with a new `Idempotency-Key`. When the
   request does not reach Stride it is sent once more with the same key and
   body; the next tap asks for a new challenge. A 401 whose refresh the
   server refuses signs the device out and is a failure, never sent again.

The answer decides what the screen shows:

- **Approved** drops any load on its way, forgets the cached review and its
  diffs, and shows the Approved toast, which names the tasks it lets start
  and offers Next. Next opens the next review in the queue's order, or goes
  back when none is left (`ShellViewModel.openNextReview`).
- **A 409** shows Already decided or, for `edited` and `resubmitted`, the new
  version notice, as for any decision.
- **A 403 `plan_required`** shows the Organization plan notice with See the
  plans; any other 403 shows the Not allowed notice.
- **A 422 `too_large_for_phone`** shows the large-change guard on that
  review and loads it again.
- **A 404** shows "This review is no longer waiting for you."
- **A refused signature** says why: an expired or reused challenge asks to
  approve again, and any other reason asks to sign in again. The phone's own
  refusals (no screen lock, no biometric, too many tries) say what to set up.

A missing or invalidated approval key is refused rather than signed in again
from here, since a sign-in would leave the review. The iOS app signs in
again; this is the one place the two apps differ.

A 409's body becomes a `ReviewConflict` (`ReviewConflict.fromBody`), which
`showConflict` puts over the review as a `ReviewNotice` in `StrideNotice`:

- `AlreadyDecided` says who decided it and how, and when, or "someone" when
  the server did not say.
- `Resubmitted`, which an "edited" 409 reads as too, says the agent sent a new
  version and offers Reload, which fetches the review again.

## Requesting changes

Request changes opens the Request changes sheet over the review, following
the AndroidChanges and AndroidPlanRequired boards and the server's contract
in [api/me_review_request_changes.md](api/me_review_request_changes.md).
`RequestChangesViewModel` (feature:review) holds the sheet, and core:data's
`ChangesSource`, which `ChangesRepository` is in the app, sends the request.

- The sheet names the task and has one field, "What needs to change". Send
  waits until the notes hold something visible by the server's rule:
  whitespace, separators, controls, formats and marks alone count as blank,
  more than 10,000 codepoints is refused, and so is a NUL. The notes are sent
  without the blank space around them.
- A chip for each failed verdict with a note, and for the pitfalls, adds
  that note once, at the end, after a blank line.
- The notes are kept in the view model's `SavedStateHandle`, so they survive
  a rotation, and Cancel keeps them for the next open on the same review. A
  sheet that was open when Android ended the process opens again with them.
- Send sends the notes with a new `Idempotency-Key`. When the request does
  not reach Stride it is sent once more with the same key and body; a send
  after that takes a new key.
- While the notes are on their way the sheet cannot be dismissed and its
  field and buttons wait; a close asked for meanwhile waits for the answer.
- A request that went through, a 409 Already decided and a 404 close the
  sheet and forget the cached review and its diffs. The review then shows
  the Changes requested toast with Next, the 409 notice, or "This review is
  no longer waiting for you". A 409 for a new version keeps the cache and
  offers Reload.
- A 403 `plan_required` shows the Organization plan notice with See the
  plans inside the sheet and keeps the notes; a 422, another 403, a 429 and
  any other failure say so in the sheet and keep them too.
- The sheet closes, and its notes go, when the review is gone on a reload,
  at sign-out and when the screen leaves for another route, never while
  sending.

The sheet is core:designsystem's `StrideSheet`, which opens whole: it offers
no half-open anchor, so a sheet taller than half the window does not stop
half way with its buttons below the fold.

## Offline

A load that fails keeps what the screen shows and marks it as not current.
With nothing shown yet, the cached copy shows, with its fetch time. When the
network comes back the screen loads once more. While the saved copy shows,
both buttons are disabled, each tells TalkBack "Needs a connection" as its
state, and the same words sit under them (`needsConnection`). A load that
fails with nothing saved shows the offline notice, "nothing is saved on this
device yet", even when the device is online and the server refused or failed:
the screen tells only whether it has a copy to show, not why the load failed.
A 404 shows "This review is no longer waiting for you." with nothing of the
old review.

## Keeping the review private

`SecureWindow()` sets `FLAG_SECURE` on the activity's window while a review
or one of its files is in the composition, so neither reaches a screenshot,
a screen recording or the recent apps preview (design §9.3). `SecureHolds`
counts the holders of each window, so a file pushed over its review keeps the
flag through the change, and clears it when the last one leaves, unless the
window was secure before the first came.

## Tests

- `ReviewRepositoryTest` (core:data): the load, the cache, the 404's forget
  and each failure.
- `ReviewViewModelTest`: the order, the counts, the flagged files first, both
  409 notices, the disabled buttons, the 404, offline and the late answers.
- `ReviewScreenTest` on Robolectric: opening a flagged file, the file with no
  index, Reload and the disabled buttons; and on an emulator, opening a
  flagged file under the Accessibility Test Framework checks.
- `ReviewScreenshotTest`: every board's state in both themes, at 100% and 200%,
  on the phone and the tablet.
- `SecureWindowTest`: the flag while the screen shows, the count across two
  holders and the window that was secure before.
- `ApprovalRepositoryTest` (core:data): the challenge and approve requests,
  the `Idempotency-Key`, each status the contract names, a 401 whose
  refresh is refused among them, and the cache's
  forget after an approval.
- `ApproveFlowTest`: the order of the steps, the one resend with the same
  key, a new challenge on the next tap and each answer's result.
- `ApprovalPromptsTest`: the prompt's title, subtitle and plural line.
- `ReviewQueueNextTest`, and Next in `AppRouterTest` and
  `ShellViewModelTest`: the review Next opens, or going back.
- `ActivityUnlockerTest` (app): the activity the prompt shows over, and a
  cancel with none.
- `ReviewScreenshotTest` also draws the Approved toast, the plan notice, the
  large-change guard and a problem notice, and `ReviewScreenTest` checks the
  review keeps to its width on a tablet.
- `ChangesRepositoryTest` (core:data): the request, its `Idempotency-Key`,
  each status the contract names and the cache's forget.
- `RequestChangesViewModelTest`: the text rule, the chips, the one resend
  with the same key, each answer, the sheet staying open while sending and
  the notes kept through a rotation and a Cancel.
- `RequestChangesSheetTest` and `RequestChangesScreenshotTest`: what the
  sheet shows and reads to TalkBack, and each of its states in both themes,
  at 100% and 200%, on the phone and the tablet; and on an emulator,
  `ReviewScreenTest` requests changes from a review under the Accessibility
  Test Framework checks.
- `StrideSheetTest` (core:designsystem): a tall sheet opens whole.
- `LargeChangeTest`: when the guard shows, a 422 on the review shown, a
  resubmission judged again, the lines alone when the files are uncounted,
  and when Approve on tablet or web is on and what it opens. `ReviewScreenTest`
  checks the button in Approve's place, in the bar and after the files at the
  largest text, its TalkBack action and its off state, and on an emulator
  opens the review on the web; `MainActivityTest` and `StrideWebTest` (app)
  check the Custom Tab and its URL.
