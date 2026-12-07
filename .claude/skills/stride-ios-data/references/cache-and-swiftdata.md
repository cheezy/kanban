# Stride iOS data: cache and SwiftData

The offline cache, SwiftData on iOS 17, routes and in-flight state that earlier tasks settled.

## Cache and SwiftData

- StrideKit's `Cache` (W2791) keeps JSON payloads in one generic SwiftData
  entity rather than typed models, so an API change needs no migration; a
  payload a build cannot decode reads as nil and is deleted.
  [docs/ios-cache.md](../../../../docs/ios-cache.md) has the design.
- The app supports iOS 17, so `#Unique`, `#Index`, `ModelContainer.deleteAllData()`,
  `Mutex` and AsyncSequence primary associated types are out without
  `#available`; run the iOS 17.5 iPhone to check the branch that lacks them.
- `ModelContainer` is Sendable and a `ModelContext` is not: open a fresh context
  inside each synchronous actor method and never let it or a model leave. A plain
  actor is used instead of `@ModelActor`, which on iOS 17 runs on the main queue
  when made there.
- Keep `AsyncStream` tests deterministic with `.bufferingNewest(1)`: a source
  that yields several states before the reader starts delivers only the last,
  so drive each change after the reader has taken the previous one. The same
  buffer hides a missing de-duplication: a repeat reported just before a change
  is overwritten either way. Report the repeat alone while the reader waits and
  the change a moment later (W2791's break-it run caught a test that missed this).
- A docs edit is outside `mobile/`, so a task that adds `docs/ios-*.md` runs the
  whole Elixir suite in `after_doing` (see Hook modes in `stride-ios`).
- A child entry is stored only while its parent is cached: `.reviewFile`
  needs `.review(taskID:)`, or `store` throws `parentNotCached`. So a model
  that refreshes the parent (after a 409) stores it before the child, and an
  offline test loads the parent first. Storing the parent under a new
  generation drops its other generations' children (W2797).

- `ReviewContent` is declared `Hashable`, as the review's other value types
  are, so a value type added to it must be `Hashable` too, not just
  `Equatable`; the build fails on `ReviewContent` itself, not on the new type
  (W2801). No route carries it: `AppRoute`'s cases carry a `TaskTarget`
  (`task`), a review's numeric task id (`review`), a goal's numeric id
  (`goal`, since W2806, as `GET /api/me/agents` gives it), a target's
  numeric id (`target`, since W2807, for a target whose row opens, which
  W2808's Target screen shows; W2976 opens it for a read-only viewer too), a `ReviewFileTarget` (`reviewFile`) or a board id and
  optional column (`board`).
- `GET /api/me/targets/:id` answers the owner and, since W2975, a read-only
  viewer (`owner` false), and 404 to anyone else. The screen shows and caches
  any 200, and a viewer's cached copy reopens offline (W2976); until W2976 an
  `owner` false answer was hidden as well, which a viewer would have hit. A
  404 clears what shows and forgets `.target(id:)`; a later failure never
  shows a saved copy (`TargetModel`, W2808). The `Cache`
  actor's methods are synchronous, so a store sent before a later answer's
  forget runs first when both are sent at the same priority, as every call
  from a main-actor model is: no re-forget after a store is needed there. An
  actor runs its jobs by priority, not strictly in the order sent, so calls
  from tasks of different priorities need a re-check after the store.
- Drop work on its way by bumping a session counter that the sending loop
  checks after every `await`, never by only clearing its queue: when the
  action that dropped it can fail (a sign-out the Keychain refuses), the late
  answer then `removeFirst()`s a newer change, or an empty queue, which
  crashes. `SettingsModel.dropPending()` bumps `sendSession`, and
  `changeAfterRefusedSignOut` holds a save across a refused sign-out (W2814).
- A model that keeps several lists apart (the Goals filters) keeps its
  in-flight state apart too: one `isLoadingMore` for every filter let a slow
  Show more on Open hold up Show more on Done. `GoalsModel.loadingMore` is a
  set of filters, and `isLoadingMore` reads the chosen one's (W2810).

## A file picked across two file lists (W2817)

The iPad review workspace shows the spec's file list beside a `DiffModel`.
After a 409 the diff takes the review's new list before the spec reloads, so
a file picked in the spec carries an older `filesVersion` than the diff's and
its index can point at another file. `ReviewWorkspaceModel` remembers the list
the diff was picked from (`pickedFrom`): while the spec still shows that list,
a pick is found in the diff's list by its path; a pick from a list the diff
never saw, such as a newer one after a reload, starts a new diff. The first
version found every pick by path, and "a file of another list starts a new
diff model" failed.

The stride-ios-reviewer then found that `select` wrote `pickedFrom` after
`await diff.show(index:)`. A live update that brought a new list during that
await replaced the diff and noted the new list, and the old pick's answer then
wrote the old version over it, so the next reload of the new list started
again from its first file. `select` now notes the list before it awaits, and
`newListWhileAFileLoads` holds the picked file's request with a `RequestGate`
while the new list lands.

## Late stores and leftover bytes after a decision (W3030)

W2992 forgot a decided review's cached diffs, but its security review left two
gaps. A store that set out before the decision could land after the forget:
the file screen re-stores the review after a 409 (`DiffModel.reloadFiles`),
and a review screen load that set out before the queue was stored after the
queue's answer. And SQLite keeps deleted bytes in free pages of `Cache.store`
and old frames of `Cache.store-wal`.

The first plan put a set-out time in `Cache.Epoch`, read from the cache's
clock. That would break the tests that arm `HeldCacheClock`, whose next clock
read holds: an epoch read would take the hold meant for the store. The cache now
counts moments instead: each `epoch` read and each review forget bumps one
counter, and `store` refuses a review, or one of its files, read before its
forget, or before any queue that did not list it. The records stay in memory,
since only a request already on its way in this process can land late, so the
schema stays `CacheSchemaV1`. A wipe clears them and starts the counter again,
which a test can see only because the counter restarts.

The security review found two gaps in the first version, which kept only
the newest queue and let a review stored again after the queue excuse an older
request. A request that set out before queue Q1 left the review out came back
after a resubmission and queue Q2 listed it again, since only Q2 was checked;
and a file asked for before Q1 was kept once the resubmitted review was stored,
dropping the new files version's files for the decided one's. The cache now
records, when a newer queue lists a review an older one left out, the moment
that older queue set out (`leftOut`), and nothing stored since excuses an older
request: the worst a refusal costs is the offline copy. It also found that a
scrub a reader stopped short was never run again: the cache now owes one
(`scrubOwed`) and runs it at the next store or forget of a review, and a wipe,
which deletes the files, owes none.

The `stride-ios-reviewer`'s round 7 found three more. The debt lived only in
memory, so a quit app forgot it: it is now also an empty `Cache/scrub-owed`
marker, read on first need, written when a scrub is stopped short and removed
when one runs, which a wipe deletes with the stores; a wipe that cannot delete
the folder now owes a scrub instead of clearing the debt first. And a queue
answer older than one already given never reached `leftOut`, both in the cache,
which returned at once, and in `ReviewQueueModel`, which dropped the answer
before the cache saw it: an older queue now records, against the reviews the
newest lists, that it left them out, and removes nothing; the model hands an
answer a newer one overtook, before or after it showed, to
`noteOvertakenQueue(listing:since:)`, keeping W2808's rule that only the shown
answer removes anything. `olderQueueIgnored` had pinned the old "changes
nothing"; it was changed to the new promise and renamed
`olderQueueRemovesNothingButRefuses`. Round 8 found the failed-wipe test
checked only the debt in memory, so a wipe that dropped its marker rewrite
still passed: the test now owes a scrub before the wipe and expects a
relaunched cache to scrub. It also added a test that an overtaken answer at
the server's cap refuses nothing it left out (`droppedFullAnswerRefusesNothing`).
The task review then found `scrubKeepsTheRest` had no break-it, and that it
could not have failed on a scrub that broke the file: the `Cache` keeps its
`ModelContainer` open, so a store unlinked under it still reads back through
the open connection. The test now reads through a relaunched `Cache` too; any
test that proves what a file-level step left behind must read the file afresh.

With the refusal in the cache, `ReviewModel`'s count of forgets, which forgot
the review again after a store a decision overtook (W2808), became redundant
and was removed; `approvalDuringStoreForgets` now guards the cache's refusal.

After a removal of a review the cache runs `StoreScrub`, its own sqlite3
connection to the `WhileUnlocked` store beside SwiftData's: `temp_store =
MEMORY`, `secure_delete = ON`, `wal_checkpoint(TRUNCATE)`, `VACUUM`, and the
checkpoint again, with a short busy timeout, opened without
`SQLITE_OPEN_CREATE` so a missing store stays missing. The checkpoints go
through `sqlite3_wal_checkpoint_v2`, not `PRAGMA wal_checkpoint`: the pragma
answers `SQLITE_OK` through `sqlite3_exec` even when a reader stopped it short
(the busy flag is only in its result row), so `run` would report a clean scrub
while the log still held the bytes (W3030 review). Every step runs even after
one before it was stopped, so a held log still gets the `VACUUM`;
`scrubReportsAHeldLog` holds a read transaction on a second connection and
expects `run` to answer false, then true once it commits, which the pragma
checkpoint fails. Round 2 of the review also found two tests that passed
with their guard removed: a store made with the queue's own epoch, or a
store after a wipe whose moment matched the old queue's, never reached the
guard, so each test now reads its epochs so that only the guard keeps the
review. Round 3 found that three other removals left a review's diffs
behind unscrubbed: the limit's eviction, a new files version dropping the
old files, and a review this build cannot read. All of them now go through
`scrubDiffs(of:)`, which scrubs only for a review or its file. So any new
path that removes a review's rows must call it too. `forgetLeavesNoBytes`
puts a marker in a review file's path (no slash, which `JSONEncoder` escapes)
and checks neither file holds it after the forget.


## A required field and the copies cached before it (W3033)

W3031 added `goals` to the Boards column page and marked it required in the
contract, and W3033 showed each goal's card from it. A column page the app
cached before that update has no `goals`, so the generated decoder refuses it,
and `BoardsModel` reads the cache with `try? cache.cached(...)`: the old copy
reads as nothing saved. Online the column fetches at once and stores the new
shape; offline, until the first fetch after the update, that column shows
Nothing saved rather than old cards without their goal cards. The task took
that, since a goal card cannot be drawn without the goal; a field an old copy
must still show without belongs in the contract as optional instead.
