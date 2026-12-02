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
