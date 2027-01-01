# iOS Cache

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes `Cache` in StrideKit: what it keeps, where, how each
entry carries the time it was fetched for the offline banner, and when it is
wiped. `Connectivity`, which says whether the device is online, is described at
the end. The design is section 11 of the
[Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md).

## What it keeps

The cache keeps each response as JSON encoded from its StrideKit type, keyed by
the kind and the API's id, with the time it was stored. It is not the API's own
JSON: fields the type does not know are not kept, so a build whose type no
longer decodes a stored response drops it. A `CacheKey` names the response and
the type it decodes to:

| Key | Response | How many |
|---|---|---|
| `.decisions` | `GET /api/me/decisions` | one |
| `.reviewQueue` | `GET /api/me/reviews`, in the server's order | one |
| `.review(taskID:)` | `GET /api/me/reviews/{task_id}` | the last 20 opened (`Cache.openedLimit`) |
| `.reviewFile(taskID:index:filesVersion:)` | `GET /api/me/reviews/{task_id}/files/{index}` | as long as its review is kept |
| `.task(taskID:)` | `GET /api/me/tasks/{id}` | the last 20 opened (`Cache.openedLimit`) |
| `.boards` | `GET /api/me/boards` | one |
| `.boardColumn(boardID:column:)` | the first page of `GET /api/me/boards/{id}/columns/{name}` | the last 20 read (`Cache.openedLimit`) |
| `.agents` | `GET /api/me/agents`, or the last state the `me:agents` channel sent | one |
| `.targets` | `GET /api/me/targets`, in the server's order | one |
| `.target(id:)` | `GET /api/me/targets/{id}`, forgotten after a 404 | the last 20 opened (`Cache.openedLimit`) |
| `.goal(id:)` | `GET /api/me/goals/{id}`, forgotten after a 404 | the last 20 opened (`Cache.openedLimit`) |
| `.goals(filter:)` | the first page of `GET /api/me/goals` for one filter of the Goals list | one for each of the three filters |
| `.notificationSettings` | `GET /api/me/notification_settings`, or the settings a save answered | one |
| `.me` | `GET /api/me`, for the Settings sheet's person and device | one |

The other kinds section 11 lists are added
with the screens that show them. Add each to
`CacheKind` with its limit and its store, and a `CacheKey` for it.

- **The limit.** Storing a review drops the least recently fetched reviews past
  the newest 20, never the one just stored, even when the clock has gone back.
  Storing a review again makes it the newest.
- **Files go with their review.** A file can be stored only while its review is
  cached (`CacheError.parentNotCached` otherwise), and it goes when its review
  is evicted. The files version is part of a file's key, so a file read from an
  older list is never shown beside a newer review, and storing a file of one
  files version drops the review's files of the others.
- **One row per response.** The payload and its fetch time are one SwiftData
  row, so a reader sees either the whole old response or the whole new one.

## Reading and storing

```swift
let epoch = await cache.epoch
let list = try await api.listMyDecisions().ok.body.json.data
try await cache.store(list, for: .decisions, since: epoch)

if let cached = try await cache.cached(.decisions) {
    // cached.value, and cached.fetchedAt for OfflineBannerContent
}
```

`cached(_:)` returns nil when nothing is cached, and also when the row was
written by a version of the app that encoded the response differently; that row
is deleted and the response is fetched again. Read `epoch` before asking the API
and pass it to `store`: when the cache was wiped while the answer was on its
way, `store` throws `CacheError.superseded` and keeps nothing, so a sign-out
cannot be undone by a late answer.

`StrideApp.cache` is the app's one cache. Only the app stores and wipes; an
extension such as the widget may only read, and opens a fresh `Cache` for each
read, as the widget's `GroupDecisionsReader` does ([iOS Widget](ios-widget.md)). A wipe deletes the store files, so a `Cache` kept open in another process
would go on reading the deleted files and never see what the app stores after
the next sign-in.

## Where it lives

