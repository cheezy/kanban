# Android App Shell

This document is for contributors who work on the native Android app in
`mobile/android`. It describes what the app shows once it starts: the root's
order of screens, and the shell a signed-in person moves around in, with its
four destinations, their back stacks, Settings and the New task sheet. The
design is sections 6 and 13 of the
[Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), the artboards
are AndroidMain, AndroidSettings, AndroidTabletReview (the rail) and
AndroidCapture (the New task sheet) in the Stride Mobile 1.0 design artifact,
and the sign-in before it is in [Android Sign-in](android-sign-in.md).

## The root

`RootScreen.of` decides what the activity shows from three things: the app-wide
update state, the sign-in's phase and whether the notifications prompt was
answered on this device. The first that applies wins:

| Root | When |
|---|---|
| Update required | the server refused this version (a 426) |
| Sign in | signed out, signing in, or the plan does not include the app |
| Blank | the token store has not answered yet, a new sign-in is checking the plan, or the prompt's answer is being read |
| Turn on notifications | signed in, and the prompt has no answer on this device ([Android Push Registration](android-push-registration.md)) |
| Shell | signed in, with the plan checked or unknown (offline) |

Blank is the background alone, so nothing of the last person shows while the
app decides. Only the shell shows what the server said about the person.

## The shell

