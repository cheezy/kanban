---
name: stride-ios-data
description: Use with stride-ios when a Stride iOS change touches the approval key, the offline cache or SwiftData, live updates, or a decision flow (approve, request changes): what earlier tasks decided and the traps they found.
---

# Stride iOS: data, approvals and decisions

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Add a lesson
from this topic here, as one or two plain sentences with the task id, in the
same task that teaches it.

## Approval key

- The key is made at sign-in (W2786) and its public half (65-byte X9.63 point,
  unpadded base64url, 87 characters) goes only with the token exchange's
  `approval_public_key`; `PUT /api/me/devices/current` takes no key. So a new
  key always means a new sign-in, which `ApprovalSigner` asks for through
  `ApprovalKeyRegistering` (W2798).
- The signing string is `Kanban.Reviews.ApprovalSignature`'s five lines
  (`stride-approval-v1`, nonce, task id, `review_requested_at` verbatim or empty,
  `approve`), with no trailing line feed. The signature is CryptoKit's
  `derRepresentation` in unpadded base64url; the server refuses the raw r and s.
  `test/kanban/reviews/approval_test.exs` and the OpenAPI challenge description
  have strings to test against; no fixed key and signature vector exists, so
  verify with the public key instead.
- With `.biometryCurrentSet` `.or` `.devicePasscode` the passcode branch may keep
  the key working after a new face is enrolled, so the signer compares the
  enrolment hash stored with the key (`BiometryState`) before it asks. Treat an
  unknown state (lockout, Face ID off for the app) as no change.
- StrideKit has no strings of its own: user-visible text such as the Face ID
  reason ("Approve W2701") is passed in from the app.
