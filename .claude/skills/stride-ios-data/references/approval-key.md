# Stride iOS data: approval key

The approval key, its signing string, the Face ID and passcode rules, and how the approve flow is tested.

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
