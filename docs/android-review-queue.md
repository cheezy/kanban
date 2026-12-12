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

Pull to refresh fetches again. A refresh that fails keeps the rows on screen.

On a phone the shell's top bar titles the screen. Beside the rail, as the
AndroidTabletReview board draws it, the queue is a 300 dp column with its own
"Review" title and the waiting count beside it (under it when the title would
not fit), compact `ReviewQueueRow`s divided by lines instead of cards, with one
"All passed" pill for a review whose every section passed and the size label
as a note under the pills, then a divider and the review
workspace, which says "Pick a review to see its spec beside its diff." (a
queue row does not open the [review screen](android-review.md) yet), or the
empty sentence when nothing waits. The shell hides its top
bar on Review's first screen there (`ShellState.titleInPane`).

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
