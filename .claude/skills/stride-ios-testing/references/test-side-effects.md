# Stride iOS testing: test side effects

What some tests leave behind on the simulators, and how to tell a status override from a real 404.

## Test side effects

- A `FixtureAPI` status override (`statuses:` or `status:`) serves the
  operation's replaced body under that status, and a 200 body under a 404
  fails to decode, so the model sees a failure rather than the 404. Answer a
  404 with an error body through `answering:` (`{"error": "Not Found"}`), as
  `BoardsModelTests` and `TaskDetailModelTests` do (W2803).
- `AuthStoreKeychainTests` removes the app's install marker, which signs the
  simulator's app out.
- `UpdateRequiredUITests` taps the App Store link; a simulator has no App Store,
  so Safari opens with "address is invalid". The test waits for Safari and
  terminates it in a teardown block since W2814; before that it stayed open,
  so close it and relaunch the app if the user's panel still shows it.
- `LargeChangeUITests` opens the web review in Safari. It waits for
  `XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")` to run in the
  foreground and terminates it in a teardown block, so no Safari is left over
  the app (W2801).
- The simulator keeps what an earlier launch registered with
  `UNUserNotificationCenter` (its notification categories), so a test that
  reads it back still passes after the registration is removed. W2812's first
  launch test did; the delegate now registers through a closure the test
  swaps for a recorder (`StrideAppDelegate.registerCategories`). Break such a
  test before trusting it.
