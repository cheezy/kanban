# Stride iOS: commands

The mix tasks, xcodebuild runs, log searches and generators, with the stories behind each rule.

## Commands

- Run `MIX_ENV=test mix ios.lessons` after each round of Swift edits and before
  every simulator run. It checks the added lines against the lessons in these
  skills in about a second. `mix ios.test` and the hook run it first, but a hand
  `xcodebuild` run or a scratch script skips it. Its first run, on W2803, named
  the `.lineLimit(1)` chip label behind five failed "Text clipped" layout
  attempts. [docs/ios-mix-tasks.md](../../../../docs/ios-mix-tasks.md#checking-the-lessons)
  has the options and the `// lesson-ok: <reason>` comment.
  The comment counts only on the flagged line or the line directly above it;
  W2815's sat two lines above, over a longer comment, and the check still
  failed.
- Build and test from the repository root with the mix tasks, always in the test
  environment: `MIX_ENV=test mix ios.test --simulator <UDID>` and
  `MIX_ENV=test mix ios.deploy --simulator <UDID>`. Without `MIX_ENV=test` the
  task compiles the `:dev` build that the user's running server reads.
  [docs/ios-mix-tasks.md](../../../../docs/ios-mix-tasks.md) has the options.
  `ios.deploy` opens no Simulator window unless `--open`.
- To run some tests only, name them after the options:
  `MIX_ENV=test mix ios.test --simulator <UDID> StrideUITests/ShellUITests`.
  The task has no `--only` option (W2790).
- `mix ios.test` leaves the accessibility audits off and starts the app with
  its animations off; `--audits` runs every audit with the animations on, by
  handing the runner `STRIDE_AUDITS=1` through `TEST_RUNNER_STRIDE_AUDITS`.
  A hand `test-without-building` sweep audits only when you export
  `TEST_RUNNER_STRIDE_AUDITS=1` yourself (W3012).
- Ruby on this Mac fails with "Bad CPU type", so script a file edit with
  `python3 -I`, not `ruby -e` (W2813).
- Pass a full UDID, never a name: a name can pick a simulator the user has not
  approved (see Simulators in `stride-ios-testing`).
- Each task runs `xcodegen generate` first. After a hand `xcodegen` or
  `xcodebuild` run, every building `xcodebuild` call needs
  `-skipPackagePluginValidation`, because the OpenAPI generator is a build plugin.
- Run long runs in the background when they can pass two minutes, and never
  under a `timeout`: a long run is not a failure, while a killed run leaves
  nothing to read and has to be run again (user, 2026-12-02, after W2969's iPad
  pass was killed at 900 seconds). Run one simulator at a time; several at once
  overload this Mac.
- Re-running tests across devices: build once, test many. `mix ios.test`
  builds again for every simulator. For a sweep, run `xcodegen generate`, then
  one `xcodebuild build-for-testing -destination 'generic/platform=iOS Simulator'
  -derivedDataPath <dir> -skipPackagePluginValidation`, then
  `xcodebuild test-without-building -destination id=<UDID> -derivedDataPath <dir>
  -only-testing:...` per device. One simulator build serves the iOS 26.4 and
  27.2 runtimes, since the target is iOS 17. Order the runs to fail fast: the
  tests the change touches first, on every device, stopping at the first
  failure; the broad suites once, last. Fix every failure the run shows before
  the next run, never one per sweep. W2800 lost hours to full sweeps that each
  found one failure.
- The full log of each run is in `build/`. In xcresult output and the logs a
  failed test's `✘` is written `\x{2718}`, so search for that, not the symbol.
  A plain `xcodebuild test` log (a break-it run) writes the symbol itself,
  sometimes after a zero-width space, so search it for `✘ Test "` with no line
  anchor. Never filter on `: error:`: StrideKit's tests print CoreData
  `error:` lines on every run, which hide both compile errors and failed tests;
  match `\.swift:[0-9]+:[0-9]+: error:` instead (W2798).
- After changing `mobile/shared/` sources, run the generator in the test
  environment: `MIX_ENV=test mix mobile.strings`, `MIX_ENV=test mix mobile.tokens`,
  `MIX_ENV=test mix mobile.api`. Their staleness tests are in `test/kanban/mobile/`
  and `test/mix/tasks/mobile/`; run both folders, not just one.