`AppShell` draws the top app bar (beside the rail, Review's queue and the
status columns draw their own titles instead, `ShellState.titlesItself`), the
selected destination's screen and the navigation Material's
`NavigationSuiteScaffoldLayout` places for the window ([below](#wide-windows)):
under 600 dp wide, a navigation bar of Now, Review, Boards and Agents with its
pill indicator, its destinations directly above the system's navigation bar,
whose inset is the board's 24 dp; from 600 dp, the AndroidTabletReview board's
88 dp rail on surface-2, with the New task button, its icon alone, at its top
and Settings, with the person's avatar, as its last row. Over the bar, Now's
first screen shows the avatar in its top bar, which opens Settings, and the New
task button floating above the bar; another destination, or a screen pushed on
Now, shows neither, while the rail keeps both on every destination. A pushed screen shows a back arrow labelled Back, or Back to the review over
a review's file, or Back to Boards over a task opened from Boards, or Back to targets over a
target, or Back to the target over a goal opened from one. A task
([Android Task](android-task.md)) opens over the screen it was opened from,
titled Task, with the navigation bar hidden until the way back.

The New task sheet is `:feature:capture`'s ([Android New task](android-capture.md)),
which `MainActivity` hands the shell as its `newTask` slot; the shell shows it
while the router's sheet is New task. A save makes `MainActivity` fetch the
Boards counts again, and Cancel, Close or a swipe down closes the sheet
through the router.

Now's first screen is the Now screen ([Android Now](android-now.md)), which
`MainActivity` hands the shell as a slot; a Review card opens its review on
Now's stack ([Android Review](android-review.md)), titled Review; the file it opens is titled with
the file's name ([Android Diff](android-diff.md)). Review's first screen is the Review
queue ([Android Review queue](android-review-queue.md)), which `MainActivity`
hands the shell as a slot too. Boards' first screen is the Boards screen
([Android Boards](android-boards.md)), a third slot, which holds the chosen
board itself, so the shell pushes no route for a board. Agents' first screen
is the Agents screen ([Android Agents](android-agents.md)), a fourth slot; its
top bar carries the Live marker while the roster is current, and a goal card,
or a row of its Goals side, pushes `ShellRoute.Goal` on Agents' stack, titled
with the goal's identifier once it shows and Goal until then. A goal's task in
Review pushes its review over the goal, and Back returns there.

### State

`ShellViewModel` holds an `AppRouter`, which keeps the `ShellState`: the
selected destination, a back stack for each destination, whether Settings is
open, the open sheet, the person's name and the count of decisions waiting.
Because the view model holds them, the back stacks and an open sheet outlive a
new configuration: a rotation, a fold or a window resized beside another app.
`ShellSavedState` keeps the same in the activity's saved state, as ids and flags
and never a name, a count or a title, so they outlive the app's process too.
What an ended process left waits behind the blank root and shows with the
shell; Sign in or Update required drops it.
Navigation 3's `NavDisplay` draws each stack, and the composables send every
change back to the router through `ShellActions`.

- Selecting another destination keeps its stack; selecting the one already
  selected takes it back to its first screen.
- A route can be pushed on a destination that is not selected, which keeps the
  selection. `openBacklog(boardId)` selects Boards, takes it back to its first
  screen and asks the Boards screen to open that board on its Backlog column; a
  link to a board does the same on the column that shows.
- Back closes Settings first, then pops a pushed screen, then goes from
  another destination's first screen to Now. On Now's first screen it leaves
  the app to Android.

### Wide windows

`windowShowsRail` alone picks the layout, from the window's width: 600 dp and
wider has the rail, whatever the device, height or posture. A phone on its side
has it, and half of a split screen has the bar once it is narrower than that.
On a window too short for the rail's rows, the rail scrolls.

Beside the rail the Agents destination shows status in columns, which
`ShellState.statusPanes` reads from the one Agents stack:

| Column | What it holds |
|---|---|
| List | the Agents board, with no row drawn as selected |
| Detail | the target or goal picked on the board, and what it opened over it; "Pick a target or a goal to see it here." until one is picked |
| Task | a task opened from the detail, in the detail's place |

A pick on the board (`AppRouter.pickTarget`, `pickGoal`) replaces the one
before it and closes an open task, while a goal opened from a target still lies
over the target. Each column has its own top bar. The board's has no back arrow,
the detail's has one only over a screen the pick opened, and the task's always
has one. System back closes the task, then the last screen of the detail, then
the pick. `StatusListDetailPane` in `:feature:agents` lays the columns out with
`ListDetailPane` in `:core:designsystem`, over Material's
`ListDetailPaneScaffold`: a 300 dp list and the rest for the detail, or two
halves when the columns share less than twice that, and each side of a
half-open hinge. A review opened from a goal, and its files, fill the space
beside the rail.

Beside the rail the Review destination is the queue with the picked review
beside it ([Android Review Workspace](android-review-workspace.md)). The pick
is the review on Review's own stack (`ShellState.pickedReview`), so the phone's
screens and the workspace share it: a fold shows the picked review alone, and
unfolding puts the queue beside it. System back closes the picked review, then
goes to Now.

The review's [keyboard shortcuts](android-review-workspace.md#keyboard-shortcuts)
are off while Settings or the New task sheet lies over it
(`ShellState.coversReview`). J and K on the phone's review replace the review on
top (`ShellViewModel.showReview`), so back still goes to where it was opened.

The phone and the columns draw the same stack with the same view models, so a
fold, a rotation or a resize keeps the pick: narrower shows it alone, with Back
to targets over a target and Back over a goal, and wider puts the list beside
it. Android makes a new activity when the orientation changes or a size crosses
one of the app's resource folders, and resizes the open one otherwise. Both keep
an open review with a Request changes draft, an open file at its page and the
New task sheet with its text. A file picked in the review workspace opens over
its review when the window narrows (`ShellViewModel.showReviewFile`);
[Android Foldables](android-foldables.md) says what else a fold keeps.

### The summary

When the shell starts showing, the router loads `ShellSummary` from core:network:
the person's name from `GET /api/me` and the decisions waiting on them from
`GET /api/me/decisions`'s `summary.waiting`, which Now's badge shows. A zero
count hides the badge, and TalkBack reads the count in words on Now. It loads
again each time the app comes back to the front with the shell showing, after
it was stopped; a new configuration is not a return, so it loads nothing. A
failed load keeps what was shown.

### Leaving the shell

Any other root (signed out, Update required, a new sign-in) resets the shell
to Now with every stack at its first screen and clears the name and the count.
Each reset starts a new session, and a summary that set out in an earlier
session is dropped when it arrives, so a late answer never shows the last
person's data after sign-out.

### The live channel

The shell also drives core:network's `LiveChannel`, which keeps Now and Agents
live, through `LiveLifecycle`. It resumes when the shell starts showing in
front and when the app comes back to the front with the shell showing, and
stops when the app leaves the front or another root replaces the shell; a new
configuration neither stops nor resumes it. Sign in forgets each channel's last
state, so the next person never gets it
([Android Live Channel](android-live-channel.md)). Now follows the same
moments through `NowSession`: the shell starts it with the channel and on a
return to the front, and forgets what it showed at Sign in; the Agents screen
follows them through `AgentsSession` the same way, and the push registration
through `NotifySession`, which sends a changed token at each of those moments.

## Taps from outside

A tap outside the app comes from the home screen widget
([Android Widget](android-widget.md)), a notification
([Android Push Registration](android-push-registration.md#what-a-notification-shows))
or an App Link ([universal links](universal-links.md)), and all three go
through one `RouteTable` and one `RouteResolver` (W2856, section 6.20 of
[the design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md)).

The widget and a notification open `MainActivity` with the keys of a push
(`RouteKeys` in core:push). A widget's row gives `kind`, `task_id` and
`board_id`; a notification adds `route`, `notification_id`, `decision_id`,
`target_id`, `comment_id` and `collapse_id`, and the activity takes the
notification with that `collapse_id` away. `RouteTable` reads `kind`,
`task_id`, `board_id` and `target_id`. Keys it cannot read open Now.

An App Link opens `LinkActivity`, which has no screen. It hands a page the app
shows to `MainActivity` as the intent's data, and gives any other page to a
browser it names by package, marked `web=1`, since the manifest's filter
cannot leave out a `web=1` link or a page such as `/boards/7/tasks/new/edit`.
It is an activity of its own because Android may start a link's activity inside
the task of the app that held the link. With no browser it opens the app.

Any app can send either activity an intent. An id that is not a positive
number is dropped, a link to another site is ignored, a link's own extras are
never read, and a route only ever opens a screen. An extra never reaches the
saved state of a view model, which would set the shell's place or write a
draft: `MainActivity` hands them only the debug build's stub modes.

`ShellViewModel.open` keeps the route until the shell shows, so a tap at Sign in
opens after it, and only the latest one opens. `RouteResolver` then asks the
server whether the page still applies, since a tap can come long after its
push, through core:data's `PageCheckSource`:

| Push kind | Opens | When it no longer applies |
|---|---|---|
| `review_requested` | the review, on Review | the task on Boards, marked as already decided, when the review is gone |
| `task_unclaimed`, `claim_expired` | Now, at the card | the task on Boards, or Now when the keys name no board |
| `after_goal_failed` | Now, at the goal's card | the goal, on Agents |
| `task_reviewed` | the task, on Boards | the task's own screen says so |
| `goal_completed` | the goal, on Agents | the goal's own screen says so |
| `target_status_changed` | the target, on Agents | the Goals side of Agents, when the target is gone or is not the person's |
| `mentioned` | the task, at its comments | the task's own screen says so |
| `agent_waiting` | Agents, as the apps have no screen for one agent | |
| `quiet_hours_summary` | Now | |

| Web path | Opens | When it no longer applies |
|---|---|---|
| `/review` | the Review queue | |
| `/agents` | Agents | |
| `/boards/:id` | Boards, on that board | the web, when the person's boards leave it out |
| `/boards/:id/goals/:goal_id` | the goal | the web, when it is gone or outside the plan |
| `/boards/:id/tasks/:task_id/edit` | the review while it waits, else the task; the task at its comments with a `#comment-` fragment | the web, when the task is archived, gone or outside the plan |
| `/targets/:id` | the target | the Targets side of Agents, when the person may not see it |
| any other page, or one with `web=1` | the web, in a named browser | |

When the server cannot be asked, as offline, the screen opens all the same and
says itself what is wrong, and a card opens Now. The check stores nothing, and
a page it finds gone is forgotten from the cache.

`AppRouter.open` shows the screen over its destination's first one and closes
Settings; an open New task sheet stays, with what was typed in it. The
notifications prompt is put aside, not answered, so it is asked again at the
next launch. A sign-out drops a route still being checked and a web page not
opened yet. A launch from the recent apps brings the old intent again, which
the activity ignores.

## Settings and the New task sheet

Settings is a screen pushed over the whole shell, with no navigation bar, on
the sunken surface, with a back arrow labelled Back to Now. `:feature:settings`
draws it ([Android Settings](android-settings.md)), and `MainActivity` hands it
to the shell as a slot. The shell starts it through `SettingsSession` when it
opens and on a return to the front while it is open, closes it when the person
leaves it, and forgets it at Sign in.

The New task sheet is held at the shell's level, over
every destination, and a sign-out forgets its form and the board it last saved
to through `CaptureSession`, as Now's is forgotten.

## Tests

- `AppRouterTest`: the root's order, the notifications prompt's place in it, selecting and resetting stacks, the
  badge, back, sign-out and the late answer, open backlog, a goal's title and
  back arrow, a review over a goal, and a route from outside opened over
  another destination, from Settings and under the New task sheet.
- `AppShellTest`: what each state shows, what TalkBack reads, the 48 dp
  targets and which action each control sends.
- `WholeWordsTest`: a destination's name draws at its size while its words fit
  or take a hyphen, and smaller, never under 8 sp, where a word would split
  with none, as "Boards" would at the largest text and display size.
- `AppShellScreenshotTest`: Now and the bar over each kind of pushed screen, and
  on the tablet the rail with the status columns, in both themes at 100% and at
  200% in German. The sheet's own tests are in
  [Android New task](android-capture.md) and Settings' in
  [Android Settings](android-settings.md).
- `AppShellPanesTest`: the rail's Settings row, the status columns' own bars
  and back, and a window resized in place keeping an open review and file.
- `AdaptiveLayoutTest`: through the real activity, the rail or the bar at each
  width, and the pick, a task, a file, a sheet and a Request changes draft kept
  as the window turns, folds, splits and resizes. A test changes the window with
  Robolectric's qualifiers and makes the activity again.
- `ProcessDeathTest`: the pick, a task over a goal and the New task sheet shown
  again by a new activity from what the ended one saved, and a launch by another
  app that can set neither the shell's place nor a draft.
- `StatusPanesTest` and `ShellSavedStateTest`: which screens each column holds,
  and what is kept, refused and dropped.
- `ShellViewModelTest`: the summary loads once when the shell starts showing,
  again on a return to the front, not on a second start with no stop, and not
  while another root shows; the live channel resumes, stops and forgets as
  the root and the app's place in front change; Settings starts, closes and is
  forgotten; nothing starts behind the notifications prompt; and a route waits
  for the shell, gives way to a newer one and is dropped at a sign-out.
- `RouteTableTest` and `RouteResolverTest`: the route each push kind and web
  path asks for, the pages that stay on the web, and where a route leads while
  it applies, once it does not and when the server cannot say.
- `AppLinkManifestTest`: which pages the release manifest's filter catches,
  matched by Android's own `IntentFilter`, on Android 12 and later and before.
- `LinkActivityTest`: a page handed to the app, one given to a named browser,
  and the extras, other sites and old intents left behind.
- `RouteActivityTest`: a tap through the real activity, at a launch and while
  the app is open, a screen opened over another of its kind, a New task draft
  and the notifications prompt, and a launch from the recent apps.
- `PageCheckRepositoryTest` (core:data): what the check says for each answer
  the server can give, and what it leaves in the cache.
- `RouteTest` (on an emulator): an App Link opens the review, and which pages
  the installed app answers.
- `ShellRefreshTest`: through the real activity, a new configuration loads the
  summary no second time and a return to the front loads it again.
- `ApiShellSummaryTest` (core:network): the name and the waiting count read
  from the fixtures, and either half left null when the server cannot give it.
- `ShellActivityTest`: the shell after a stub sign-in, and a new configuration
  keeping the selection and the open sheet with what was typed in it; a target
  and its goal opened, kept and left.
- `ShellTest` (on an emulator): each destination opens with its TalkBack
  labels under the Accessibility Test Framework's checks.
