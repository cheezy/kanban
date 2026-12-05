# Stride iOS data: decisions, API and tests

The decision items' contract shapes, fixtures, models and test traps (the first half of the old Decisions section).

## Decisions

- An item's `details` is an `anyOf` of five shapes, and their optional fields
  let more than one shape decode the same JSON, so pick `value1` to `value5` by
  the item's `kind`, never by the first that is non-nil (W2793).
- A `hook_failed` decision is a goal's `after_goal` attempt (identifier `G…`),
  so View attempt opens the goal; `claim_expired` items may have a null agent,
  and `ready_empty` items have no task, identifier, title or `since` (W2793).
- `approve` and `request_changes` are offered on review items but never shown
  on a Now card; they belong to the review screen, behind Face ID (W2793).
- The fixture's `web_url`s must be on the configured Stride host
  (`www.stridelikeaboss.com`), or `StrideWeb.isStridePage` refuses them and the
  card has no Open on web button; `listMyReviews.json` still names
  `stride.example` (W2794).
- The web pages the app opens in the browser, `StrideWeb.review(taskID:)` and
  `StrideWeb.task(boardID:taskID:)` (`/boards/:id/tasks/:id/edit`), are paths
  the app's associated domains also claim (`KanbanWeb.AppLinksController.components/0`).
  `openURL` on a path the app claims hands the link back to the app, not
  Safari, so both carry `web=1` (`StrideWeb.onWeb`) and the AASA
  components start with `exclude` entries with `"?": {"web": "1"}` for
  `/review`, `/agents`, `/boards/?*` and `/targets/?*`: every claimed path
  needs one, or a `web=1` link to it (which `onWeb` leaves as it is) goes
  back and forth between the app and iOS; W2813's review found `/agents`
  missing. A `*` spans slashes, so the board entry also covers its task and
  goal pages; W2813 dropped separate task and goal entries after a break-it
  showed them redundant. Keep a new
  web page the app opens out of the app the same way, with a test in
  `app_links_controller_test.exs`. The Simulator
  cannot prove it, since universal links need the deployed site; check it on
  a device once the server is deployed (W2802).
- A read-only task (`AppRoute.task(TaskTarget)`) carries the board id with the
  task id, because the web fallback needs both, and `opensAtComments` for a
  mention. A 404 from `GET /api/me/tasks/:id` forgets its cached copy, so it
  never reopens offline (W2802).
- A `hook_failed` card's `task_id` is its goal's id, so View attempt asks
  `getMyGoalAfterGoal` with it. The answer has no output field at all (W2794).
- To test an action's failure, give `FixtureAPI` a `statuses` entry with a
  replaced body that matches that status's schema (a 403 on a comment is
  `PlanRequired`, a 422 on a move is `MeTaskRefusal`); a status without a body
  the schema needs fails to decode and reads as a plain failure. `onSend`
  hears each operation with its request body, so a test can check what was
  sent (W2794).
- `Optional.map` takes no async closure, so collect an optional `HTTPBody`
  with `if let`, not `body.map { try await ... }` (W2794).
- `FixtureAPI` is keyed by operation id alone, so every `getMyReview` answers
  task 4812 whatever id was asked; vary the review in a test with
  `DecisionFixtures.reviewData(editing:)`, which edits the decoded JSON (W2796).
- `GET /api/me/reviews/:task_id` never answers 409; the 409 states come from
  the decision calls, so `ReviewModel.show(_:)` takes a `ReviewConflict` and
  the tests build one directly. An `edited` conflict reads as Resubmitted
  (W2796).
- A file row opens `.reviewFile(ReviewFileTarget)`, which shows `DiffView`
  and pages through the review's other files with a stored diff; a file with
  no stored diff (`index` nil) does not open (`ReviewContent.fileTarget(for:)`,
  W2797).
- Resolve a catalog string in a test with
  `LocalizedStringResource.resolved(in: Locale(identifier: "en"))`, not
  `String(localized:)`, which follows the simulator's language (W2796).
- `FixtureAPI`'s `onRequest` hears each request's headers before an offline
  or unreachable call fails, so a test can read the `Idempotency-Key` of a
  request lost on the way. The test target does not import `HTTPTypes`, so read
  a header with `headers.first { $0.name.canonicalName == "idempotency-key" }`
  in a closure whose types are inferred, and label `onRequest:` explicitly: a
  trailing closure lands on `answering` (W2799).
- To lose exactly one call, have `isOffline` read what `onRequest` recorded:
  `onRequest` runs first, so the last operation heard is the one being sent
  (W2799).
- The approve 422 is a `oneOf` with no discriminator; the generated decoder
  tries `TooLargeForPhone`, `SignatureRejected` and `ApprovalFailed` in turn,
  and each one's `error` enum keeps them apart, so a test body needs the exact
  `error` value (W2799).
- The generator names a schema property `error` as `error`; only Swift
  keywords such as `type` get an underscore (`_type`). A wrong name inside a
  `switch` on an optional enum made Xcode 27.2 report only "failed to produce
  diagnostic for expression" at the `switch`, so when that appears, check each
  member name against the generated type (`MeTaskRefusal.error.value1`, W2805).
