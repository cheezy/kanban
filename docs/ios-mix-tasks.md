# iOS Mix Tasks

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. Two Mix tasks build, test and start it from the repository root.
Both need a Mac with Xcode and XcodeGen.

| Task | What it does |
|---|---|
| `mix ios.test` | Runs the `Stride` scheme's tests on a simulator and shows each result as it arrives |
| `mix ios.recorded` | Passes only when a whole-scheme `mix ios.test` run passed on an iPhone for the code as it is now |
| `mix ios.deploy` | Builds the app, installs it and starts it on a simulator or a connected device |
| `mix ios.lessons` | Checks the Swift a branch adds against the lessons in the `stride-ios` skills, in seconds |

The first two generate `Stride.xcodeproj` from `mobile/ios/project.yml` first,
so a change to `project.yml` is always picked up. `mix help ios.test`,
`mix help ios.deploy` and `mix help ios.lessons` list every option.

Mix compiles the Phoenix app before it runs a task. While a development server is
running, put `MIX_ENV=test` in front so that the compile does not touch the
server's build. Agents and the hooks always do.

## Running the tests

```bash
mix ios.test
```

```bash
mix ios.test StrideKitTests/AuthStoreTests
```

With no names it runs the whole scheme. A name is what
`xcodebuild -only-testing:` takes: a test target, a suite in it, or a test in
that. You can give several.

Before it builds anything it checks the lessons, as `mix ios.lessons` does
(below), and stops when an added line breaks one. Then it prints each target as
its build starts, every test's result, and every error and compiler warning.
When a run fails it repeats the failures at the end, so they are the last thing
on the screen. It fails when:

- An added Swift line breaks a lesson.
- `xcodegen` or `xcodebuild` fails.
- No Swift Testing test ran, so a scheme that lost its tests does not pass. When
  you named tests, an XCTest counts too.

`--verbose` prints every line of `xcodebuild` output instead.