The cache is in the app group container, under `Cache/`, in two SwiftData
stores, one for each Data Protection class:

| Folder | Protection | Holds |
|---|---|---|
| `Cache/AfterFirstUnlock` | `completeUntilFirstUserAuthentication` | the decisions list, which the widget reads while the phone is locked |
| `Cache/WhileUnlocked` | `complete` | everything else, such as reviews and their diffs with code |

Each folder gets its class when it is made, and the store and its journal files
take it from the folder. `Cache/` is excluded from backups. The install marker
beside it is never touched.

A note typed on a review's notification that was not sent is not cached here:
it is the person's own text, not the server's, and has a file of its own
([Replying to a review](ios-push-registration.md#replying-to-a-review)). It goes
when this cache is wiped for a sign-out.

## Versions and damage

The schema is `CacheSchemaV1`, opened through `CacheMigrationPlan`. A change to
the entry adds `CacheSchemaV2` and a stage. When a store cannot be opened, as
after damage or when it comes from a version no stage can bring forward, the
cache deletes that store and starts it again, since everything in it can be
fetched again. A store that is there but cannot be read, as while the phone is
locked, is never reset: the call throws `CacheError.unavailable` and the store is
read again later.

SwiftData's `#Unique`, `#Index` and `deleteAllData()` need iOS 18, and the app
supports iOS 17, so the key is `@Attribute(.unique)` and a wipe deletes the rows
itself.

## Forgetting

`forget(_:)` removes one entry, and a review's files with it, and leaves every
other entry and the wipes `epoch` counts as they are; a key with no entry is
not an error. The
review screen forgets a review once it is approved here, so the approved
review never reopens offline as still waiting, and it drops any load of that
review already on its way, so the answer cannot store it again (W2799).

A review's diffs leave the phone as soon as it no longer waits on the person
(W2992). The review screen forgets the review, and its files with it, when
changes are requested here as well as when it is approved, when the server
answers a load or a decision with 404, and when a decision answers 409 because
the review was decided elsewhere or stopped waiting; a 409 for a resubmission keeps it until the
new version loads in its place. The Review queue calls
`forgetReviews(notIn:since:)` after each answer it shows, with the epoch it
read before it asked, which removes every cached review, and its files, whose
task the queue no longer lists, so a review decided on the web, even while the
phone was offline, goes at the first answer after. It keeps a review stored
with an epoch read after the queue's, which that queue could not list yet, and
a queue of 100, the server's cap, removes nothing, since it may leave pending
reviews out. A queue that a sign-out, or a newer queue, overtook removes
nothing either, though one a newer queue overtook still counts as a queue that
left out the reviews it did not list, unless it holds 100, the server's cap,
which says nothing about the reviews it leaves out. A pending review keeps its cached diffs, still in the
`WhileUnlocked` store.

No answer that set out before a review left the person's hands can bring it
back (W3030). Each read of `epoch` carries a moment, counted in the cache's
own reads and decisions rather than on a clock, and the cache remembers when
each review was forgotten and which reviews the newest queue listed, with the
moment it set out. `store(_:for:since:)` refuses, as `superseded`, a review or
one of its files whose epoch was read before that review was forgotten, or
before any queue that did not list it set out, even after a newer queue lists
it again or the review is stored again, as after a resubmission. So a review screen load, or
the file screen's store of a newer file list after a 409, that set out before
the decision or the queue never stores the review again, however the calls
reach the cache. A load that set out after the decision, as a resubmission's
does, is kept. These records live in memory, not in the store: a late answer
can only come from a request on its way in this process, so a new process has
none to refuse, and the schema stays as it is. A wipe clears them.

Every one of these calls is best effort: a cache that cannot be changed never
holds up a decision or the queue. The diffs are rows of the SwiftData store,
not files of their own, and SQLite does not overwrite what it deletes, so after
`forget(_:)` or `forgetReviews(notIn:since:)` removes a review, and after a
store drops a review past the limit or a review's files of another files
version, or a review this build cannot read goes, the cache scrubs
the `WhileUnlocked` store through its own SQLite connection (`StoreScrub`): it
checkpoints `Cache.store-wal` and truncates it, rebuilds `Cache.store` with
`VACUUM`, which writes only the rows still cached, and truncates the log again,
with `secure_delete` on and its temporary copy kept in memory. The scrub runs
inside the cache's actor, never on the main actor, and is best effort too: a
store that cannot be opened, as while the phone is locked, or that stays busy,
is scrubbed again at the next store or forget of a review, even after the app
was quit, since an empty `Cache/scrub-owed` marker records the debt (each step
still runs after one that was held), and a failed scrub never fails the forget.
A wipe deletes the store files themselves, and the marker with them; a wipe
that cannot delete them owes a scrub.

The phone's copy follows the server's: the server keeps a diff only for a task
that needs review and clears it when the review is decided, as
[diff-contract.md](diff-contract.md#field-location) describes, so a review the
phone forgets has no diff left to load again.

## Wiping

`wipe()` deletes every row, then the `Cache/` folder, and moves `epoch` on.
`SignInModel` calls it each time the stored sign-in says signed out: on a
sign-out (Settings' Sign out of this device also wipes it first, even when
the server cannot be reached, as [iOS Settings](ios-settings.md) says), when the server refuses the device (`AuthStore` clears the pair and
says signed out), and at a launch that starts signed out. A person who signs in
after another therefore starts with an empty cache. A failed wipe is tried again
at the next of these.

## Connectivity

`Connectivity.system.states()` is an `AsyncStream` of `ConnectivityState`,
`.online` or `.offline`, from the system's path monitor. It gives the state now
and then each change, never the same state twice in a row, and keeps only the
newest state for a slow reader. Stopping the loop stops the monitor. Tests pass
their own path source to `Connectivity(source:)`.

While offline a screen shows `OfflineBanner` with the cached response's
`fetchedAt` and disables the actions that need a connection; nothing is queued.

## Testing it

`CacheTests` covers storing and reading with the fetch time, the limits, files
going with their review, forgetting one review and its files, forgetting the
reviews a queue no longer lists while keeping the listed and the newer ones,
a queue older than one already given, or one the queue screen dropped for a
newer answer, removing nothing but still refusing an older load of a review it
left out, a queue from before a wipe changing nothing,
refusing a review or file store that set out before its review was forgotten
or before any queue that left it out, even once a newer queue lists it or it
is stored again, while keeping a resubmission's, scrubbing
the store so a forgotten file's bytes are in neither `Cache.store` nor
`Cache.store-wal` while what is still cached stays readable, scrubbing after
every other removal of a review's diffs and only then, a scrub of a missing
store creating no file, a scrub that a reader holding the log stops short,
which never fails the forget and is run again at the next store or forget of a
review, after a relaunch too, but not after a wipe unless the wipe could not
delete the folder, the system SQLite keeping the scrub's copy in memory,
wiping and the records it clears, a write that set out before a wipe, a second reader during writes, a
damaged store, a store from another schema version, a response this version
cannot read, a store that cannot be read, the protection classes and the app
group container. `ConnectivityTests` covers the changes and stopping the
source, and `SignInModelTests` checks that a sign-out wipes the cache.
`ReviewQueueModelTests`, `ApproveFlowTests` and `RequestChangesModelTests`
check that a decided review's diffs go on approve, request changes, a 404, an
Already decided 409 and a queue that no longer lists it, that a 409 for a
resubmission and a pending review keep them, that a load on its way when the
decision lands never stores the review again, that a file list the file screen
reloads after a 409 that set out before an approval never caches the review,
that a decision landing while a load stores the review, a sign-out and a newer queue each leave the cache
right, that a queue answer a newer one overtook still refuses a load that set
out before it, and that a cache that cannot be changed blocks neither a decision nor
the queue.
