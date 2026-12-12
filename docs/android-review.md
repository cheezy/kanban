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
Mobile 1.0 design artifact.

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

At 200% font scale the action bar scrolls with the content instead of staying
pinned, so the list keeps room to read (`LARGEST_SCALE`, 1.5).

Two departures from the AndroidReview and AndroidLargestText boards were
approved by the user after W2839. File rows are 46 dp tall, not the board's
44: at 44, with the 2 dp gap, the rows' 48 dp touch areas overlapped and the
accessibility check cut one short. Both Approve buttons draw the Android
fingerprint glyph, as AndroidReview's bar does, where AndroidLargestText's
inline Approve shows iOS's Face ID glyph.

## Deciding and a 409

Request changes and Approve are enabled only from the `UiState`'s
`canApprove` and `canRequestChanges`. Both stay disabled until the decision
flow is built (`actionsBuilt`), and while a notice shows. A decision is sent
with the fingerprint and files version of the review on screen.

A 409's body becomes a `ReviewConflict` (`ReviewConflict.fromBody`), which
`showConflict` puts over the review as a `ReviewNotice` in `StrideNotice`:

- `AlreadyDecided` says who decided it and how, and when, or "someone" when
  the server did not say.
- `Resubmitted`, which an "edited" 409 reads as too, says the agent sent a new
  version and offers Reload, which fetches the review again.

## Offline

A load that fails keeps what the screen shows and marks it as not current.
With nothing shown yet, the cached copy shows, with its fetch time. When the
network comes back the screen loads once more. A load that fails with nothing
saved shows the offline notice, "nothing is saved on this device yet", even
when the device is online and the server refused or failed: the screen tells
only whether it has a copy to show, not why the load failed. A 404 shows
"This review is no longer waiting for you." with nothing of the old review.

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