A run leaves the accessibility audits off and starts the app with its
animations off, which takes most of the time out of a UI test run (W3012):
`auditAccessibility` returns at once, `auditScrolling` only scrolls to its
end, a test that does nothing but audit is reported as skipped, and the UI
tests launch the app with `-StrideStubNoAnimations`. `--audits` runs every
audit as before, with the animations on, by handing the test runner
`STRIDE_AUDITS=1` (through `xcodebuild`'s `TEST_RUNNER_` prefix). CI's
nightly full suite always audits, and a full audit runs before each
TestFlight build. An `--audits` run is a different run from a plain one of
the same code, so `mix ios.test` does not refuse it as a repeat.

A run that passes ends with a record line: the commit and any uncommitted
changes it tested, the Xcode, the simulator, the tests asked for, whether
the audits ran (`audits on` or `audits off`) and how many passed. It is also
appended to `mobile/ios/build/ios.test.record`. This line is the evidence that
the whole scheme passed on the change; [iOS CI](ios-ci.md#the-local-gates-record)
has the format. `mix ios.recorded` checks that the record holds a passing run
of the whole scheme on an iPhone for the code as it is now, and prints it.

`mix ios.test` refuses a run that would repeat one already made: the same code
on the same simulator, with the same tests and `xcodebuild` arguments, after a
pass or a failure, or after two runs that ended without a result. Change the
code, or move on. Each run is logged in `mobile/ios/build/ios.test.runs`, and
only the user clears that log.

## Checking the lessons

```bash
mix ios.lessons
```

Earlier tasks wrote what went wrong into the `stride-ios` skills. Many of those
lessons are a line of Swift that should not be written, such as
`joined(separator: ", ")` in a reading, `.lineLimit(1)` on text the Dynamic Type
audit grows, a hard-coded colour or font, a `print` in the app, or `#expect(!x)`
in a test. `mix ios.lessons` checks for each one. It reads the Swift lines that
differ from `main` under `mobile/ios`, and every line of an untracked Swift file,
so code that was there before is left alone. It takes about a second, where the
review or the test run that first found each lesson took minutes or hours.

Each line it fails names the file and line, the lesson's id, what to write
instead and where the lesson is written. A line that must break a lesson says
why in a comment, on the line itself or on the line above it:

```swift
// lesson-ok: the Now filter's layout; the bar stacks its counts instead
.lineLimit(1)
```

`--base origin/main` compares with another branch. `--all` checks every line of
every Swift file, which shows where older code still breaks a lesson. Without
git, or when git fails, it says the lessons were not checked and passes.

The lessons are the rules in `Mix.Ios.Lessons`
([`lib/mix/ios/lessons.ex`](../lib/mix/ios/lessons.ex)). When a task adds a
lesson to a skill that a pattern can catch, add a rule there in the same task,
with a line that breaks it and a line that keeps it in
`test/mix/tasks/ios/lessons_test.exs`. Tag the rule's id as `lesson:<id>` in
the "Before you write" checklist of the skill named in its `lesson` text, so
the lesson is read before the code is written as well as checked after. The
same test fails when a rule has no tag, a tag names no rule, or the `lesson`
text names a different skill.

## Starting the app

```bash
mix ios.deploy
```

It boots the simulator when it is off, installs the app and starts it, stopping a
copy that is already running. It does not open a window, because the simulator
may be on screen already, for example in Claude's simulator panel. To see it in
Apple's own app, add `--open`:

```bash
mix ios.deploy --open
```

That app is Simulator, or Device Hub from Xcode 27. Quitting Device Hub also
shuts down the simulators that are running, even one that Claude's panel shows.

`mix ios.deploy` does not upload to TestFlight or the App Store.

### On a connected iPhone or iPad

```bash
DEVELOPMENT_TEAM=<team id> mix ios.deploy --device "My iPhone"
```

`xcrun devicectl list devices` shows the names and UDIDs. A build for a device
must be signed, and the repository holds no signing team, so the task reads the
ten-character team id from `DEVELOPMENT_TEAM` and stops without it. Keep the id
out of the repository. Before the first run, add your Apple account to Xcode and
turn on Developer Mode on the device.

If Xcode says that signing needs something from your developer account, such as
registering the device, let it do that with
`mix ios.deploy --device "My iPhone" -- -allowProvisioningUpdates`. The task never
passes that option itself.

## Choosing the simulator

Both tasks use an iPhone 17. Choose another one for a run with `--simulator`, or
for every run with `IOS_SIMULATOR`. Either takes a name or a UDID:

```bash
mix ios.test --simulator "iPad (A16)"
```

Of several simulators with the same name, the one with the newest iOS is used.
`xcrun simctl list devices available` lists what is installed.

## Passing options to xcodebuild

Anything after `--` goes to `xcodebuild` unchanged:

```bash
mix ios.test -- -retry-tests-on-failure
```

## Logs and stopping

The complete `xcodebuild` output of the last run is in
`mobile/ios/build/ios.test.log` or `mobile/ios/build/ios.deploy.log`, which git
ignores.

When the task is stopped, by you or by a hook's time limit, `xcodebuild` is
stopped with it. It does not go on running in the background.

## How it is built

- `Mix.Ios` ([`lib/mix/ios.ex`](../lib/mix/ios.ex)) finds and runs the
  command-line tools. Its streaming call starts them through a small shell
  wrapper, because a program started from an Erlang port otherwise outlives the
  VM.
- `Mix.Ios.Simulator` ([`lib/mix/ios/simulator.ex`](../lib/mix/ios/simulator.ex))
  picks the simulator from what `xcrun simctl` lists.
- `Mix.Ios.Lessons` ([`lib/mix/ios/lessons.ex`](../lib/mix/ios/lessons.ex))
  holds the lessons, reads the added lines from `git diff -U0` and checks them.
- `Mix.Ios.Record` ([`lib/mix/ios/record.ex`](../lib/mix/ios/record.ex))
  builds the record line a passing `mix ios.test` prints and appends to
  `mobile/ios/build/ios.test.record`: the commit and a fingerprint of the
  uncommitted changes, the Xcode, the simulator, the tests asked for and the
  counts. [iOS CI](ios-ci.md#the-local-gates-record) says why.
- `Mix.Ios.Output` ([`lib/mix/ios/output.ex`](../lib/mix/ios/output.ex)) decides
  which lines to show, counts the tests and keeps the failures. Change
  `classify/1` when a new Xcode words its output differently, and add the line to
  the list in `test/mix/ios/output_test.exs`.

The tests use stub tools from
[`test/support/ios_tools.ex`](../test/support/ios_tools.ex), so they run without
Xcode, in CI too.

The iOS hook set runs `mix ios.recorded` before each task commit, which needs a
whole-scheme `mix ios.test` pass on an iPhone for the code as it is. See
[the iOS hook set](hook-time-budget.md#the-ios-hook-set). CI does not use these
tasks: `.github/workflows/ios.yml` calls `xcodebuild` in separate build and test
steps, on a simulator it prepares and names by UDID. The whole scheme that
`mix ios.test` runs here is each task's gate, with the audits off unless
`--audits` is given, and its record line is the evidence; CI's nightly full
suite runs every audit. [iOS CI](ios-ci.md) describes
the workflows and what to do after a failed run.
