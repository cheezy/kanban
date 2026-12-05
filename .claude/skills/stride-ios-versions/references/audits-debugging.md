# Stride iOS versions: finding what an audit failed

How to see which element an audit failed and run UI tests so the result can be trusted.

## Versions

- Each audit call stops at the first issue it fails on, so one fix can
  uncover the next: W2797's diff screen failed a marker's contrast, then a
  blank hunk gutter as clipped text, then a header count's hit area, then a
  heading half under the pinned bottom bar. Dump every issue the handler sees
  in one run (below) rather than fixing them one run at a time.
- An audit failure names only the kind of issue. `XCUIApplication.audit` in
  `AccessibilityAudit.swift` prints an `AUDIT-ISSUE:` line for every issue it
  does not ignore, with the element's identifier, type, frame and label, so a
  failing run says what failed; grep the log for `AUDIT-ISSUE` rather than
  running again to find it (W2800). For more, print
  `issue.element?.debugDescription`, or `app.debugDescription` before the audit,
  in a one-off run in the scratch copy (W2797).
- A failed audit says only "Contrast failed for SwiftUI.AccessibilityNode". To
  see which element, export the run's attachments with `xcrun xcresulttool
  export attachments --path <xcresult> --output-path <dir> --test-id
  '<Suite>/<test>()'`; the "Element Screenshot" image shows the element. Give it
  an identifier and ignore only that issue, with its measured contrast. When
  many elements fail at once, list them all in a scratch copy of the test with
  `performAccessibilityAudit(for: .contrast) { print(...); return true }`; the
  audit stops at the first failure otherwise. In W2793 every text in the cards
  failed because `.shadow` sat on the whole card; shadowing only the
  background shape fixed it (W2793).
- A scratch test's `print` does not reach the `xcodebuild` log; write the
  dumped issues to a file in the scratchpad instead, which the simulator can
  reach (W2793).
- The simulator keeps the rotation a screenshot session left, and the home
  screen looks the same upright and upside down: open the app and take a
  screenshot to see which way up it is before a UI test run. An upside-down
  iPad fails the audits like an upright one (W2793).
- `xcodebuild build-for-testing` alone did not report the strict-concurrency
  errors in the test files that `mix ios.test` then failed on (W2793); trust
  only a full `mix ios.test` run.
- `SignInUITests.testFitsTheLargestTextInGerman` can still flake on the iPad in
  a full run with "Potentially inaccessible text"; rerun
  `StrideUITests/SignInUITests` alone before suspecting the change (W2792).
- To see which element an audit flagged, export the failure's attachments:
  `xcrun xcresulttool export attachments --path <xcresult> --output-path <dir>
  --test-id "ShellUITests/<test>()" --only-failures`. The xcresult path is in the
  `mix ios.test` output; the export holds the issue text and screenshots of the
  app and the element (W2790).
- To see what an audit issue is about, print `issue.auditType.rawValue`,
  `issue.detailedDescription` and `issue.element?.debugDescription` in the
  handler; `mix ios.test` filters prints, so read them in
  `mobile/ios/build/ios.test.log` (W2790).
- A UI test that taps and then waits minutes on "Wait for ... to idle",
  ending in "Failed to get matching snapshots: Timed out while evaluating UI
  query", has an app whose main thread never rests. The simulator's app is a
  Mac process, so `sample $(pgrep -x Stride) 3 -file <scratch>/sample.txt`
  taken while the test hangs shows where. In W2817 the app's frames were all
  `ReviewWorkspaceView.body` and `FlowLayout`, a width read with
  `onGeometryChange` feeding the layout it measured (see `stride-ios`'s
  working-a-task reference). Stop the run and boot the simulator again after.
- `mix ios.test` runs the UI tests on parallel simulator clones, and for
  those tests `mobile/ios/build/ios.test.log` ends with the totals and no
  failure text. W2819's first audited run failed 3 of 25 tests and the log
  named none of their assertions. The xcresult has them: take the newest
  bundle under `~/Library/Developer/Xcode/DerivedData/Stride-*/Logs/Test`,
  then `xcrun xcresulttool get test-results summary --path <bundle>` for the
  failure messages, `... tests` for each test's id, `... activities
  --test-id <id>` for its steps, and `xcrun xcresulttool export attachments
  --path <bundle> --output-path <scratch dir> --only-failures` for the
  screenshots and the audit's issue texts (W2819).
