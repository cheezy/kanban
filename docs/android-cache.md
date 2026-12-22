# Android Cache

This document is for contributors who work on the native Android app in
`mobile/android`. It describes `Cache` in core:data: what it keeps, where, how
each entry carries the time it was fetched for the offline banner, and when it
is wiped. `Connectivity`, which says whether the device is online, is described
at the end. The design is section 11 of the
[Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), and the iOS app's
cache, which this one follows, is in [iOS Cache](ios-cache.md).

## What it keeps

The cache keeps each response as JSON encoded from its generated core:network
type, keyed by the kind and the API's id, with the time it was fetched. It is
not the API's own JSON: fields the type does not know are not kept, so a build
whose type no longer decodes a stored response drops it. A `CacheKey` names the
response and the type it decodes to. `notificationSettings`, which the app's
tests store, is public so far. Each other key, `forgetReview` and `Connectivity`'s `states`
and `stateIn` stay `internal` to core:data until code in another module first
uses them, as the task that builds their screen will:

| Key | Response | How many |
|---|---|---|
| `CacheKey.decisions` | `GET /api/me/decisions` | one |
| `CacheKey.reviewQueue` | `GET /api/me/reviews` | one |
| `CacheKey.review(taskId)` | `GET /api/me/reviews/{task_id}` | the last 20 opened |
| `CacheKey.reviewFile(taskId, index, filesVersion)` | `GET /api/me/reviews/{task_id}/files/{index}` | as long as its review is kept |
| `CacheKey.task(taskId)` | `GET /api/me/tasks/{id}` | the last 20 opened |
| `CacheKey.boards` | `GET /api/me/boards` | one |
| `CacheKey.boardColumn(boardId, column)` | the first page of `GET /api/me/boards/{id}/columns/{name}` | the last 20 read |
| `CacheKey.agents` | `GET /api/me/agents` | one |
| `CacheKey.targets` | `GET /api/me/targets` | one |
| `CacheKey.target(id)` | `GET /api/me/targets/{id}` | the last 20 opened |
| `CacheKey.goal(id)` | `GET /api/me/goals/{id}` | the last 20 opened |
| `CacheKey.goals(filter)` | the first page of `GET /api/me/goals` for one filter | one for each filter |
| `CacheKey.notificationSettings` | `GET /api/me/notification_settings` | one |
| `CacheKey.me` | `GET /api/me` | one |
| `CacheKey.captureBoard` | the id of the board New task last saved to, after a `POST /api/me/tasks` the server took ([Android New task](android-capture.md)) | one |

- **The limit.** Storing an entry of a limited kind drops the least recently
  fetched entries of that kind past the newest 20, never the one just stored,
  even when the clock has gone back, and drops their children with them.
- **Children go with their parent.** A review's file can be stored only while
  its review is cached (`CacheException.ParentNotCached` otherwise), and it
  goes when its review is evicted or forgotten. The files version is part of a
  file's key, so storing a file of one files version drops the review's files
  of the others.
- **One row per response.** The payload and its fetch time are one Room row in
  the `cache_entry` table, written in one transaction, so a reader sees either
  the whole old response or the whole new one.

## Reading and storing

```kotlin
val epoch = cache.epoch()
val decisions = api.listMyDecisions()
cache.store(decisions, CacheKey.decisions, epoch)

cache.cached(CacheKey.decisions)?.let { cached ->
    // cached.value, and cached.fetchedAt for the offline banner
}
```

`cached` returns null when nothing is cached, and also when the row was
written by a build that encoded the response differently or holds a date this
build cannot read; that row is deleted and the response is fetched again. Read
`epoch()` before asking the API and pass it to `store`: when the cache was
wiped while the answer was on its way, `store` throws
`CacheException.Superseded` and keeps nothing, so a sign-out cannot be undone
by a late answer.

The fetch time comes with each read as `Cached.fetchedAt`, not as a flow of
its own: a screen's view model puts the value and its fetch time in the
screen's `UiState` together, which it exposes as a `StateFlow`, so the banner
and the content it dates never disagree.

