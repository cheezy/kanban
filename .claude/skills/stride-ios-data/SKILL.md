---
name: stride-ios-data
description: Use with stride-ios when a Stride iOS change touches the approval key, the offline cache or SwiftData, live updates, or a decision flow (approve, request changes): what earlier tasks decided and the traps they found.
---

# Stride iOS: data, approvals and decisions

Part of the `stride-ios` skill, split out by topic. Load `stride-ios` first:
it says how a task goes here and names the other topic skills. Read the
checklist below every time; open a reference file when its topic comes up.

## Before you write

**Approval key**
- Make the key at sign-in and send its public half only with the token exchange's `approval_public_key`; a new key always means a new sign-in, asked for through `ApprovalKeyRegistering` (W2786, W2798).
- Build the signing string from `Kanban.Reviews.ApprovalSignature`'s five lines with no trailing line feed, sign with CryptoKit's `derRepresentation` in unpadded base64url, and verify with the public key (W2798).
- Compare the stored enrolment hash (`BiometryState`) before asking Face ID; treat an unknown state as no change (W2798).
- Keep user-visible text out of StrideKit; pass it in from the app (W2798).
- Keep `NSFaceIDUsageDescription` in the Info.plist (`info_plist_face_id_usage`); test it through `Bundle.main.infoDictionary`, and check the built Info.plist with `PlistBuddy` after a `project.yml` break (W2798).
- Ask for at most one new sign-in per approval; a fresh key the enclave refuses is an error (W2798).
- Map enclave errors through `ApprovalUnlockError(keyError:)`, never `try?`; a `TKError(.canceledByUser)` is a cancel and `LAError.invalidContext` a failed unlock, not a bad key (W2798).
- Record a break-it for every test a fix adds or changes, each break in product code, never in a test helper (W2798).
- Put Secure Enclave and `LAContext` paths behind a protocol (`ApprovalKeyUnlocking`) with an actor fake; test the mappings as pure functions (W2798).
- Fix a nil `review_requested_at` in the contract (a nullable string) if it ever causes a 400 (W2799).
- Resend an approval only after a transport failure (`CallFailure.isTransport`), once, with the same key and body (W2799).
- Run a new key's sign-in through `SignInKeyRegistrar`; a cancel, and the stub's `deny`, is `false`, not an error (W2799).
- Make a stub (`-StrideStubApproval`) do what the real signer does before its answer, such as fetching the challenge (W2799).
- Test what a request carries by decoding the bodies, and compare a nonce or signature into a `Bool` before `#expect` (W2799).
- Check a count with `try #require` before indexing the array it counts (W2799).
- After an approval, ask nothing more and `Cache.forget` the review (W2799).
- When a decision lands, move the shown-request number past any load on its way (`shownRequest = requests`) (W2799).
- Test a race by holding the request with `FixtureAPI`'s `hold`; wait for the state itself (a gate, `waitForExistence`, a confirmation), never a sleep (W2799) `lesson:sleep-in-test`
- In a held `FixtureAPI` call, count answers or choose in `hold`; never pick by a call count read in `answering` (W2807).

**Cache and SwiftData**
- Keep cached payloads as JSON in the one generic `Cache` entity, no typed models (W2791).
- Guard `#Unique`, `#Index`, `deleteAllData()`, `Mutex` and AsyncSequence primary associated types with `#available`; run the iOS 17.5 iPhone for the fallback.
- Open a fresh `ModelContext` inside each synchronous actor method and never let it or a model leave; use a plain actor, not `@ModelActor`.
- Drive each `AsyncStream` change only after the reader took the previous one, and report a repeat alone to test de-duplication (W2791).
- Expect the whole Elixir suite in `after_doing` when a task adds `docs/ios-*.md`.
- Store a parent before its child entry; an offline test loads the parent first (W2797).
- Make a value type added to `ReviewContent` `Hashable` (W2801).
- On a target 404, clear the screen and forget `.target(id:)`; show and cache any 200, a read-only viewer's (`owner` false) too, and open a Targets row by `can_open`, falling back to `owner` when it is absent (W2808, W2976).
- Re-check after a store when cache calls come from tasks of different priorities (W2808).
- Drop work on its way by bumping a session counter checked after every `await`, never by only clearing a queue (W2814).
- Keep in-flight state per list when a model keeps several lists (W2810).
- Expect a required field added to a cached response (`goals` on `MeColumnPage`, W3031) to make a copy cached before it fail to decode: `try? cache.cached(...)` reads it as nothing saved, so until the next fetch that column shows Nothing saved offline. Accept that for a new field the screen needs, or make the field optional in the contract when an old copy must still show (W3033).
- After a 409 gives a diff a newer file list than the spec shows, find a file picked in the spec by its path, and only while the spec still shows the list the diff was picked from; a list the diff never saw starts a new diff (`ReviewWorkspaceModel.select`, W2817).
- Record what a pick came from before its `await`, never after: a new list that lands while the file loads would be written over by the old one, and the next reload of the new list would drop the file (`newListWhileAFileLoads`, W2817 review).
- Order a late answer against a decision by a counter the cache bumps on each epoch read and each review forget (`Cache.Epoch.moment`), never by a clock read: a clock read in the epoch getter would take the read `HeldCacheClock` holds; keep such records in memory, since only a request on its way in this process can land late, and scrub the store after a review leaves it (`StoreScrub`), since SQLite keeps deleted bytes in free pages and WAL frames; remember every queue that left a review out (`leftOut`), not only the newest, let nothing stored since excuse an older request, owe a scrub a reader stopped short in a marker that outlives the process, and record a queue answer a newer one overtook (`noteOvertakenQueue`) so its left-out reviews still refuse older loads (W3030 security review, reviewer round 7).

