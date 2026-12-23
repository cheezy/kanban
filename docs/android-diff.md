# Android Diff

The Android app's file screen shows one file of a review's diff. It is the
AndroidDiff board of the Stride Mobile 1.0 design, and a row of the Review
screen's files list opens it ([Android Review](android-review.md)).

## What it shows

`DiffScreen` in `feature:review` draws the file's path, its added and removed
line counts, a flag when the reviewers flagged it, the server's highlighted
lines and the reviewers' notes. A note anchored to a line sits under that line;
a note on the whole file sits above the code. The diff is shown as text only:
nothing in it is run, linked or loaded in a WebView. The bar title is the
file's name, and the back arrow reads Back to the review.

The window keeps `FLAG_SECURE` through `SecureWindow`, as the Review screen
does, so the code stays out of screenshots and the recent apps.

In the tablet's [review workspace](android-review-workspace.md) the same file
stands beside the review's spec instead, paged by a swipe or a row of the
files list, with no Previous, Next or Back.

## Paging

Previous and Next page through the review's files in the Review screen's
order. A fold or an ended process comes back to the page on show (`KeptFile`).
`DiffViewModel` keeps each loaded page, so paging back shows it again
without a fetch. The two buttons sit side by side, and stack under 375 dp or at
200% font scale (`DiffBarLayout`), so their labels keep room to read. F on a
hardware keyboard does what Next does
([keyboard shortcuts](android-review-workspace.md#keyboard-shortcuts)).

## Loading, 409 and offline

`ReviewFileRepository` in `core:data` loads `GET /api/me/reviews/{task_id}/files/{index}`
and keeps the answer in the cache. A 409 means the review's files changed: the
repository reloads the review once and asks again by the file's path, and a
second 409, or a path no longer in the review, shows the file as gone. Offline,
the screen shows the cached copy under the offline banner with its fetch time.

## Tests

- `DiffViewModelTest` covers loading, paging, the 409 states and a rotation.
- `DiffScreenTest` covers the labels, the bar's layouts and what TalkBack reads, on Robolectric.
- `DiffScreenshotTest` shoots the screen in both themes, at 100% and 200%, on the phone and the tablet.
- `ReviewFileRepositoryTest` covers the fetch, the cache and the 409 reload.
- `DiffFileTest` runs the Accessibility Test Framework checks on an emulator while a person pages.