The app's one `Cache` is built by `DataModule` in `:app`. Its queries run on a
dispatcher of its own, one thread of `Dispatchers.IO` apart from the API
client's: a refused refresh wipes the cache while the client's threads wait
for that refresh, so a cache sharing them could wait for ever. Every call takes
one lock, so a store, a read and a wipe never overlap. The home screen
widget reads the decisions through this same `Cache` and stores nothing in it
(`waitingDecisions`, [Android Widget](android-widget.md)): it runs in the app's
process, so the lock keeps its reads apart from the app's stores.

`DecisionRepository` in core:data is the first reader: it keeps
`CacheKey.decisions` for the Now screen, storing an answer only after the
screen showed it and each `me:inbox` push
([Android Now](android-now.md)). `ReviewQueueRepository` keeps
`CacheKey.reviewQueue` the same way for the Review queue,
`AgentRepository` keeps `CacheKey.agents` for the Agents screen,
`TargetRepository` keeps `CacheKey.targets` for its Targets side,
`GoalListRepository` keeps `CacheKey.goals(filter)` for its Goals side, the
first page of each filter,
`TargetDetailRepository` keeps `CacheKey.target` for the Target screen, and
`GoalDetailRepository` keeps `CacheKey.goal` for the Goal screen, the last 20
goals opened
([Android Agents](android-agents.md)).

## Where it lives

The cache is the Room database `stride-cache.db` (`Cache.DATABASE_NAME`) in
the app's private `databases/` folder, which no other app can read. The data
extraction rules and the backup rules leave the database and its `-journal`,
`-wal` and `-shm` files out of cloud backup and device transfer
(`BackupRulesTest`). Nothing is opened or written until the first call, so a
fresh launch stores nothing (`SmokeTest`).

## Versions and damage

The schema is version 1 of `StrideDatabase`, exported to
`core/data/schemas/` by the `stride.android.room` convention plugin. Everything
in the cache can be fetched again, so a schema change needs no migration: Room
drops the tables and starts again for a newer or an older version. When the
file cannot be opened because it is damaged, or holds a schema Room cannot
vouch for, the cache deletes it and starts again. A file that is there but
cannot be opened for any other reason, such as a full disk, is never reset: the
call throws `CacheException.Unavailable` and the file is opened again at the
next call.

## Forgetting

`forgetReview(taskId)` removes a review and its files, and refuses, as
`Superseded`, any store of that review or its files whose epoch was read
before the forget. A load that set out after the forget, as a resubmission's
does, is kept. These records live in memory: a late answer can only come from
a request on its way in this process. A wipe clears them.

Android builds SQLite with `secure_delete` on, so it overwrites what it
deletes, but a write-ahead log can still hold an older copy. After a review or
its files leave the cache (forgotten, evicted, an older files version, or a
review this build cannot read) the cache scrubs the file through `StoreScrub`:
it checkpoints and truncates the log, rebuilds the file with `VACUUM`, which
also clears what a connection without `secure_delete` left, and truncates the
log again. Every step runs even after one that was held. A scrub that stops
short, as when another connection holds the file, is owed: an empty `stride-cache.scrub-owed` marker in the app's no-backup
folder records it across launches, and the next store or forget of a review
pays it. A scrub never fails the call that started it.

`forgetTask(taskId)` removes a task a 404 said is gone and refuses, in the
same way, any store of it whose epoch was read before the forget, so a gone
task does not reopen offline ([Android Task](android-task.md)). A task holds no
code, so its removal pays no scrub, and its text can stay in the file's free
pages until a later scrub or wipe.

