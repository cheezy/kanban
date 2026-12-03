# Stride iOS testing: Simulators

The approved simulators, how to look at the app with `xcrun simctl`, booting, what to check on each screen, and proving clipping in pixels.

## Simulators

- Look at the app with the simulators installed in Xcode, through
  `xcrun simctl`, not the Claude app's simulator tool; the user asked for this
  on 2026-11-28. Set the state with launch arguments (`simctl launch <UDID>
  com.stridelikeaboss.app -StrideStubSignIn allow -StrideStubOpenTask bare`,
  `-AppleLanguages "(de)"`, `-UIPreferredContentSizeCategoryName
  UICTContentSizeCategoryAccessibilityXXXL`) and `simctl ui <UDID> appearance
  dark`, then `simctl io <UDID> screenshot <file>` and read the image. simctl
  cannot tap, so a step that needs a tap is a UI test or a stub argument.
  `-StrideStubSignIn allow` still waits for a tap on Sign in, so a simctl
  look stops there until a stub signs in on launch (W2802).
- Each device the Claude app's simulator tool uses for the first time shows the
  user a consent prompt, which blocks them when they are away. Use only these
  approved devices for screenshots and taps, and reuse them for test runs:
  - iPhone 17, iOS 27.2: `87188572-876A-4E60-8006-88D450B95063` (the user's
    live panel; leave it in English at the normal text size when done)
  - iPad (A16), iOS 27.2: `D3ADE155-857E-4F58-9421-084941FD2180`
  - iPhone 18 Pro, iOS 27.2: `6181ED90-41ED-4B18-B15F-2BDCE941B603`
  - iPhone Duo, iOS 27.2: `36216F0B-E373-43FB-AD2D-7B865897C011`
  - iPhone 17, iOS 26.4 (CI repro): `65FEB951-BC19-4DB3-B21F-694E01C50091`
  - iPad (A16), iOS 26.4: `DAA6D668-0204-4934-BA97-63084A1DD624`
  - iPhone 15, iOS 17.5 (the app's minimum; for test runs, and the simulator tool
    asks the user once before its first screenshot): `BCAC81DE-3D1B-4AF3-AE84-0A4EFE02192B`
  - iPhone 16, iOS 18.6 (the same): `D3A49076-FA01-4039-B8AB-7C67EA1B077C`
- Plain `xcodebuild` needs no consent, so `mix ios.test` runs on any simulator;
  only the simulator tool needs an approved one. Never work around the prompt.
- Boot a simulator with `xcrun simctl bootstatus <UDID> -b` before a run. A run
  that hangs with "Invalid connectionUUID" is a CoreSimulator boot hang, not a
  prompt.
- Keep the test simulators booted between suites (the user asked on
  2026-11-28): booting costs about half a minute per device per run, and
  `simctl bootstatus <UDID> -b` returns at once on a booted one. Run tests on
  one device at a time even with several booted. Leave them booted after a
  task too, and keep `simctl shutdown` out of every script, break-it and
  diagnostic scripts included: W2802's break-it script shut the iPad down
  after `fast.sh` had stopped doing so. Shut one down only when the Mac is
  short of memory.
- A task's verification step may name an iPhone 16; use the approved iPhone 17
  and iPad (A16) instead and say so in the completion notes.
- Test and look at every changed screen on the iPad as well as the iPhone:
  upright and on its side, light and dark, the largest text size, German, and a
  narrow split view where the screen allows. German at the largest size can fit
  an iPad without scrolling, so check scrolling on a phone.
- At the largest text in German, Sign in sits below the fold on an iPhone;
  scroll a little before tapping Anmelden. The first tap after a fresh launch
  can land before the screen takes touches, so check it took (W2802).
- **Prove clipping or overflow in pixels before you fix it.** A screenshot
  the tool scales down hides where an edge really is, and the screen behind a
  sheet can line up with it. On W2811 the Now screen's card title, just under
  an iPad form sheet's edge, looked like the prompt's title spilling past it.
  That cost a `.clipShape` that changed nothing and two rebuilds. Before you
  change a view:
  - Take the screenshot at full size and crop the edge:
    `sips --cropOffset <y> <x> -c <height> <width> in.png --out crop.png`, in
    pixels: points × the device's scale, 2 on the iPads and 3 on the
    iPhones.
  - If the crop still leaves doubt, draw the view's frame for one build with
    `.overlay { Rectangle().stroke(Color.red, lineWidth: 6) } // DEBUG-GEOMETRY`
    and compare it with the edge. Remove it, and check that
    `grep -rn DEBUG-GEOMETRY mobile/ios` finds nothing, before any test run or
    review.
  - If a fix changes nothing on screen, question the diagnosis before you try
    a second fix. Remove the first fix unless the crop shows it is needed.
  - An audit's contrast issue on text near a sheet's edge is not proof of
    overflow either: the audit crops the element's whole frame, dimmed screen
    included, even where the sheet hides it (stride-ios-versions, W2811).
  - Right after a launch the screen stays blank for several seconds. When the
    tool says the screen "was still changing", take the screenshot again
    before you read it.
