# Stride iOS data: decisions, views and audits

Logic kept out of views, sheets, navigation identity and the accessibility audit fixes from the decision screens (the second half of the old Decisions section).

## Decisions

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
- Present a sheet that a model owns with `.sheet(item: $model.changesSheet)`
  on the `@State` model, the sheet's model `Identifiable` through a stored
  `UUID`; the Cancel button's `dismiss()` sets the item to nil, and the model
  closes it on success by setting it to nil itself (W2800).
- Before adding a pair to `SharedViewAccessibilityTests.textPairs`, check
  that it is not there already: ink3 and ink2 on surface are listed, and the
  diff loop pairs every highlight ink, strideOrangeInk among them, with
  surface on a context line (W2800). The loop pairs them with every diff
  line's background too, so strideOrangeInk on stBlockedSoft (an atom on a
  removed line) is there already: W2969 added that pair for PlansLink in the
  problem notice, and the task reviewer asked for its break-it; paling
  strideOrangeInk failed the pair twice, once for each copy, so no break
  could show the new line was needed, and it was removed for a comment.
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

## One problem, two notices (W2969)

W2969 gave the review's approval notice a link to the plans for a 403
`plan_required`. The draft changed `ReviewView`, which a phone shows, and an
early stride-ios-reviewer passed it. The iPad's review workspace drew its own
notice in `ReviewWorkspaceNotices` from the problem's text alone, so an iPad
would never have offered the plans. It was found only while fixing the review's
findings, by searching for `approveProblem`. The notice is now its own view,
`ApproveProblemNotice`, which both screens show and the drawing test draws.
Before changing how a decision's state shows, search for the state's type and
every view that reads it, not only the files the draft touched.

## A sheet the shell holds outlives its screen (D492, W2974)

A fold of an iPhone Duo builds every screen under the layout switch again,
so the review screen's Request changes sheet closed and opened again: its
keyboard went, and once in four runs changes that landed meanwhile left it
open, idle, over the decided review. The fix moved the sheet to the shell,
through the router's one `RequestChangesPresenter`. The first review of the
fix found what the move broke. While the sheet hung off the review screen, a
sign-out or a route that replaced the stack took the screen away and the sheet
with it. In the shell, the sheet stayed up after a sign-out, ready for the next
person to see the last person's draft. It also stayed up over whatever screen a
push, widget or link tap opened, with an owner that was gone, so its Send
failed and no review could close it. `follow(_:)` and `open(destination:)` now
close it. The second review round found that `open(destination:)` also closed a
sheet that was sending, whose Cancel is off so its answer is not lost; a route
now leaves a sending sheet, and the review's model, which the send keeps alive,
closes it when the changes land (`routeKeepsASendingSheet`). The third round
found two holes in that exception. A refusal left a sheet whose review a route
had dropped: with the owner and the sheet's closures weak, the model went once
the send returned, and the sheet read offline for good. The presenter now holds
its owner while the sheet shows and lets go when it closes
(`refusalAfterARoute`). And the router's shortcut builders counted only
`router.sheet` as a sheet over the app, so R on a review a route opened under
the sending sheet replaced it; they now count the Request changes sheet too
(`sheetTurnsTheKeysOff`). A hoisted sheet joins every check the shell makes for
its own sheets. The fourth round found the last two: no test caught the
presenter keeping a closed sheet's review alive (`closedSheetLetsGo`), and the
sheet's offline state came from the review screen's `.task`, which a route had
taken away, so the sheet now follows the connection itself
(`followConnection()`, `sheetFollowsTheConnection`). Whatever the screen did
for the sheet while it showed, the hoisted sheet must now do for itself. The previews, which have no shell, built their models with the
default presenter that nothing presented, so Request changes did nothing.
They now present their own through `requestChangesSheet(_:)`. When you hoist
anything a screen showed into the shell, list every way the screen went away
and close the hoisted thing in each one.

The W2974 review then found a second sheet under the switch: the Now screen
presented a card's reply and View attempt sheets itself, so a fold closed a
reply being typed and dropped its keyboard. `nowSheet(_:)` now presents
`NowActions.sheet` from the shell beside `requestChangesSheet(_:)`;
`open(destination:)` closes it unless the reply is sending
(`NowSheet.isSending`), `isShellSheetOpen` counts it, and the Now preview
presents it itself. `NowSheetRouteTests` and `FoldUITests`'
`testAReplyStaysOpenThroughAFold` hold it. Grep every `.sheet(` under
`Features/` when you hoist one: the first pass hoisted only Request changes.