`forgetTarget(targetId)` removes a target a 404 said the person may not view,
on the same terms ([Android Agents](android-agents.md#the-target-screen)), and
`forgetGoal(goalId)` a goal a 404 said is gone, as an archived one is
([Android Agents](android-agents.md#the-goal-screen)). When the database cannot
be opened as a task, a target or a goal is forgotten, the entry
reads as missing from then on, and the next read of it that opens the database
removes its row. `OwedRemovals` keeps that record in memory and in
`stride-cache.removals-owed` in the app's no-backup folder, one entry id a
line, so it holds at the next launch too; a store of the entry that set out
later, or a wipe, ends it, and the file goes with the last id. When neither the
row nor that file can be written, as on a full disk, the forget deletes the
whole database file: all of it can be fetched again, and a refused entry must
not come back.

`forgetBoard(boardId)` removes a board a column's 404, with the boards list
no longer holding it, said is no longer the person's: each of its cached
columns, and its row in the cached boards list, which keeps its fetch time.
It refuses, in the same way, any store of those columns or of the boards
list whose epoch was read before the forget, so a
list that set out earlier never brings the board back offline
([Android Boards](android-boards.md)).

`forgetReviews(notIn, since)` prunes by the review queue, as the iOS cache
does: it removes each cached review, with its files, whose task the queue
that set out at `since` no longer lists, unless that review was stored with a
later epoch. A queue older than one already given removes nothing, and
`noteOvertakenQueue` records a queue a newer answer overtook before it showed.
From then on a store of a review a newer queue left out, from a request that
set out before that queue, is refused as `Superseded`. `ReviewQueueRepository`
skips the prune when the queue holds 100 reviews, the server's limit, since a
full queue may leave out reviews still waiting
([Android Review Queue](android-review-queue.md)).

## Wiping

`wipe()` deletes the database file and moves the epoch on. It runs:

- on a refused refresh, through `CacheCleanup`, which `DataModule` binds into
  the `SessionCleanup` set the refresh runs, beside the push registration's
  `PushCleanup`;
- before each new sign-in is saved, through `CacheWipingSignInStore`, so a
  person who signs in after another starts with an empty cache; when the wipe
  fails, the sign-in is not saved;
- each time `CacheWipingSignInStore.signedIn` says signed out, as at a launch
  that starts signed out, so what a failed sign-out left behind does not stay
  until the next sign-in; a wipe that fails there still says signed out;
- on Sign out of this device, through `StoredDeviceSession`, before the tokens
  are cleared ([Android Settings](android-settings.md#sign-out-of-this-device)).

A wipe that cannot delete the file clears every row and scrubs the file
instead. One that can do neither throws `CacheException.Unavailable` and owes
a scrub; the epoch has still moved on, so no earlier answer is stored.

## Connectivity

`Connectivity.states` is a `Flow` of `ConnectivityState`, `Online` or
`Offline`, from the system's default network: online while it has the
internet capability, offline when it is lost. It gives the state now and then
each change, never the same state twice in a row, and keeps only the newest
for a slow collector. Stopping the collection unregisters the callback.
`stateIn(scope)` shares it as a `StateFlow` that starts from the state now.

While offline a screen shows the offline banner with the cached response's
`fetchedAt` and disables the actions that need a connection; nothing is
queued.

## Testing it

core:data's JVM tests run on Robolectric against a real database file:

- `CacheTest`: storing and reading with the fetch time, the limit and
  eviction, files going with their review, forgetting, refusals after a wipe
  or a forget, entries that no longer decode, and a store queued on the
  cache's lock behind a wipe refused. A read never sees half a write: each
  response is one row, which SQLite writes in one transaction.
- `CacheLimitTest`: each kind's limit, one row per kind.
- `CacheQueueTest`: pruning by the review queue, a full or older queue that
  removes nothing, a review stored after the queue kept, and a late store of a
  review a newer queue left out refused.
- `CacheTargetTest`: a target forgotten, its older answers refused, and a
  removal the shut database missed, owed at the next launch until it is paid.
- `CacheGoalTest`: the last 20 goals kept, a goal forgotten alone, its older
  answers refused, and a removal the shut database missed.
- `CacheRecoveryTest`: damaged, foreign and newer files reset (a newer file's
  own tables dropped too), an unopenable file kept, an open cancelled passed
  on, wipes that cannot delete, and scrubs, owed and paid, that leave no byte
  of a forgotten review in the file or its log.
- `OpenFailureTest` and `StoreScrubTest`: which open failures reset, a
  rebuild that clears what a connection without `secure_delete` left, and a
  scrub held short.
- `CacheSessionTest`: the refused-refresh cleanup, the sign-in wipe and the
  wipe on reading signed out.
- `ConnectivityTest`: the states through Robolectric's `ConnectivityManager`,
  and the state flow's five seconds of listening after its last collector
  stops.

`AppGraphTest` in `:app` checks the wiring: a refused refresh through the real
API client wipes the injected cache, and the cache runs while every client
thread is busy.