- `POST /api/me/tasks` answers 422 with a `ValidationError` (`errors.title`,
  `errors.type`, `errors.board_id`) or a `MeTaskRefusal` (`no_backlog_column`,
  `wip_limit_reached`), 403 with `PlanRequired` or a plain `Forbidden`, and 404
  when the board is not the person's. Show the title's own message under the
  field and drop a board the person can no longer change from the picker
  (`CaptureModel`, W2805).
- Remember a choice across sign-ins only with an epoch: `LastCaptureBoard`
  bumps it on `forget()`, which `AppRouter.follow(_:)` calls, and a save that
  set out before the sign-out passes its starting epoch to `remember(_:since:)`
  and is dropped, as the cache's `since:` is (W2805).
- A load with no answer from the server or the cache is not an empty answer:
  keep `hasAnswer` for a real answer and a separate failure flag, or a sheet
  says "There's no board you can add a task to." to someone whose server was
  only unreachable. Show the offline-with-nothing-saved or couldn't-reach line
  instead, and test the empty case with a list of read-only boards, not with
  `api: nil` (`CaptureModel.loadProblem`, W2805's review).
- Request changes needs no approval key, so `ReviewModel` makes its
  `RequestChangesFlow` from the API alone; a test that expects it off builds
  the model with `api: nil` or a conflict, not by leaving out a signer (W2800).
- Mirror a server-side "blank" rule on the client by Unicode properties, not
  by `trimmingCharacters`: the server's `[\s\p{Z}\p{Cc}\p{Cf}\p{M}]` is
  `isWhitespace` plus the space, line and paragraph separator, control, format
  and mark general categories, so a zero-width space, a lone combining accent
  or a BOM keeps Send off, as the server would refuse it (W2800).
- A pitfalls verdict has no tile, but its note is still a finding the
  Request changes sheet offers, so `ReviewContent` keeps every failed verdict's
  note in `findings`, while `tiles` keeps only the four (W2800).
- `HeardRequests` and `RequestGate` in `StrideTests/Support` replace the
  copies a decision test once kept private; give a new decision's tests a
  file-private extension for its own operation's keys rather than copying
  them again (W2800).
- A `JSONSerialization` body built in a test crashes on a Swift `Optional`
  boxed as `Any`; write a verdict's note as a `String`, or `NSNull()` for null
  (W2800).
- A weak-self closure that returns an optional must not read
  `self?.f() ?? fallback`: the optional chain flattens, so f's own nil (a send
  that went through) becomes the fallback. Write `guard let self else
  { return fallback }; return await self.f()` (W2800).
- A test body for a documented error status must match the contract's schema
  for it (a 403 is `PlanRequired`): the client refuses a body it cannot
  decode, and the flow then reads the answer as failed (W2800).
- The other side of that: where the contract documents a 403 as
  `PlanRequired` alone (approval_challenge, approve, request_changes), a 403
  with any other body, or with HTML from a proxy, never reaches the
  `.forbidden` case. The generated client decodes the body before it answers
  and throws a `ClientError` whose `response` is the 403, so the flow caught
  it as failed. W2969 reads `plan_required` from `.forbidden` (as
  `planRequired`, with the plans link) and any thrown 403 through
  `CallFailure.isForbidden` (as Not allowed); test both bodies, the second as
  an unreadable one too.
- A status the server sends as an `anyOf` of a known enum and a plain string
  (`MeTarget.status`) decodes the known values into `value1` and anything
  else into `value2`; read `value1`, then `value2` through the app's own
  enum, and show a value neither knows as "Unknown status" rather than a
  guess (`TargetRow`, W2807). Never work a status out from the dates or
  counts: the server's is the one the web shows.
- An API calendar date ("2026-12-15") is no instant: read it with
  `Date.ISO8601FormatStyle(timeZone: .gmt).year().month().day()` and format
  it with the style's `timeZone` set to `.gmt`, or a device west of UTC
  shows the day before (W2807).
- A side of a tab with its own request (Targets on the Agents tab) gets its
  own model with its own request and session counters, held by the tab's
  model so `forget()` reaches it; the tab's pull to refresh and offline
  banner follow the side that shows (`AgentsModel.refresh`, `sideBanner`,
  W2807).
- A review that answers 404 on a reload keeps the `content` it showed, behind
  the unavailable state, and `ReviewModel.canAct` read only `content != nil`.
  So after a review went while the device was offline, `canApprove` and
  `canRequestChanges` stayed true: the screen drew no buttons, but the
  keyboard shortcuts A and R (`ReviewModel+Shortcuts.swift`) still reached
  both. `canAct` now also needs `!isUnavailable`, as `canOpenOnWeb` and the
  workspace's `canPage` (F) do, and the reload's 404 always closes an open
  Request changes sheet, whose Send would otherwise answer "failed" for
  ever. Found by the Swift review of
  `ReviewConnectivityTests.cameBackToADecidedReview`, which now asserts each
  gate and the sheet, with `ReviewCommandsTests.workspaceStopsPagingAGoneReview`
  for F (W2821). When a model gains a state that hides what it shows, add
  that state to every `can…` gate, not only to `state`.