- To open a screen no other screen links to yet in a UI test, add a debug-only
  stub argument (`-StrideStubOpenTask top|comments|archived|bare|gone`) that sets
  `AppRouter.launchRoute`, which the router pushes once the shell first shows.
  Never push it in `atLaunch`: `follow(.signIn)` clears every path, so a route
  pushed at launch is gone before the user signs in (W2802).

## The iPhone Duo (W2972)

- The Duo simulator (`36216F0B-E373-43FB-AD2D-7B865897C011`) has two
  displays. Its outer display is 466 by 678 points and compact, so the shell
  shows its tabs; it is the one lit while the device is closed. Its inner
  display is regular, so the shell shows the sidebar. A plain
  `simctl io screenshot` fails on it; name the display: `--display=1` for the
  outer one and `--display=3` for the inner one.
- Neither `simctl` nor XCUI can fold it: `XCUIDevice` has orientation,
  appearance and location only. The Claude simulator tool's `set_posture`
  (`closed`, `half_open`, `open`) and `posture` are the one way, so use that
  tool for the fold alone and simctl for everything else.
- A UI test cannot fold, so `FoldUITests` turns an iPhone with
  `-StrideStubWideLyingDown`, which gives the shell a regular width while the
  window is wider than tall (`StubNarrowLyingDown(lyingDownClass:)`), and the
  turn moves it between the tab bar and the sidebar as a fold does. Check the
  real fold by hand with `set_posture` as well. The Duo's outer display does
  not turn: after `XCUIDevice.shared.orientation = .landscapeLeft` its window
  stayed 466 by 678 points and no sidebar showed, so `turnOnSide` skips the
  test when no sidebar shows and the window is still taller than wide, and
  fails it when the window turned with no sidebar (W2972).
- An iPad upright is already regular, so the wide stub changes nothing there
  and the turn back would wait for a sidebar that never goes. `FoldUITests`
  launches an iPad with `-StrideStubNarrowLyingDown` instead, so the same turn
  moves it from the sidebar to the tab bar and back: the screens are built
  again either way (the stride-ios-reviewer caught it, W2972).
- In a UI test on the Duo, `UIDevice.current.userInterfaceIdiom` is `.phone`
  on both displays, so `isPad` takes the phone branch even while the inner
  display shows the sidebar.

## One run at a time on a device (W2972)

A `mix ios.test` run naming unit and UI tests prints Swift Testing's
"Test run with 29 tests in 2 suites failed" line before xcodebuild starts the
UI tests. W2972 took that line for the end of the run and started a second run
on the same iPhone 18 Pro; its build and install replaced the app under the
first run's `testReadsInGermanAtTheLargestText`, which failed after 92 seconds
with "Lost connection to the application". Wait for the background task's
notification, or for `** TEST SUCCEEDED **` / `** TEST FAILED **`, before the
next run on that device.

## Runs that bought nothing (W2817)

W2817, the iPad review workspace, was sized at about an hour and took more
than four, with 26 test runs. Fourteen were iPad runs of 4 to 7 minutes, each
fixing one failure: `ReviewUITests` over four runs, `DiffUITests`' fast flick
over four in a row, `LargeChangeUITests`' web button over five in a row, and
two runs (ipad9 and ipad10) with the same result and no change between them.
Review fixes made after the passes reopened two failures and needed runs 20
to 26, the last three of which repeated what `after_doing` ran next. The rules
the checklist now carries: fix on the iPhone and keep the iPad for one pass,
fix every failure a run shows before the next, stop after two failed runs of
one test to read its xcresult, and leave the last check to `after_doing`'s
lines.

## Walking the iPhone Duo's inner display (W2974)

W2974 walked every screen on both Duo displays from a scratch UI test. Its
first inner-display pass came back as 164 black images: `XCUIScreen.main`
and `app.screenshot()` capture the outer display, which is dark while the
Duo is open. The walk worked once the test asked the Mac for each shot: it
wrote a request file holding the shot's name to the scratchpad and waited
up to 20 seconds for the file to go, while a shell loop on the Mac ran
`xcrun simctl io <UDID> screenshot --display=3 <name>.png` for each request,
removed the file, and stopped when a `stop` file appeared. Run that test
with `-parallel-testing-enabled NO`, or `mix ios.test` runs it on a clone
whose posture the simulator tool never set, and boot the Duo again
afterwards with `bootstatus -b`, since a run with clones shuts the original
down. Contact sheets of the shots (a Swift script drawing them in a grid)
made 40 screens readable in four images.