**Live updates**
- Build a new `Socket` for each connect with a fresh token and let the library reconnect nothing (W2792).
- Read a revoke from the next token request failing as `signedOut`, not from the close (W2792).
- Test a looping actor through injected closures and a fake connection, waiting with `eventually`, never a fixed sleep (W2792).
- Read a join refusal from `payload["reason"]`, and fake the transport with a `PhoenixTransport`, not by mocking the library (W2792).
- Drop an actor's last kept state on sign-out (W2792).
- Change `since` with `FixtureChange.firstItem` to make a second decisions state (W2792).
- Give a screen that fetches and follows a channel a version counter and a session counter (W2793).

**Decisions: API and tests**
- Pick a `details` shape by the item's `kind`, never by the first non-nil value (W2793).
- Open a `hook_failed` goal on View attempt with its `task_id`; allow a null agent on `claim_expired` and no task on `ready_empty` (W2793, W2794).
- Never show `approve` or `request_changes` on a Now card (W2793).
- Keep fixture `web_url`s on `www.stridelikeaboss.com` (W2794).
- Give every path the app claims and opens on the web a `web=1` exclude entry in the AASA, tested in `app_links_controller_test.exs`; check on a device after deploy (W2802, W2813).
- Carry the board id with a read-only task's id, and forget its cache on a 404 (W2802).
- Test a failure with a `FixtureAPI` `statuses` body that matches the schema for that status (W2794, W2800).
- Collect an optional `HTTPBody` with `if let`, not `Optional.map` with an async closure (W2794).
- Vary a review in a test with `DecisionFixtures.reviewData(editing:)` (W2796).
- Build a `ReviewConflict` directly to test 409 states (W2796).
- Open a file row only when it has a stored diff (W2797).
- Resolve a catalog string in a test with `.resolved(in: Locale(identifier: "en"))` (W2796).
- Read headers in `onRequest:` with an explicit label; lose one call by reading `onRequest`'s record in `isOffline` (W2799).
- Give an approve 422 test body the exact `error` value (W2799).
- Read a 403 whose body is not `PlanRequired` from the thrown error with `CallFailure.isForbidden`: the client decodes before it answers, so only `plan_required` reaches `.forbidden` (W2969).
- Check generated member names on "failed to produce diagnostic" (W2805).
- Show a capture's title error under the field and drop boards the person can no longer change (W2805).
- Remember a choice across sign-ins only with an epoch (`remember(_:since:)`) (W2805).
- Keep `hasAnswer` apart from a failure flag; test the empty case with read-only boards, not `api: nil` (W2805).
- Build `RequestChangesFlow` from the API alone; test it off with `api: nil` or a conflict (W2800).
- Mirror the server's "blank" rule by Unicode properties, not `trimmingCharacters` (W2800).
- Keep every failed verdict's note in `findings` (W2800).
- Reuse `HeardRequests` and `RequestGate`; add a file-private extension for a new operation (W2800).
- Write `String` or `NSNull()` into a test `JSONSerialization` body, never a boxed `Optional` (W2800).
- Write `guard let self else { return fallback }` in a weak-self closure that returns an optional (W2800).
- Read an `anyOf` status through `value1` then `value2`, show "Unknown status" otherwise, never derive it (W2807).
- Read and format an API calendar date in `.gmt` (W2807).
- Give a tab side with its own request its own model, held by the tab's model (W2807).
- Gate every action on a review by `isUnavailable` too (`ReviewModel.canAct`), and close its Request changes sheet when a reload answers 404: a review that went keeps its `content` behind the unavailable state, so the keyboard's A and R still acted on it (`ReviewConnectivityTests.cameBackToADecidedReview`, W2821).