- Face ID needs `NSFaceIDUsageDescription` in the app's Info.plist, or iOS
  refuses it to the app: the enrolment then reads as unknown and approvals fall
  back to the passcode, which no simulator test can show. It is the `mobile`
  string `info_plist_face_id_usage`, translated through `InfoPlist.xcstrings`,
  with its English value in `project.yml` (W2798's review found it missing).
  To test that the Info.plist has a key, read `Bundle.main.infoDictionary`, never
  `object(forInfoDictionaryKey:)`: the latter answers from `InfoPlist.strings`
  even when the built Info.plist lacks the key, so its test passed with the key
  removed (W2798's break-it). After a `project.yml` break, check the built
  `Stride.app/Info.plist` with `PlistBuddy` to see that the break took.
- One approval asks for at most one new sign-in: a key the signer has just made
  that the enclave refuses is an error, not a reason to sign in again (W2798).
- Map an error from opening the Secure Enclave key or signing with it through
  `ApprovalUnlockError(keyError:)`, not `try?`: the enclave can show its own
  passcode sheet, and closing it is a cancel, not an unusable key (W2798).
  That cancel can arrive as a CryptoTokenKit `TKError(.canceledByUser)` rather
  than an `LAError`, and `LAError.invalidContext` there is a failed unlock, not
  a bad key; only other errors replace the key. Confirm the real error type on a
  device when the approval flow is first tried there (W2798 round 2).
- Break-it records go with every test a fix adds or changes, not only the
  first round's, and each break is in product code: a break in a test helper
  (such as `Data+Base64URLDecoding.swift`) does not show the test catches
  anything (W2798 round 2).
- A Secure Enclave or `LAContext` path cannot run in a unit test: put it behind
  a small protocol (`ApprovalKeyUnlocking`) with an actor fake, and test the
  `LAError` mapping and the enrolment rules as pure functions.
- The approve body must carry the `review_requested_at` key, but the generated
  encoder drops a nil `Date`, so a review without the stamp gets a 400. Every
  task entering Review is stamped (`positioning.ex`), so W2799 left it as a
  known gap; fix it in the contract (a nullable string) if it ever bites.
- Resend an approval only when the request never reached the server:
  `CallFailure.isTransport(error)` unwraps a `ClientError` to its `URLError`.
  Send the same key and the same body once, then fail; a new tap starts from a
  new challenge (W2799).
- A new key's sign-in for an approval runs through `SignInKeyRegistrar`, which
  shares `OAuthSignIn.run` with the Sign in screen; a cancel is `false`, not an
  error, and the stub web authenticator's `deny` is a cancel too (W2799).
- `-StrideStubApproval match|nomatch|passcode` stands in for Face ID in a
  debug build; a stub sign-in defaults to `match`, so a UI test that needs a
  live Approve needs no extra argument. `passcode` throws `passcodeNotSet`, the
  one way a UI test can show the approve problem notice. A stub must do what
  the real signer does before its answer: `nomatch` fetches the challenge
  first, as `ApprovalSigner` does before Face ID, or a test pins the stub's
  behaviour instead of the app's (W2799).
- Test what a request carries, not only that it was sent: the fixtures accept
  any body, so a dropped `review_fingerprint` passed every test until
  `ApproveFlowTests.requestBodies` decoded the bodies. `FixtureAPI`'s
  `onRequest` hears each body before an offline failure, so a resend can be
  compared byte for byte. Compare a nonce or signature into a `Bool` before
  `#expect`, so a failure never prints it (W2799).
- Check a count with `try #require` before indexing the array it counts.
  `#expect(keys.count == 2)` then `keys[1]` passes on the real code, but a
  break that sends once crashes the test host with "Index out of range"; the
  run restarts, skips the rest of the suite and prints a passing total for
  what is left (W2799).
- Once approved, the review screen asks nothing more (a refresh or reconnect
  would turn the toast into "gone") and `Cache.forget` drops its cached copy,
  so it never reopens offline as still waiting (W2799).
- Stopping new loads is not enough after a decision: a load already on its
  way lands afterwards, and a 404 then hides the toast or a 200 caches the
  review again. Move the shown-request number past it (`shownRequest =
  requests`) when the decision lands. To test such a race deterministically,
  hold the request with `FixtureAPI`'s async `hold` until the decision is
  done, as `ApproveFlowTests.loadOnItsWay` does, never with a sleep (W2799).
- `FixtureAPI` calls `answering` after `hold` returns, so a held call that
  picks its answer by a call count reads the count as it is when it is let
  go, not when it was sent. W2807's older-answer test gave both loads the
  newer answer that way and passed with its guard removed. Count answers
  instead, or choose in `hold` and keep the choice (W2807's break-it).

## Cache and SwiftData

- StrideKit's `Cache` (W2791) keeps JSON payloads in one generic SwiftData
  entity rather than typed models, so an API change needs no migration; a
  payload a build cannot decode reads as nil and is deleted.
  [docs/ios-cache.md](../../../docs/ios-cache.md) has the design.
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
  numeric id (`target`, since W2807, for an owned target only, which W2808's
  Target screen shows), a `ReviewFileTarget` (`reviewFile`) or a board id and
  optional column (`board`).
- `GET /api/me/targets/:id` answers 404 to anyone but the owner. A 404, or an
  answer whose `owner` is false, clears what shows and forgets
  `.target(id:)`; a later failure never shows a saved copy, and a cached copy
  whose `owner` is false is never shown (`TargetModel`, W2808). The `Cache`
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

## Live updates

- The socket token from `POST /api/me/socket_token` works for one connect and
  60 seconds, so `LiveChannel` builds a new SwiftPhoenixClient `Socket` for each
  connect and lets the library reconnect nothing: its own reconnect resends the
  used token and is refused with a bare 403 (W2792).
- A revoke closes the socket with a plain 1000 and no message, so a client
  cannot tell it from a drop; it shows only when the next token request fails
  as `signedOut` (W2792).
- Test an actor that runs its own loop through injected closures (token, connect,
  pause, sign-out) and a fake connection the test sends events on, then wait
  with `eventually` from `FakeLiveServer.swift`, which polls every 10 ms, rather
  than sleeping a fixed time (W2792).
- SwiftPhoenixClient's `Message.payload` for a `phx_reply` is already the
  reply's `response`, so a join refusal's reason is `payload["reason"]`, not
  `payload["response"]["reason"]`. Test the socket code through the `Socket`
  initialiser's `transport:` closure with a fake `PhoenixTransport` that answers
  through its delegate with JSON arrays, not by mocking the library (W2792).
- An actor that keeps the last state it was sent (here `LiveChannel.latest`)
  must drop it on a sign-out, or the next person's first listener gets the last
  person's data; the review flagged it as a security finding (W2792).
- `listMyDecisions`'s items carry `summary` as an object; to make a second,
  different state from the fixture change `since` with `FixtureChange.firstItem`
  (W2792).
- A screen that both fetches and follows a channel needs a version counter: a
  fetch that set out before a live list arrived must not replace it, and a
  session counter drops anything that set out before a sign-out (`NowModel`,
  W2793).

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
- A ternary that picks a label, a hint or a disabled state from model fields
  is a decision, and the review counts it as logic in the view: expose the
  result from the model (`dismissLabel`, `saveHint`, `canPickBoard`,
  `boardValue`) and unit-test it (W2805's review, as W2802's). So is a
  comparison passed to a row (`isSelected: model.chosenMode == mode`) and a
  URL built from a UIKit constant (`openNotificationSettingsURLString`):
  `SettingsModel.isChosen(_:)` and `systemSettingsURL` (W2814's review).
- To show a screen offline in a UI test, start the stub sign-in with a
  stub that passes `Connectivity.offline` to the `AppRouter`
  (`-StrideStubCapture offline`, W2805); StrideKit's `Connectivity` has no
  other public way to fake the connection.
- A `NavigationStack` destination that replaces the last route with another
  of the same case at the same depth (Review's Next) keeps the old view's
  identity, so its `State(initialValue:)` model and everything shown from it
  stay. Key such a destination with `.id(<route's id>)`; a unit test of the
  router's path cannot see this, only a UI test can (W2799).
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
- Present a sheet that a model owns with `.sheet(item: $model.changesSheet)`
  on the `@State` model, the sheet's model `Identifiable` through a stored
  `UUID`; the Cancel button's `dismiss()` sets the item to nil, and the model
  closes it on success by setting it to nil itself (W2800).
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
- Before adding a pair to `SharedViewAccessibilityTests.textPairs`, check
  that it is not there already: ink3 and ink2 on surface are listed, and the
  diff loop pairs every highlight ink, strideOrangeInk among them, with
  surface on a context line (W2800).
- Never show a disabled control with `.opacity`: the audit fails its faded
  text (a sheet's Send at 0.4 did on the iPad). Draw it in `ink3`, as the
  design's `.btn[disabled]` does (W2800).
- `.buttonStyle(.plain)` fades a disabled label by itself, so an `ink3`
  foreground still fails the audit there (ink3 on surface is 5.49:1 in light
  and 8.16:1 in dark before the fade). Give a text button that can be off
  `NavButtonStyle` (a sheet's Cancel and Send) or `ChipButtonStyle` (a chip);
  both read `isEnabled` and draw ink3 without fading.
  `SharedViewSnapshotTests.disabledButtonsReadInInk3` pins it (W2800).
- An iPad's form sheet is 660 points high in an 1180-point screen, so at
  the largest text a sheet's lower content scrolls past its edge, and the
  audit judges it against the dimmed screen behind and fails its contrast.
  Ignore it with `isPastSheetEdge`, which applies on an iPad only, then drag
  the sheet in its side margin (a text field covering the middle scrolls on
  its own) until each later part, down to the last line, is inside the
  sheet's frame, and audit at each stop, so no row past the edge goes
  unaudited; any sheet audit on an iPad also needs `isBehindFormSheet`
  (W2800). Gate every device-specific filter to its idiom, or it hides the
  same issue on the phones, where nothing explains it.
- Never put `.lineLimit(1)` on server text a person must read, such as a
  task title: the Dynamic Type audit grows it and reports "Text clipped".
  An iPad's wider sheet hid it, and both iPhones (27.2 and 26.4) failed.
  Let it wrap with `.fixedSize(horizontal: false, vertical: true)` and stack
  it under its identifier at the accessibility sizes through `AnyLayout`
  (W2800, `RequestChangesSheet.task`).
- Two nav buttons sharing a row can break a word on an iPhone at the largest
  text even where the iPad fits them: German "Abbrechen" beside "Senden"
  split as "Abbrech / en" on the iPhone 18 Pro at AX XXXL, and the audit did
  not catch it. At the accessibility sizes give each button its own line,
  and pin it in the UI test by asserting the buttons are stacked and their
  heights match, since a broken word adds a line (W2800). Look at every
  sheet on a phone in German at the largest size, not only on the iPad.
- Fix an audit failure in the app rather than filtering it, even one that
  is older than the task, and even one in system UI the app brought up. A
  sheet that focused its field on opening brought the keyboard up, and the
  iOS 26.4 audit on an iPad failed the empty slots of its suggestion bar
  ("Element has no description", type Other, 172x49, in
  `SystemInputAssistantView`); the fix was to stop focusing the field, which
  the design never drew and which also spares VoiceOver a jump into the
  editor. The Review queue's "3 waiting" failed contrast there on main too,
  in ink-3 and still in ink-2 (11:1), while the Now header's "4 waiting on
  you · 3 tasks held up", in the same style and place, passed: the iOS 26
  iPad audit misjudges a very short run of thin glyphs. A brighter ink did
  not fix it; the Now header's longer string "3 waiting on you" did, and the
  two headers now read alike (W2800). Compare a failing text with a passing
  one in the same style before changing its colour.
- To find such a failure's element, print each unignored issue and dump
  `XCUIApplication().debugDescription` at the first one, in the scratch copy;
  an element with no identifier is found by its frame in the dump.
- The audit's failure says only "Contrast failed", with no element. To find
  it, wrap the issue handler in the scratch copy's `AccessibilityAudit.swift`
  to print each unignored issue's `element?.identifier`, label and frame,
  and run that one test there (W2800).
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

## Widget

- The widget reads only: `DecisionsWidgetLoader` asks `SignInChecking` first,
  so a signed-out device never shows a list a wipe has not reached, then
  `GroupDecisionsReader`, which opens a fresh `Cache` for every read since a
  wipe deletes the store files. A Keychain or cache read that fails (before
  the first unlock, or a target without the app group) is `unavailable`, the
  title alone, never `signedOut` (W2815).
- `/api/me/decisions` does not say whether the Organization hides titles, so
  the widget keeps no title for anyone (`DecisionsWidgetRow` has no title
  field). If a later contract adds the flag, the widget still needs none.
- Only the app writes the cache, so the service extension's widget reload on
  a push re-reads the list the app last stored; the widget shows the new
  decision once the app has fetched it. `NowModel` reloads after a store that
  succeeded, and `SignInModel` after every sign-in change, once the wipe has
  run (W2815).
- A row's tap is a `stride-widget://decision` address carrying the decision's
  push keys, so `Route(url:)` and `Route(push:)` agree; `rowLinks` checks
  each kind against the push route (W2815).
- A process that needs only whether a sign-in is stored asks the Keychain
  whether the item is there, with no `kSecReturnData` (`AuthStore.pairExists`
  through `KeychainClient.exists`), never `read() != nil`, which decodes the
  token pair in the widget's process. Test it with an item that is not a
  pair and `copyData` refused, which still reads as signed in (W2815's
  review).
- Choosing the widget's face with `family == .systemMedium` in the view is
  logic the review counts: map the family in a type
  (`DecisionsWidgetSize(family:)`) and test each size (W2815's review).
- A push reloads the widget but cannot fetch the list: an extension must not
  use the API client, and only the app writes the cache. Showing a decision
  before the app opens needs a background fetch in the app (W2815's review).

## Push registration

- `PushRegistration` (StrideKit, an actor) keeps a SHA256 digest of
  "environment:hex" in `PushTokenMemory`, never the token, and records it
  only after a 200 whose session still matches, so `forget()` on a sign-out
  drops an answer on its way. `follow(non-shell)` calls `forget()` on every
  sign-out, and Settings' Sign out of this device calls `unregister()`
  before it revokes the device, while the device's token still works
  (W2811, W2814).
- The notification settings PUT refuses quiet hours while the server holds
  no `time_zone` (422), so the prompt sends the device's zone only when the
  GET answered none; the device's locale and zone otherwise travel with the
  sign-in (W2811).
- Format a server's "HH:MM" as a clock time in the zone itself: build the
  date with a gregorian calendar in that zone on a day with no clock change
  and format it with `Date.FormatStyle(date: .omitted, time: .shortened,
  locale:, calendar:, timeZone:)`. A break that formats in UTC shows 16:30
  for 22:00 in Kolkata. The short style drops the hour's leading zero in
  en_GB and German ("7:00"), so expect that, not the artboard's "07:00"
  (W2811).
- An actor's in-flight marker cleared in a `defer` must check the epoch
  too: after a `forget()`, a send from before it otherwise clears the marker
  of the next sign-in's send of the same token, and a third callback sends it
  again (`oldAnswerKeepsNewSend`, found in W2811's skill review).
- Keep a store an actor reads and writes between its guards synchronous
  (`PushTokenMemory` has no `async`): each `await` on it is a suspension a
  sign-out can slip into, between the epoch check and the record. And a
  clear such as `unregister()` must bump the epoch, then wait for every send
  still on its way before sending its own, or an older send lands after the
  clear and puts the token back (`unregisterAfterSend`, W2811's review).
- The app signs out on a refused refresh and cannot clear its push token
  then, since its tokens no longer work, so the server clears it as it
  refuses (`Kanban.Devices.RefreshTokens`, expiry, a disabled account and
  overdue two-factor); the device is not revoked and its refresh token is not
  used up (W2811's review).
- A save that must not overwrite a server value with a device default (the
  push settings' `time_zone`) reads the settings again when no read has
  answered, and saves nothing when that read fails too, rather than guessing
  that the server holds none (`readAgainBeforeSave`, W2811's review).
- The server sets no `aps.category`, so the notification service extension
  gives each push its category from the `kind` beside `aps`; the only count is
  `aps.badge`, and a silent push has no `mutable-content`, so the extension
  never runs for one (W2812).
- `mix ios.lessons` scans `Stride/`, StrideKit's sources and the three test
  folders (`StrideTests`, `StrideKit/Tests`, `StrideUITests`), not `StrideNotificationService/` or `StrideWidgets/`, so keep an
  extension's logic in StrideKit (`NotificationPayload.deliver`, and
  `PendingDelivery` for the handler-once and time-limit path), where the
  lessons and the unit tests reach it, and the extension a thin caller
  (W2812).
- A JSON `true` bridges to an `NSNumber` that `as? Int` reads as 1; refuse a
  Boolean with `CFGetTypeID(n) != CFBooleanGetTypeID()` before taking a count
  from a push (`NotificationPayload`, W2812).

- A tapped push, a widget tap and a link become a `Route` and open only after
  `RouteResolver` asks the server whether they still apply. Ask with the
  endpoint whose 404 means "not for this person" (`getMyReview` for a pending
  review, `getMyTarget` for an owned target): a review push whose review was
  decided opens the read-only task with `alreadyDecided`, while a link to it
  opens the task as any task link does, and a check that cannot reach the
  server opens the screen unchecked. `AppRouter.open(_:)` compares the session
  after the check's `await`, so a check that outlives a sign-out opens nothing;
  `RouteOpeningTests.routeAfterSignOut` holds the check with a semaphore in
  `isOffline` (W2813).

## Settings and sign-out

- `SettingsModel` sends one `PUT /api/me/notification_settings` at a time,
  each built against the server's last answer, and shows that answer with
  the changes still on their way applied (`SettingsChange.applied(to:)`), so two
  quick taps never undo each other and a refused change goes back alone. A
  mode change sends the mode with all eight of its preset's switches, since
  the server changes no switch when the mode is the one it holds (W2814).
- Quiet hours are clock times in the zone the server holds, so a picker reads
  and writes them in that zone (`.environment(\.timeZone, zone)` on the
  `DatePicker`, `ClockTime(date:in:)`), never the phone's. The server's 422
  for a start equal to its end is on `quiet_end`, and a zone's on
  `time_zone` (W2814).
- `DeviceSignOut` runs `unregister()`, the revoke, `Cache.wipe()` and
  `AuthStore.clear()` in that order and runs the local steps whatever the
  server calls do; offline it skips the server calls, which would only wait
  for a timeout. Only a refused Keychain clear keeps the person signed in, so
  the sheet lets them try again. Test that path with a store whose `clear()`
  throws (`StrideTests/Support/RefusingSignInStore.swift`): the stub's
  `MemorySignInStore` refusal applies to saves, not to clears (W2814).
- Clearing the push token on the server is not enough for a sign-out: the
  clear and the revoke can both fail, and offline neither is sent, so the
  server keeps the token and the service extension would still show its
  pushes. `DeviceSignOut` has iOS drop the token through
  `PushAuthorizing.unregisterForRemoteNotifications()` whatever the server
  answered; the next sign-in's `registerForRemoteNotifications()` gets a
  token again, which `PushRegistration` sends because `forget()` dropped its
  digest. Test each server answer (taken, the revoke refused, both refused)
  and offline, and the next sign-in at the router
  (`NotifyPromptModelTests.signOutThenSignIn`, W2814's review).

