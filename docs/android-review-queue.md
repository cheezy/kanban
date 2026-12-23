# Android Review Queue

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Review destination's queue in
`:feature:review`: where its rows come from, what each row shows, how it stays
current, what it shows offline, and how it prunes the cache. The endpoint is
`GET /api/me/reviews` in the [API reference](api/README.md), the live channel
is in [Android Live Channel](android-live-channel.md), the cache is in
[Android Cache](android-cache.md), and the screen follows the iOS app's review
queue and the AndroidReviewQueue and AndroidTabletReview boards of the Stride
Mobile 1.0 design artifact.

## Where the rows come from

core:data's `ReviewQueueSource` is what the screen reads, and
`ReviewQueueRepository` is the one the app builds (`ReviewModule` in `:app`):

- `load` asks `GET /api/me/reviews` through `StrideApi` and hands the answer
  to the screen, which says whether it showed it. Only an answer the screen
  showed is cached, under the cache epoch read before the request.
- `cached` reads the last queue the cache kept, with its fetch time.
- `inboxChanges` fires for each state `me:inbox` pushes. The queue is fetched
  again each time, never read from the push, which carries decisions rather
  than reviews.
- `reconnects` fires each time the live channel connects again after a drop,
  and `online` is `Connectivity`'s state.

`ReviewQueue.kt` turns the response into `QueuedReview`s, in the server's
order, through the same `DecisionMapping` Now uses, and leaves out a row with
no task or of a kind this app does not know. A failure becomes a
`DecisionError` in the repository, so no client or cache exception reaches
the view model. A debug build's stub sign-in reads the fixtures through
`StubReviewQueue` instead, which keeps nothing.

## What the screen shows

`ReviewQueueViewModel` puts everything in `ReviewQueueUiState`, and
`ReviewQueueScreen` only draws it:

- **The header**: "N waiting on you", the `goal_waiting_on_you` plural, while
  the queue lists at least one review; an empty queue shows no count.
- **Each row**: on a phone a `ReviewQueueCard` from core:designsystem with the task's
  identifier, priority dot, how long it has waited, title, the "holds up"
  pill, the file count (left out when the server could not count the files),
  the agent, the first failed review note and the four verdict pills. A large
  change says "Too large to approve on a phone" when the review offers no
  approve action here, and "Large change" otherwise.
- **Empty**: "No reviews are waiting for you." with the done icon.
- **Loading**: three skeleton cards, read by TalkBack as one loading label.
- **Offline**: the shared offline banner with the cached queue's fetch time
  above the cached rows, or the "nothing saved" notice when the cache holds
  none.

Pull to refresh fetches again, and so does TalkBack's **Reload** action, which
needs no swipe. A refresh that fails keeps the rows on screen.

Over the navigation bar the shell's top bar titles the screen. Beside the rail
(a window of 600 dp and wider, a phone on its side too), as the
AndroidTabletReview board draws it, the queue is a 300 dp column with its own
"Review" title and the waiting count beside it (under it when the title would
not fit), compact `ReviewQueueRow`s divided by lines instead of cards. A row's verdict
pills use the sections' short names, "Acc", "Tst", "Pat", "Sec" and "Pit",
which TalkBack reads with the full name and the verdict ("Patterns failed").
A review whose every section passed, when it has two or more, shows one
"All 4" pill instead, read as "All 4 sections passed". A large change that
the tablet may approve has the note "Approve here, not on a phone" beside
the pills; one that offers neither Approve nor Request changes has no note,
and the phone card marks it "Large change". A review that has waited an hour or more shows its age in the
blocked colour, read as "1 hour, a long wait". The hour is Stride's own
threshold for a stuck agent (`Kanban.Agents.Roster`), and it falls between
the board's 40-minute age in ink and its 2-hour age in red. The phone
card keeps every age in ink, as the AndroidReviewQueue board draws it. The
view model's mapper (`ReviewQueueRow.of`) chooses the note and the tone,
the card's content (`ReviewQueueCardContent.allPassed`) counts the pill, and
the row only draws them. Every verdict pill draws the board's mono 10.5 sp
capitals at 600 (`StrideTextStyles.verdict`). On the phone card the testing
section's pill reads "Tests", as the board draws it (`VerdictSection.pill`),
while the Review screen's tile keeps "Testing" and TalkBack reads "Testing
failed". Beside the queue is the
[review workspace](android-review-workspace.md), which shows the review picked
in it; the picked row is an orange-soft card, read as selected, with no line
under it. The shell hides its top bar over the workspace
(`ShellState.titlesItself`).

On the phone a tap on a card opens the [review screen](android-review.md) over
the queue.

## A late answer never wins

The view model counts requests and sessions. Each load takes the next request
number, and its answer shows only while no later load has started and no
sign-out has come since; a dropped answer is never cached. An answer that set
out before the latest queue answer or decision is refused by the cache too,
so a slow response cannot bring back a review the newer queue left out.

## Pruning the cache

When a queue answer shows, the repository asks the cache to forget each cached
review whose task the queue no longer lists (`Cache.forgetReviews`), unless
that review was stored after the queue set out. A queue of 100 reviews, the
server's limit, prunes nothing, since it may leave out reviews still waiting.
A queue a newer one overtook prunes nothing either, but still refuses a late
store of a review it left out (`Cache.noteOvertakenQueue`).

## How the shell starts it

`MainActivity` hands the view model to `ShellViewModel.follow` as a
`ReviewSession`, beside Now's `NowSession`. The shell calls `start` when it
shows signed in and on each return to the front, and `forget` at Sign in,
which drops any answer still on its way. The source is taken through
`dagger.Lazy`, so a launch that never signs in builds no repository for it.

## Tests

- core:data: `ReviewQueueRepositoryTest` (loading, caching only a shown
  answer, the error mapping, the inbox and reconnect signals, pruning and the
  full queue), `ReviewQueueStatusTest` (each status the contract names, through
  the real client: a 400, a 401 whose refresh is refused, a 403 of each kind, a
  406, a 429, a 426, an empty 200 and an empty queue) and `CacheQueueTest` (the cache's side of pruning and the
  refusals).
- `:feature:review`: `ReviewQueueViewModelTest` (order, a failed
  refresh keeping the list, empty, a late answer, `me:inbox` fetching again
  and offline from the cache), `ReviewQueueScreenTest` (Compose UI tests of
  each state and pull to refresh) and `ReviewQueueScreenshotTest` (each state
  in light and dark, at 100% and 200% in German, on the phone and the tablet).
- `:app`: `ShellViewModelTest` (start and forget), `AppRouterTest` and
  `AppShellTest` (the top bar beside the rail).