**Decisions: views and audits**
- Expose labels, hints, disabled states and comparisons from the model and unit-test them; no ternaries in views (W2802, W2805, W2814).
- Start a stub that passes `Connectivity.offline` to show a screen offline in a UI test (W2805).
- Key a same-case `NavigationStack` destination with `.id(<route's id>)` (W2799).
- Present a model-owned sheet with `.sheet(item:)` on an `Identifiable` model with a stored `UUID` (W2800).
- A sheet moved from a screen to the shell outlives the screen: close it wherever the screen used to take it away, a sign-out (`follow(_:)`) and a route opened over it (`open(destination:)`) unless it is still sending, hold its owner strongly while it shows so a refusal after its screen went still sends, count it as a sheet over the app for the keyboard shortcuts, and give a preview that has no shell its own presenter (`requestChangesSheet(_:)`, `nowSheet(_:)`) (D492 review, W2974). A Now card's reply sheet moved the same way after the review found the Now screen still presented it under the switch (`NowSheetRouteTests`, `testAReplyStaysOpenThroughAFold`, W2974).
- Check `SharedViewAccessibilityTests.textPairs` before adding a pair, the pairs its diff loop builds too: a pair already there cannot fail alone, so its break proves nothing (W2800, W2969).
- Draw a disabled control in `ink3`, never with `.opacity` (W2800).
- Give a text button that can be off `NavButtonStyle` or `ChipButtonStyle`, not `.plain` (W2800).
- On an iPad sheet audit, use `isPastSheetEdge` and `isBehindFormSheet`, drag and audit each stop; gate every device filter to its idiom (W2800).
- Never put `.lineLimit(1)` on text that can grow; let it wrap with `.fixedSize(horizontal: false, vertical: true)` and stack at the accessibility sizes (W2800, W2803) `lesson:line-limit-one`
- Stack nav buttons on their own lines at the accessibility sizes, assert it in the UI test, and look at every sheet on a phone in German at the largest size (W2800).
- Fix an audit failure in the app, not with a filter, and compare with a passing text in the same style before changing a colour (W2800).
- Before changing how a decision's problem shows, find every view that shows it (`grep` the problem type): the phone's `ReviewView` and the iPad workspace's `ReviewWorkspaceNotices`, which drew its own copy from the text alone and never offered the plans until both showed `ApproveProblemNotice`; an early review of the draft missed it, since it read only the changed files (W2969).
- Find a failing element by printing each unignored issue and dumping `debugDescription`, in the scratch copy (W2800).

**Widget**
- Ask `SignInChecking` before reading, open a fresh `Cache` per read, and show a failed read as `unavailable` (W2815).
- Keep no task title in the widget (W2815).
- Reload the widget after the app stores the list and after every sign-in change (W2815).
- Make a row's tap a `stride-widget://decision` address that `Route(push:)` agrees with (W2815).
- Check a stored sign-in with `AuthStore.pairExists`, never `read() != nil` (W2815).
- Map the widget family in a type (`DecisionsWidgetSize`), not in the view (W2815).
- Never use the API client in an extension; fetch in the app (W2815).

**Push registration**
- Keep only a digest of the push token, record it after a 200 whose session matches, and `forget()` on sign-out (W2811, W2814).
- Send the device's zone only when the server holds none (W2811).
- Format a server "HH:MM" in its own zone with a gregorian calendar; expect "7:00" (W2811).
- Check the epoch before clearing an in-flight marker in a `defer` (W2811).
- Keep an actor's guarded store synchronous; a clear bumps the epoch and waits for sends on their way (W2811).
- Let the server clear the push token on a refused refresh (W2811).
- Read the settings again before a save that could overwrite a server value with a default; save nothing if that fails (W2811).
- Take a push's category from its `kind` (W2812).
- Keep extension logic in StrideKit so `mix ios.lessons` and the unit tests reach it (W2812).
- Refuse a Boolean before taking a count from a push (W2812).
- Open a route only after `RouteResolver` checks it, and compare the session after the check's `await` (W2813).

**Settings and sign-out**
- Send one settings PUT at a time against the last answer, and send a mode with all eight switches (W2814).
- Read and write quiet hours in the server's zone, never the phone's (W2814).
- Run `DeviceSignOut`'s steps in order, local steps always; test a refused clear with `RefusingSignInStore` (W2814).
- Have iOS drop the push token on every sign-out and test each server answer and offline (W2814).

## References

- [references/approval-key.md](references/approval-key.md): read for the approval key, signing, Face ID or the approve flow's tests.
- [references/cache-and-swiftdata.md](references/cache-and-swiftdata.md): read for the cache, SwiftData, `AppRoute` or in-flight state.
- [references/live-updates.md](references/live-updates.md): read for the live channel or socket tests.
- [references/decisions-api-and-tests.md](references/decisions-api-and-tests.md): read for decision contracts, fixtures, capture or request-changes models.
- [references/decisions-views-and-audits.md](references/decisions-views-and-audits.md): read for decision screens, sheets or an accessibility audit failure.
- [references/widget.md](references/widget.md): read for the decisions widget.
- [references/push-registration.md](references/push-registration.md): read for push tokens, the service extension or route checks.
- [references/settings-and-sign-out.md](references/settings-and-sign-out.md): read for notification settings or device sign-out.

## Keep this skill current

- Add a lesson in the same task that teaches it: one checklist line here with its task id (and `lesson:<id>` when `mix ios.lessons` enforces it), and its story in the matching reference file.
- Correct or delete a line that turned out wrong.
- After editing this skill, load it again with the Skill tool: the project skill gate (`docs/claude-skill-gate.md`) counts only loads made after a skill's SKILL.md last changed.
