# iOS App Shell

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes the shell the app shows once a device is signed in:
the four tabs, the corner buttons, the Now badge, how the shell chooses
between a tab bar and a sidebar, and the iPad's list and detail columns on
the Agents tab. How the device gets signed in is in
[iOS Sign-in](ios-sign-in.md).

## Which screen fills the window

`RootScreen` decides, from the update state and the sign-in phase, and
`RootView` shows what it picks:

| Screen | When |
|---|---|
| Update required | The server answered 426, whatever else holds. |
| Sign in | Signed out, signing in, or signed in to a plan without the app (the locked panel). |
| The background alone | The Keychain or `/api/me` has not answered yet. |
| The shell | Signed in, and the plan includes the app or the server could not say. |

Whenever the screen stops being the shell, `AppRouter.follow(_:)` clears what
the shell held: the selected tab, every tab's stack, any open sheet, the
person's name and the badge. A sign-out from any tab therefore leaves nothing of
the person on screen, and an answer that set out before the sign-out is dropped.

## The tabs

The shell has four tabs: **Now**, **Review**, **Boards** and **Agents**. In a
compact width, as on a phone or an iPad in a narrow split view, they sit in a
tab bar. In a regular width they are the rows of a `NavigationSplitView`
sidebar (design 5.4 and the TabletReview artboard). `ShellLayout` makes the
choice from the horizontal size class, not the device: only `.regular` gets
the sidebar, so an iPad in Slide Over, a narrow split view or a narrow Stage
Manager window gets the tab bar, as does a width the system has not reported
yet. `SidebarContent` lists the sidebar's rows: Now with its badge, Review,
Boards with each of the person's boards under it in the board picker's
order, and Agents, then Settings at the end. A board's row opens that board
on the Boards tab (`AppRouter.openBoard(_:)`) and is the row selected while
the board shows; two boards with one name stay apart by their ids. Each tab
has its own `NavigationStack`, whose path `AppRouter` keeps per tab, and
both layouts read the same paths, so a rotation or a window resize that
changes the size class keeps every tab's screens. The iPhone Duo folds
between the two: its small outer display (466 by 678 points) is compact, where
iOS 27.1 and later draw the tab bar as a column of icon buttons down the
right edge, and its large inner display is regular, so unfolding it moves the
shell from the tabs to the sidebar. Such a change builds every screen under the
switch again, so the review and file screens take their models from the router
(`reviewModel(for:on:)` and `diffModel(for:on:)`), which keeps each in
`ScreenModels` by its tab and route while the route is on that tab's stack.
A fold keeps a Request changes draft open and the file a diff screen paged to;
a route that leaves its stack drops its model, so opening it again starts
afresh, and a model asked for while its route is not on the stack is made
but never kept. The sheets the router holds sit outside the switch and stay open:
New task, Settings and the notifications prompt through `router.sheet`, and a
review's Request changes sheet through `router.changesSheet`, which each
`ReviewModel` opens through the router's one `RequestChangesPresenter`. A sheet
a screen under the switch presented would close and open again on a fold: its
keyboard went, and changes that landed meanwhile left it open, idle, over the
decided review (D492). Since the sheet no longer goes with its review screen,
a sign-out (`follow(_:)`) and a route opened over it (`open(destination:)`)
close it. A route leaves a sheet that is still sending, as its disabled Cancel
does, so its answer is not lost: the presenter holds the review's model while
the sheet shows, so the model closes the sheet when the changes land, and a
refusal shows in the sheet with Send and Cancel still working. While the sheet
shows, every review's and file's keyboard shortcuts are off, so R on a review a
route opened under it cannot replace it. The sheet follows the connection
itself (`RequestChangesModel.followConnection()`), since the review screen that
did is gone once a route leaves the sheet over another screen.
A Now card's reply and View attempt sheets (`NowActions.sheet`) moved to the
shell the same way, shown with `nowSheet(_:)`: the Now screen presented them
under the switch, so a fold closed a reply with its keyboard. A route closes
one unless a reply is still sending, and while one shows the review shortcuts
are off too.


- Switching tabs keeps each tab's stack.
- Selecting the tab already selected takes it back to its first screen.
- `push(_:on:)` adds a screen to a tab without leaving the selected one.
- `show(_:on:)` opens a tab on one screen, as a push, a widget tap or a link
  does (see [Taps and links](#taps-and-links)).

A Now card's **Open backlog** button opens the Boards tab on
`.board(id, column: .backlog)`, a board on one column. `AppRouter.show(_:on:)`
hands that route to `BoardsModel.select(boardID:column:)` rather than pushing
it, so the tab shows the board itself, and then asks for the column's cards.
`BoardColumn` names the five columns, Backlog, Ready, Doing, Review and Done.

The Now tab shows the decisions waiting on the person, and the Review tab
shows the review queue: `ReviewQueueView`, which renders `AppRouter.reviews`, a
`ReviewQueueModel`. It lists `GET /api/me/reviews` in the server's order, one
row per pending review with its identifier, age, title, what it holds up, its
verdicts and its file count. A large change is labelled **Large change**, or
**Too large to approve on a phone** when the server offers no Approve for it on
this device. The queue is cached under `.reviewQueue`, so it reads offline with
the offline banner, and it is fetched again on each `me:inbox` update, so a
review decided elsewhere leaves it. The shell observes both models while it is
shown, `refresh()` loads both, and `follow(_:)` forgets both. The Agents
tab is described below.

## The Boards tab

`BoardsView` renders `AppRouter.boards`, a `BoardsModel`. It reads
`GET /api/me/boards`, every board the server lists for the person: the phone
has no current workspace, so it shows only and all of those. `BoardGroup`
groups them for the picker as the design's section 5.1 says: each workspace of
the person's Organization by name, then **Personal**, then **Shared with you**,
which never names the Organization a shared board came from. A board the
server sends with no workspace, or in a group the app does not know, joins the
shared group. The first board in that order shows first.

The header is a `Menu`: the board's initials, its name, a **Read-only** pill
when the person may only read it, and a line such as "1 agent idle · Ready is
empty". Under it the column chips, a `CountSegmentBar` shared with the Now
filter, show each column's count; Done shows none and says it is read-only.
Five chips fill a phone's width, so the Boards bar stacks each count under
its label from the `.xLarge` text size (`stacksFrom`), where the Now filter's
three chips stack only at the accessibility sizes. VoiceOver reads the header
as the board's name with its status and, for a read-only board, Read-only.
The chosen column is read with `GET /api/me/boards/:id/columns/:name`, a page
of up to 100 cards with **Show more** for the next.

The counts come from the server, which counts work tasks and defects and never
goals; the app never counts the cards it holds (D496). The board list
(`GET /api/me/boards`) gives every chip its count, and a column's own page
brings its `total`, which the chosen column's chip then shows
(`BoardColumnTotals`). Choosing a column or opening a board asks for the list
again beside the column, so the other chips follow while agents move tasks,
with no timer. List and column requests share one numbering, and the list is
numbered before the column it is asked with: a count from an answer that set
out earlier never replaces one from an answer that set out later. A list that
set out before a column answered 404, or the saved list shown when any list
fails, never puts the board that went back into the picker or the saved list;
a 404 before any list has shown leaves the saved list until one shows, and
then takes the board out of it; a 404 that lands after the person chose
another board leaves that choice and asks for nothing; and a sign-out forgets
the totals and the boards that went, and a list that fails after it asks for
no column. A 404 saves the list without the board under the cache epoch read
before its request went out, so a sign-out's wipe while it forgets the
board's columns keeps the last person's boards out of the cache. Offline, the
chips show the saved list's counts beside the saved cards. A card shows its
identifier, priority, first label, title and how many criteria, key files and
security notes it has, and opens the read-only task.

Each column page also names the goals of its cards (`goals`, each with its
identifier, title and done of total), and each card its goal (`parent_id`).
`BoardColumnSections` groups the loaded cards under those goals: a goal heads
its tasks with a `BoardGoalCard` at the place of its first task, its tasks
follow in their column order set 16 points in (`BoardColumnSections.Row`),
and a task with no goal, or whose goal the pages did not name, as when the
goal is archived, stays alone in its place. The grouping is built again from
every loaded card and goal, so a task that Show more brings joins its goal
under the card already shown rather than heading a second one, and a goal two
pages name keeps the later page's counts. `BoardsModel` keeps it in
`grouped`, rebuilt whenever its cards or goals change, and drops the goals
with the cards when the column or board changes. The goal card is smaller than
a task card, in the design's violet: **GOAL** and the identifier, the done of
total ("2/7") at its far end, stacked at the accessibility sizes, and the
title through `HyphenatingText`. The card itself is not a control and no
chip counts it; VoiceOver reads it as one element, "Goal G88, Ship the Stride
app, 2 of 7 done" (`boards_goal_card`). On an editable Backlog it has a check
of its own beside it, as a task card does (below). As built (W3033), the card sits in the cards'
lazy list with no heading trait, which the iPad's audit fails inside a lazy
list (W2804).

On the Backlog of a board the person may change, the cards sit under the
heading "Choose what agents can pick up" and each has a check, a button of its
own beside the card, so a tap on the card still opens the task. `BoardPromotion`
holds the picked cards, at most 100 (as many as one promote takes), the
**Review them before Done** switch and the promote itself; `BoardsModel`
decides when the checks can be tapped, when the bar shows and when Move can
be tapped. While a card is picked, `PromoteBar` shows the switch, **Clear** and
**Move N to Ready**, pinned under the cards, or at the accessibility sizes
stacked at the end of them. Move calls `POST /api/me/boards/:id/promote` with
the picked ids in the column's order and `needs_review` from the switch
(captured tasks can be promoted too, decision 6), and waits while the device
is offline. The server moves every task or none: after a move the selection
and the switch clear and a notice says how many moved and how many were
already in Ready; after a refusal (a task no longer promotable, Ready's WIP
limit, no Ready column, a conflict, no write access, a task gone) the notice
says why and the selection stays for another try. The notice sits above the
cards, so the screen scrolls up to it and VoiceOver reads it. Either way the
boards and the column are asked for again, with the later pages a pick came
from through Show more, and a picked card no longer in the column leaves the
selection; a refresh alone lets go only of picks that left the first page.
Choosing another board or column, or a sign-out, drops the selection, and a
promote answer that lands after that is not shown; no other promote starts
until it lands.
A read-only board and the other columns show no checks; the server checks
write access in any case.

A goal card on that Backlog has a check too (`board-goal-pick`, "Select G88",
with the hint "Moves all of this goal's Backlog tasks to Ready."). Picking it
picks every Backlog task under the goal, the ones on pages not loaded yet
included: the goal goes to the server as one id in `goal_ids`, and the server
moves its Backlog tasks with the picked cards in one promote. Its tasks' checks
then show picked and cannot be tapped (hint "Picked with its goal"); picking
the goal lets go of any of its tasks picked on their own, those on a page a
refresh no longer shows included (each card picked remembers the goal the pages last showed it under), and a
task under it that Show more brings is let go as its page arrives, so no task is sent in
`task_ids` as well (W3034). Putting the goal back leaves its tasks unpicked.
Move counts a goal once, and a goal counts once against the 100 limit; the
server counts the goal's tasks, and when the goals and cards come to more than
100 tasks it moves nothing and the notice says so (`goal_ids` in the 422's
errors). A goal archived or emptied before Move answers 404, "a selected task
or goal was archived or moved to another board, or a selected goal has no task
left in Backlog", and the reload lets go of a goal that no
longer heads a card in the whole column. Each row's check, its state, its
VoiceOver hint and its tap come from `BoardsModel.pick(for:)`, and the check
never fades when it cannot be tapped (`BoardPickCheckStyle`), so a task picked
with its goal keeps its fill. A debug build started with
`-StrideStubBoards goal` answers the promote as moving G88's two tasks and the
Backlog afterwards without them (`StubBoards`), which
`PromoteUITests.testPickingAGoalMovesItsTasksToReady` walks and audits;
`-StrideStubBoards goal-too-large` answers it with the 422 for goals that come
to more than 100 tasks, which
`PromoteUITests.testAGoalTooLargeMovesNothingAndSaysSo` shows and audits.

The list and each column's first page are cached, under `.boards` and
`.boardColumn(boardID:column:)`, and read offline with the offline banner. A
board that leaves the list while it shows, or a column that answers 404 after
the person's access is removed, shows a notice that the board is no longer
shared with them; its cached columns are forgotten and the next board shows.
A column with no cards says "Nothing in Backlog." with the column's name. A
debug build started with `-StrideStubBoards empty` or `gone` shows those two
states (`StubBoards`), which `BoardsUITests` audits in both appearances.
The shell observes the model while it is shown, `refresh()` loads it, and
`follow(_:)` forgets it.

## The Agents tab

`AgentsView` renders `AppRouter.agents`, an `AgentsModel`. Under the title and
its **Live** marker, which shows while the roster is the server's latest, a
`CountSegmentBar` switches between **Agents**, **Targets** and **Goals**
(`AgentsSide`); Targets counts the targets and Goals the open goals. The
switch starts on Agents again after a sign-out. A pull to refresh asks again for the
side that shows, and the offline banner is that side's.

The Agents side reads `GET /api/me/agents`, which answers only for the boards
the person can see. **Working now** lists every agent that works, waits, or was
seen lately, with its avatar, its
name, each task it holds with the step it is in, and when it was last active,
with "1 of 2 busy" beside the heading, where busy means working, waiting on a
review or between two tasks. It counts agents, not rows.
The agents stand in the server's order, who needs someone first.

An idle agent past its `idle_until` leaves that list for one line at the end of
the card, **Show 3 not seen in 24 hours** (`OlderAgentsLine`), with the hours
from the answer's `idle_hours`. A tap opens the list of those agents, each with
its usual row, and another closes it; VoiceOver reads the line as a button that
is expanded or collapsed. An agent shows at its `idle_until` and goes under the
line a second later, as on the web. An agent with no `idle_until`, one that
works, waits or runs something between two tasks, never goes there, and an
answer with no `idle_hours`, such as a list a version before 1.1 saved, folds
nobody. The count leaves the agents under the line out, and with nobody else to
list there is no count, only the line. An open list stays open through each
update, also while no agent is under the line, until the person closes it or
signs out. This is display only: the server decides which agents the person
gets. Start a debug build with
`-StrideStubSignIn allow -StrideStubOlderAgents` to see the line
(`StubOlderAgents`), and a completed goal among the goals under the agents.

`AgentChip` maps each agent to its pill. Where its tasks send a signal the
pill is its signal light (`AgentSignal`): **Waiting for you**, **Failed**,
**Silent**, **Quiet** or **Active**, each with a shape of its own
(`SignalShape`) as well as its colour and word. The light is the worst of its
`current_tasks`; a task in Review counts only when it failed or waits for the
person. Where no task sends one, and where the server flags the agent stuck
beside a light better than Silent, the pill is version 1.0's, from the
roster's fields alone: **Stuck** when the server flags it stuck (a task in Doing with no heartbeat
for 30 minutes, or with no activity for 60 minutes when its agent sends no
heartbeats; a task in Review is never stuck), else **Doing** for
`working`, **Review** for `waiting`, and for `idle`, or a status the app
does not know, **Dormant**
when the server flags it dormant and **Idle** otherwise. An agent whose
plugin does not report live (`live_reporting` false) and that has a task in
Doing says **No live reporting** where its step would stand.

Under the name the row has one line for each of `current_tasks`
(`AgentTaskLine`): the identifier and the title, never those of
`current_task`, whose title the server words for version 1.0. A tap on a line
opens its task as `.task(TaskTarget)`, which needs the task's `id` and
`board_id`; a line from an older answer has neither and opens nothing. Under
each title stand its chips (`AgentStepChip`): **Exploring**, **Planning**,
**Implementing**, **Reviewing** or **Review gate** for the steps the app
knows, with the time since `step_started_at` ("Implementing · 8 min"). A hook,
or a step this build does not know, shows its name as sent, in the code face.
A failed hook is named first ("after_doing failed"), never with its command or
output, which the server does not send. A task with no step says **Doing**, and
one in Review **Waiting for review**; a column this build does not know shows
its name as sent. A step with no start shows no time.

The time is `ElapsedTime.detailed(since:at:in:width:)`: minutes, hours and
minutes from an hour on ("1 hr, 15 min"), with only the whole minutes that have
passed, and from a day on the nearest day, as the Goal screen says it. It
counts by the answer's own time, as the lights do, so a phone whose clock is
wrong counts the same minutes, and it rises with the list's minute timer with
no new answer.

A chip and the pill keep to their text's width, so the hyphens they take change
the width they are judged by. `HyphenationMarks` makes a word change only when
that width says so by more than a few points: without it German "Wartet auf
Überprüfung" took its hyphens and lost them without end at one text size, and
the app froze.

An agent that runs something between two tasks (`between_tasks`, such as
`after_review`) has a row of its own for each such session, right after its
task row: the pill **Between tasks**, **Running after_review** and no task. An
agent with sessions and no task shows only those rows.

"Last active 22 minutes ago" comes from `last_active_at`, or from the session's
last signal, counts by the answer's own time too, and moves on by itself each
minute; a time ahead of the device's clock reads as now. An agent that waits
with no task says "Waiting for review". VoiceOver reads a whole row as one
sentence (`AgentRow.spoken`): the agent, its state, each task with its step and
time, and when it was last active. Its actions open each task by name, and
Voice Control knows the row by the agent's name or the identifier of the task a
double tap opens, its first.

Between two answers the app ages the lights itself (`AgentRoster`), by
`last_signal_at` and the answer's `signal_minutes`: Active turns Quiet and
Quiet turns Silent once a limit has passed, never at it. The answer does not
say the server's time, so the roster takes the phone's time of receipt, held
between the newest time in the answer and the first limit a light had not
reached; a phone whose clock is wrong draws a fresh answer as it was sent. A
row that ages to Silent moves to the silent rows, where the server's next
answer will have it: by its oldest stalled task, Silent or stuck. A row sent
among them moves too when an older task of its turns Silent. The Working now list's own minute timer calls
`AgentsModel.minutePassed(in:)`, and no other timer runs. When a light
is about to change, the model first reads the list once, for every row
together and at most once a minute, and draws the answer. A read that
fails, or that takes longer than a minute, lets the row age, and offline the
rows age with no read. Nothing is read or aged while the list is off the
screen or the app is in the background, and a read still on its way as the
app goes there is not waited for on coming back. A list from the cache never says
Active.

The same minute, on the same clock, moves an idle agent whose time has passed
under its line (`AgentRow.foldsAt`), with no read first, online or offline, so a
saved list folds by the time it is read at. It comes back to Working now with
the next answer or live update in which it works. With only idle agents nothing
in the answer corrects the phone's clock, so a phone an hour ahead puts them
under the line an hour early.

Start a debug build with `-StrideStubSignIn allow -StrideStubAgents`
to see an agent in every state (`StubAgents`); turning the device on its side
sends a live update in which the active one waits for the person in its next
step and the idle one runs a hook between tasks.

Under the agents,
the open goals they work on, and the goals whose after-goal step failed
(D553), show as goal cards with their progress and
status pills for how many tasks wait on the person, how many are in progress
and **Hook failed** when a goal's after_goal hook failed. The contract has no
after_goal message and no waiting task id, so a card has no detail line. A
card pushes `.goal(id)`, the Goal screen below. Which sections show, and
their headings, come from `AgentsModel` (`showsWorkingNow`, `showsGoals`, `goalsHeading`), and
the pills from `GoalCardContent.pills`. The heading, such as "Goals · 3 open",
counts the goals that are not completed (`AgentGoalRow.isDone`), as the Goals
side's Open filter does. A completed goal whose after-goal step failed keeps
its card and is not counted, so a list of only such goals reads "Goals · 0
open" (D636).

The roster is cached under `.agents` and reads offline with the offline
banner; with nothing cached offline, the tab says so. Each state the
`me:agents` channel sends is the API's whole answer, so it replaces what
shows and is cached too, and an agent that claims a task while the tab is
open shows it at once. A fetch that set out before a live state arrived never
replaces it, and an answer or a live state that set out before a sign-out is
neither shown nor kept. The shell observes the model while it is shown,
`refresh()` loads it, and `follow(_:)` forgets it.

### On an iPad: the list and the detail

Beside the sidebar, the Agents tab is two columns (`StatusSplitView`): the
list, with the switch and the side that shows, and a detail column. A goal
card, a target row or a Goals row fills the detail instead of pushing
(`AppRouter.selectStatus(_:)`), and until one is picked the detail says to
pick a target or a goal (`StatusDetailPlaceholder`). What the detail's screen
opens, a goal from a target or a review, is pushed in the detail column, and a
read-only task opens as a sheet over it (`TaskSheetView`, with **Close** and a
title in its content). The columns are a reading of the Agents tab's stack,
`paths[.agents]` (`StatusColumns`): its first route, when it is a target or a
goal, is the selection, the routes after it are the detail's stack, and a
task last is the sheet. Closing the sheet or going back in the detail writes
the stack back, so a phone and an iPad share one selection, a change of size
class keeps it, and a sign-out clears it with the other stacks.

The columns follow the window's shape (`ShellLayout.statusColumns(for:)`):
the split view is built only once the Agents tab has laid out and knows it,
starts from it, and takes it again whenever the iPad turns:
upright, the list and the detail side by side
(`NavigationSplitViewVisibility.doubleColumn`), with the sidebar folded
behind the list's sidebar button; lying down, all three columns (`.all`).
On an upright iPad (A16) `.automatic` showed the detail alone, and a
visibility set once kept the sidebar hidden after a turn on some runs.
When the window changes shape while the split view is being set up, as an
iPad turning as the app opens does, the split view's first report of its
columns is out of date and it shows that report whatever the binding holds;
`StatusColumnVisibility` takes the report and applies the window's shape
again in the next update. Only a first report of the columns the split view
started with counts as out of date, so where iOS sends no such report the
person's first tap of the sidebar button stands, as every later report does
until the iPad turns again. The
list shows its navigation bar only while the sidebar is not beside it
(`ShellLayout.showsListBar(_:)`). The list draws no selected row: the detail's own title
says what is picked. The layout changes only where things stand: the
detail reads the same models with the same access rules as the phone's pushed
screens.

### Targets

The Targets side, `TargetsView`, renders `AgentsModel.targets`, a
`TargetsModel`, from `GET /api/me/targets`, in the server's order, which is
soonest first. A heading counts the targets at risk ("Targets · 1 at risk"),
then a tile per status (On-track, At-risk, Missed, Complete) counts the
targets in it, four in a row, or one to a row at the accessibility sizes, so no German
label breaks mid-word.
Each row shows the target's name, its status pill, its task progress bar, its
due date and estimate ("Due Dec 15, 2026 · est. Dec 19, 2026", or the due date
alone with no estimate), and "6 of 20 tasks · 5 goals". The status is the
server's, never one the app works out (`TargetRow`): the four values read as
the web's labels, and a value the app does not know reads "Unknown status" in
the backlog colours and is counted in no tile. The dates are calendar dates,
read and written in UTC so no time zone moves them, in the locale's
abbreviated style with the year, as the web's short date is. A row opens
exactly when the server's `can_open` is true, for the target's owner and for a
read-only viewer who can reach the board of every one of its goals (W2975):
its row has a chevron and pushes `.target(id)`, the Target screen below. Any
other row is not a button. A server from before W2975 sends no `can_open`,
and then only the owner's row opens (`TargetRow.opens`).

The list is cached under `.targets` and reads offline with the offline
banner; with nothing cached offline it says so, and with no targets it says
one shows once someone sets one on the web. A refresh that fails keeps the
list and shows the banner. An answer that set out before a newer one, or
before a sign-out, is never shown. `refresh()` loads the targets with the
roster, and `follow(_:)` forgets them. They are read again once the server took
a new [time zone](ios-push-registration.md#the-time-zone) from the device.

### The Target screen

`TargetView` renders a `TargetModel`, which asks `GET /api/me/targets/:id`
(design section 6.17). The header shows the target's name, its status pill
and its dates, as the Targets row writes them. **Why it's at risk** shows only
when the server's status is at risk and its `risk` gives a reason: the slip
sentence when the estimate has passed the target date, and each stalled goal
with each agent's reasons (Stuck in the blocked colours, Dormant in review's),
mapped from the server's structured data (`TargetRisk`); a reason the app does
not know is dropped, and a missed or on-track target never shows the box.
**Progress** shows the task bar, **Work done** ("30% · 6 of 20 tasks", the
percent in the locale's form) and **Estimated finish**, in the warning colour
when the estimate has slipped. **Goals** counts the goals done and lists each
with its identifier, title, progress, board and what waits on the person
("1 waiting on you · 2 in progress"), with **Hook failed** or **Done** in place
of the fraction when one applies; each row pushes `.goal(id)`. A target with no
goals says so. The bar's button opens the target's page,
`StrideWeb.target(id:)` (`/targets/ID?web=1`), where its owner edits it; a
read-only viewer gets it too.

The endpoint answers the target to its owner and to a read-only viewer, with
`owner` false for a viewer, and the screen shows and caches either answer
alike (W2976). It answers 404 to anyone else. A 404 clears what shows, forgets
the cached copy and says the target cannot be opened, because it is gone or
the person can no longer see it, never that only its owner can open it, with
**Show Goals**, which opens the Goals side of the Agents tab
(`AppRouter.showGoals()`). A failure after it never shows a saved copy. The
target is cached under `.target(id:)`, the last 20 opened, and reads offline
with the offline banner, a viewer's copy too; coming back online asks again.

### Goals

The Goals side, `GoalsView`, renders `AgentsModel.goalList`, a `GoalsModel`,
from `GET /api/me/goals`, which answers only for the boards the person can
see, across their workspaces (design section 6.19). A `CountSegmentBar` of
three filters (`GoalsFilter`) sits over the list: **Open**, the default,
**Done** and **No target**, each with the count the server gives for it in
every answer. A filter's rows are its goals in the server's order, newest
first, each built as the Target screen's goal row (`TargetGoalRow`): the
identifier and title with a **Hook failed** or **Done** pill, or its done
fraction, the progress bar, what waits on the person and what is in progress,
and its board beside its target or "No target" (`GoalsRow.place(in:)`), the
target in `ink-3` and "No target" in `ink-2`. A row pushes `.goal(id)`, the
Goal screen below. A filter with no goals says "No goals match this filter."
and keeps the bar. The rows are an eager stack, as the other status lists are,
so the accessibility audit's larger text never pushes one out of the list. **Show more** asks for the filter's next page and adds its
goals, leaving out any already shown; a page that lands after a newer first
page, or after a sign-out, is dropped. While one filter's next page is on its
way, its button waits, and the other filters' stay free.

Each filter keeps its own rows, so going back to one shows what it had while
it asks again, and its first page is cached under `.goals(filter:)`, which
reads offline with the offline banner; a filter with nothing cached offline
says so. A failed refresh keeps the rows shown and marks them offline. An
answer older than the one a filter shows never replaces it, and the counts
are always the newest live answer's, so a slower answer for another filter
never puts older counts back. A pull to refresh asks for the chosen filter
again, as coming back online does. A sign-out drops every filter's rows and
goes back to Open. Start a debug build with `-StrideStubGoals empty` to show
every filter empty (`StubGoals`); without it the stub sign-in answers the list
from `FixtureAPI.goalList`.

### The Goal screen

A goal row on the Target screen or a goal card on Agents pushes
`.goal(id)`, as a row of the Goals list does, and `AppShell` shows `GoalView` for it with a `GoalModel` from
`AppRouter.goalModel(for:)`, which asks `GET /api/me/goals/:id` (design
section 6.18). The bar's title is the goal's identifier. The header shows the
identifier and board ("G88 · Mobile"), the title, the agents who worked on
it (at most three avatars, and every name in the locale's list style) beside
its done fraction, its progress bar and "Part of" its target when it has one.
The header is built as the Target screen's goal row is (`TargetGoalRow`), so
its "4/9" matches that row, archived done work included.

The tasks follow in five groups in the web's order, Backlog, Ready, Doing,
Review and Done, whatever order the server sends; a column the server leaves
out shows "Nothing in Ready.", and a status the app does not know is
dropped (`GoalDetailContent`). Each row shows the identifier with the time in
its column, which VoiceOver reads as "In Doing for 2 hours", the title, and
the agent when there is one. When some of the goal's done tasks are
archived, Done ends with "2 archived"; the archived tasks stay on the web. A
task in Review opens its review (`.review(taskID)`) only when it needs one
and the API says the person can review it (`reviewable`); every other task
opens the read-only task (`GoalTaskRow.route`). On an iPad, where the goal
fills the Agents tab's detail column, the task opens as a sheet over it and
**Close** returns to the goal.

A 404 (the goal was archived or deleted, even while the screen is open, or
its board is no longer the person's) clears what shows, forgets the cached
copy and shows that the goal is gone, with **Show Goals**. A failure after it
never shows a saved copy. The goal is cached under `.goal(id:)`, the last 20
opened, and reads offline with the offline banner; coming back online asks
again.

## The review screen

A queue row pushes `.review(taskID)`, and `AppShell` shows `ReviewView` for it
with a `ReviewModel` from `AppRouter.reviewModel(for:)`. The model reads
`GET /api/me/reviews/:task_id`, and `ReviewContent` turns the answer into the
sections of the design's section 6.4, in the order its `sections` gives: the
header (identifier, priority, status, the identifiers it holds up, title, agent,
time spent and goal), What the agent says it did, the four verdict tiles
(acceptance criteria with how many were met, such as "4/4", testing strategy,
patterns and security considerations) with "N of 4 passed" and the failed
tiles' notes, Tests and checks (pitfalls, project checks, the security review's
findings by severity, red only for a critical or important one, and exploratory
testing, or **See notes on the web** when no structured block was stored), and
the changed files, flagged first. A section with nothing to show is left out.
`ReviewContent` also picks each row's words and colour, so the views only
render them: the pitfalls pill says the verdict (Passed, Failed or Not
assessed), and VoiceOver reads a file row as its name in its folder with its
lines added and removed in words, never a bare path. The bottom
bar holds **Request changes** and **Approve**, or **Approve on tablet or web**
for a change too large for the device. Each is enabled only while it can send
its decision (`ReviewModel.canRequestChanges` and `ReviewModel.canApprove`):
online, with no conflict showing, nothing on its way and nothing decided here.
Approving is described in [ios-approval-signer.md](ios-approval-signer.md)
and requesting changes below. At the
accessibility text sizes the bar is not pinned: its buttons follow the files,
stacked, and the verdict tiles, the check rows and the file rows stack their
parts, so no word breaks in the middle. The summary and
notes are shown as plain text, and `completion_notes` is never read.

The model keeps each review in the cache under `.review(taskID:)`, which holds
the last 20 opened, and shows the cached copy with the offline banner while
offline; the buttons wait for a connection. When the connection comes back the
model asks for the review once more, and until that answer shows the screen
stays as it was offline, banner and all: Approve, Request changes and their
keyboard shortcuts act only on a review read since the last connection
(`ReviewFreshness`). An answer asked for before the connection was lost shows
but turns nothing on, and a connection lost and regained during the reload asks
again. The buttons also wait for the review to be read again after **Reload**
on a resubmitted one, on coming back from a screen that covered it, and on
coming back from the background (`AppRouter.sceneChanged(to:)`, then
`cameToFront()`), since nobody would have heard of a lost connection in either;
no offline banner shows for those, unless the connection was lost as well. An
answer that lands while the review is covered or the app is in the background
leaves the buttons off for the same reason. Notes typed in an open Request
changes sheet stay, and its Send waits the same way. When reading the review
again fails though the device is online, or a refresh fails under an open
sheet, the app tries again every ten seconds while the review or its sheet
shows, since a sheet has no pull to refresh.
A 404 means the review no longer waits on the person, and the screen says so: nothing can then approve it or
send it back, the keyboard shortcuts included, and an open Request changes
sheet closes (W2821). A decision the server refuses with
a 409 reaches `ReviewModel.show(_:)`: **Already decided** names who decided and
what, and how long ago, and stays through a lost connection or a trip to the
background, and **Resubmitted** asks the person to reload, which fetches the
new version. An `already_decided` that names no decision, as for a task moved
out of Review, shows what a 404 does (`ReviewConflictState.noLongerWaiting`).
A file with a stored diff pushes `.reviewFile(ReviewFileTarget)`,
which carries the task, the file's index, the list's `files_version` and the
review's files, flagged first, so the diff screen can page through them.

### On an iPad: the review workspace

Beside the sidebar, the Review tab is the TabletReview artboard's two
columns (`StatusSplitView` with `SplitColumnWidth.reviewQueue`, a 300-point
queue): the queue, and the review workspace (`ReviewWorkspaceView`). A queue
row selects its review in the workspace instead of pushing it
(`AppRouter.selectReview(_:)`), and the row shows it is selected with a bar in
`stride-orange-ink` on its leading edge and the `.isSelected` trait. Until a
review is picked, the workspace asks for one (`review-workspace-pick`), and
once the queue is empty it says so instead (`review-workspace-empty`); which
it shows is `AppRouter.reviewDetail`. As with the Agents tab, the selection is
a reading of the tab's one stack, `paths[.review]` (`ReviewColumns`): its first
`.review(taskID)` is the selection and the routes after it are pushed in the
detail column, so a phone and an iPad share it and a change of width keeps it.

The workspace's model (`ReviewWorkspaceModel`, from
`AppRouter.reviewWorkspaceModel(for:)` and kept in `ScreenModels` like the
review screen's) holds the review screen's own `ReviewModel`, so the
decisions, a Request changes draft, Approve with Face ID or Touch ID and the
server's `approvable_here` rule are the phone's, and a `DiffModel` for the
file shown. The header (`ReviewHeader`) sits across the top with Request
changes and Approve beside it (`ReviewBarPlacement.header`); under it the
spec (`SpecPane`) and the file (`DiffScreenContent`) sit side by side, 0.85
to 1.15, each scrolling on its own. The spec is the phone's sections with
each acceptance criterion as a line after the summary
(`ReviewContent.specSections`, `ReviewCriteriaSection`): a check, a cross or
a dash in the verdict's ink, with VoiceOver reading the criterion and its
status as the value. The file shown starts at the first one with a stored
diff, flagged first (`ReviewWorkspaceModel.firstFile`); a file row selects
its file beside the spec rather than pushing it, and is marked selected. A
new file list, after a reload or a live update, starts again from its first
file, and a reload with the same list keeps the file picked. Below the spec,
while Approve shows, a line says Approve still asks for Face ID or Touch ID.
Where the detail column is narrower than 560 points, as on an upright iPad,
and at the accessibility text sizes, the header, the buttons, the spec and
the file stack in one scrolling column instead (`ReviewWorkspaceLayout`). At
those sizes the buttons stack too and come after the spec, as the phone's
come after the files (`ReviewBarPlacement.followsSpec`). Side by side, a
spec column narrower than 320 points, which is every iPad but the widest,
shows the verdict tiles one to a row
(`ReviewWorkspaceLayout.tilesInOneColumn`), so their names do not break into
syllables. The column's width is measured on a frame with zero minimums, so
content wider than the column never widens the frame it is measured on. The
inline Approved and Changes requested toasts cast no shadow
(`DecisionToast(floats: false)`). An iPad shows a file on its own screen only
in a compact window, where the Review tab is the phone's. After a decision the decided review
stays picked with its toast while other reviews wait, and **Next** picks the next review in the
queue. Once the queue is empty too, the workspace drops a review decided on this iPad from the
Review tab's stack (`AppRouter.closeDecidedReviewIfQueueEmpty()`, watched through
`closableDecidedReview`) and shows the empty queue's message with no **Next**, so a review that
arrives later asks to be picked rather than bringing the decided one back. A review decided
elsewhere (Already decided) stays, as does one with a file screen pushed over it until that
screen goes. The phone's review screen, and an iPad in a compact window, keep the toast and
**Next**.
The design's keyboard shortcuts (J, K, F, A and R) work the picked review, and
the workspace's footer names them (`ReviewShortcut`, `ReviewShortcutFooter`).

## A change too large for a phone

Only the server decides whether this device may approve a review: the app
reads the review's `approvable_here` and never works out a limit from the size
(`ReviewModel.approvableHere`). When it is false, a notice above the verdicts
(`ReviewLargeNotice`) says **Too large to approve on a phone**, the change's
size from the response's `size` ("14 files and 652 changed lines", the lines
alone when `files_unknown` is true, or the files alone when no line changed, as
in a change that only renames files, `ReviewChangeSize`) and where it can be
approved, and the bottom bar's **Approve on tablet or web** replaces Approve.
That button opens the web's Review page with the task selected,
`StrideWeb.review(taskID:)` (`/review?task=ID&web=1` on the Stride host, only when
`StrideWeb.isStridePage` passes it), in the system browser; it sends nothing and
needs no key, and turns off once the review is decided here. **Request changes**
stays available. When the server refuses an approval with
`422 too_large_for_phone` though the review said `approvable_here` true, the
model keeps the guard on for that review (`RefusedReview`, by its
`review_requested_at`) and loads it again; a resubmitted review is judged
afresh. A 403 is not the guard. A 403 `plan_required` on the challenge or
the approval (the person's plan, or the task's board, no longer includes the
app) shows the locked panel's words, "The app is part of the Organization
plan", with its **See the plans** link to `StrideWeb.pricing` inside the
notice (`PlansLink`), and is never sent again; any other 403, one whose body
the client cannot read included (`CallFailure.isForbidden`), says the person
may no longer approve.
The web's Review page selects the task its `task` parameter names when that
task waits on the person, and the oldest otherwise. Start a debug build with
`-StrideStubSignIn allow -StrideStubLargeReview` to have every review answer as
one no phone may approve. Add `-StrideStubReviewWorkspace large` instead to have every review
answer as a 14-file change a tablet may approve (`FixtureAPI.largeReviewOnTablet`),
or `-StrideStubReviewWorkspace empty` for an empty queue (`StubReviewWorkspace`), or
`-StrideStubReviewWorkspace last` for a queue that holds its first review until a decision on it
is sent and answers empty from then on (`StubLastReviewQueue`).
Add `-StrideStubSignIn allow -StrideStubPlanRequired` instead to have every
approval challenge, approval and request for changes answer 403 `plan_required`.
Follow it with `forbidden` for a 403 that is not `plan_required`, whose body the
client cannot read (Not allowed, no plans link), or with `gone` for a 404 (the
review shown as no longer waiting).

## Requesting changes

**Request changes** opens `RequestChangesSheet` with a `RequestChangesModel`
from `ReviewModel.openRequestChanges()` (design section 6.7). Across the top
are Cancel, the title and Send; below them the task, the required **What needs
to change** field, which takes the keyboard's dictation, one chip for each
failed verdict with a note (`ReviewContent.findings`, pitfalls included), and
who gets the note. A chip adds its verdict's note to the end of the text once.
Send stays off until the text holds something visible: text that is only
spaces, line breaks, control, format or combining characters is refused, as
the server refuses it, and so is text over 10,000 codepoints. Offline it waits
and says it needs a connection. At the accessibility text sizes the title,
Cancel and Send each take their own line, so German's longer labels still
fit without a word breaking (side by side on an iPhone, "Abbrechen" broke in
the middle), and the task's identifier sits above its title; the title wraps at every size rather
than being cut off. Cancel and
Send use `NavButtonStyle` and the chips `ChipButtonStyle`: off, each reads in
ink-3 at full strength, where `.buttonStyle(.plain)` would fade it below the
4.5:1 contrast the accessibility audit checks.

Send asks for no Face ID. `RequestChangesFlow` posts the trimmed notes to
`POST /api/me/reviews/:task_id/request_changes` with the `review_requested_at`
the screen loaded and a new UUID as its `Idempotency-Key`, and a request that
never reached the server is sent once more with the same key and body, as an
approval is. The notes go only to that endpoint and are never logged. A 409
closes the sheet and shows Already decided or Resubmitted, a 404, or a 409 for
a review nobody decided, closes it and says the review is gone, and a 403, a 422 or any other failure stays in the
sheet with the notes kept; a 403 `plan_required` says so with the locked
panel's words and the **See the plans** link under them, as on the review
screen. Once sent, the toast says "Changes requested. W2701
is waiting for Claude to pick up the changes." (decision 10: the task stays in
Review until the agent picks the changes up), and Next opens the next review.
As after an approval, the screen asks nothing more, a load already on its way
is dropped and the cached copy is forgotten.

A note typed on the review's notification that was not sent
([Replying to a review](ios-push-registration.md#replying-to-a-review)) fills
the field when the sheet next opens for that review, once: `KeptReviewNotes`
hands it over and drops it. Cancel, and closing the sheet by hand, discard it
like any text in the sheet, while a route that closes the sheet puts it back as
it was left. Unchanged and for the same submission it goes out with the key it
was first sent with, so a reply whose answer was lost is not decided twice;
edited, or for a newer submission, it gets a new key. The notice's tap opens the
review and its sheet (`ReviewModel.askForRequestChanges(while:)`), at once or
when the review can take changes, and opens nothing over New task, over another
sheet or once the person went elsewhere. Start a debug build with
`-StrideStubSignIn allow -StrideStubOpenReview kept` to see the sheet with a
made-up note in it.

## The diff screen

`DiffView` shows one file of a review, read only, through `DiffModel`. Its title
is the file's name; the header under it holds the Flagged pill, the lines added
and removed, the language and the file's place in the list ("1 of 6"), then the
full path. The body is the unified diff with its line numbers, a + or − marker,
the server's highlighting and wrapped lines; the app highlights nothing itself,
and a language with no lexer is plain text. Each reviewer's note sits under the
line it names, and a note on the whole file, or on a line the diff lacks, sits
above the diff. VoiceOver reads each line as "Added, line 2", "Removed, line 2"
or "Line 1", with its text as the value. A capped diff says so, and a binary
file says it has no diff to show.

**Back to verdicts** returns to the review, and **Previous file**, **Next file**
and a swipe move through the files that have a stored diff, wrapping at either
end, so no file is reached by a swipe alone; with one such file, Previous file
and Next file are disabled. Pinned under the diff, Previous file is its arrow
alone, a tap target wide, and VoiceOver reads its name. At the accessibility
text sizes the three buttons follow the diff, stacked, each in words, as the
review's do, and a pinned bar narrower than 375 points, as in an iPad's
narrowest window, stacks them the same way (`DiffBarLayout`): beside Previous
file the two worded buttons have too little room there for the longest
locales' words above the default text size. The model keeps each file in the
cache under `.reviewFile(taskID:index:filesVersion:)`, which is stored only while
its review is cached, and shows the cached copy with the offline banner while
offline. A 409 means the files changed: the model reloads the review, stores
it, finds the same path in the new list and asks again, and a path the new list
lacks, a second 409 or a 404 shows that the file is gone. The diff text is shown
as plain text, never run or linked.

## The read-only task

`AppRoute.task(TaskTarget)` shows `TaskDetailView`, which reads
`GET /api/me/tasks/:id` through `TaskDetailModel`: the identifier, priority,
column and title, then the description, the acceptance criteria, the key files,
the security considerations and the comments, each section with its own empty
line when the task has none, as a task captured on the phone does. The server's
text is shown as plain text, never as Markdown or links. A target opened from a
mention sets `opensAtComments`, and the screen opens scrolled to the comments
once; a refresh does not scroll again. When the server holds more comments than
it sent, **Older comments are on the web** opens the task's page,
`StrideWeb.task(boardID:taskID:)`. An archived task shows its spec under a
notice that it was archived.

Both web pages, and the Target screen's, are paths the app's associated
domains claim, so `StrideWeb` adds `web=1` to their links and the site
association leaves a link with it to the browser
([universal-links.md](universal-links.md)); without it, the link would come
straight back into the app.

The model keeps each task in the cache under `.task(taskID:)`, the last 20
opened, and shows the cached copy with the offline banner while offline; it
asks again when the connection comes back. A 404 means the task is no longer
on the person's boards: the screen says so, offers the task's page on the web
and drops the cached copy, so it never reopens offline. A Boards card, a Goal
screen's task row, a push and a link open it; opened from the iPad's Agents
detail column it is a sheet (`TaskSheetView`). A target opened from a review
push whose review was already decided sets `alreadyDecided`, and the screen
says so above the spec (`TaskDecidedNotice`, "Already decided").

## Taps and links

A tap on a push or on its Open action, a widget tap and a universal link all
open the app through one route table (design section 6.20). Each becomes a
`Route`:

- `Route(push:)` reads the string keys the server sends beside `aps`
  (`kind`, `task_id`, `board_id`, `target_id`). A review request opens the
  review, a released or expired claim and a failed goal hook open Now on
  their card, a reviewed task the read-only task, a mention the task at its
  comments, a finished goal the Goal screen, a target's change the Target
  screen, a waiting agent, a hook failed for an agent and an agent gone silent
  the Agents side of the Agents tab and a quiet-hours summary Now. An unknown
  kind, or one whose screen needs an id that is missing or not plain positive
  digits, opens Now at its top.
- `Route(url:)` takes a widget tap, on the `stride-widget` scheme
  (`WidgetLink`, which no other app can claim because the app does not
  register it with iOS; [iOS Widget](ios-widget.md#taps) has its
  addresses), and a universal link on one of the six app pages in
  [universal-links.md](universal-links.md) (the seventh claimed path, the
  sign-in callback, belongs to the sign-in session; reaching `Route` it is a
  page with no screen and opens on the web). A task link opens its review, or
  the task at its comments when it links to a comment (`#comment-`). Any other
  Stride page, a path with a trailing slash or an empty segment, and a link
  the app itself opened on the web (`web=1`) open in the browser. Another
  site's address and any other scheme open nothing, so the app never sends
  the browser to a page it was handed from elsewhere.

`RouteResolver` then asks the server whether the route still applies before
anything opens, and picks a `RouteDestination`:

| Route | Asks | When it no longer applies |
|---|---|---|
| A Now card | `GET /api/me/decisions` | The task, or the goal for a failed goal hook |
| A review | `GET /api/me/reviews/:id` | 404 from a push: the task saying it was already decided. 404 from a link: the task, as below. 403 from a link, a board whose plan does not include the app: the task's page on the web |
| A task, from a link | `GET /api/me/tasks/:id` | Archived, gone (404) or on a board whose plan does not include the app (403): the task's page on the web |
| A goal, from a link | `GET /api/me/goals/:id` | Gone (404) or on a board outside the plan (403): the goal's page on the web |
| A target | `GET /api/me/targets/:id` | 404, for anyone who may not view it: the Goals list after a push, Targets after a link |
| A board | `GET /api/me/boards` | Not on the person's boards: the board's page on the web |

A task from a push and a goal from a push are not asked about: their screens
say themselves when the task or goal is gone. When a check cannot reach the
server, the route opens its screen unchecked, which shows its own offline or
error state. A route never approves, moves or sends anything.

`AppRouter.open(_:)` runs the check and opens the destination: a review on the
Review tab, a task or a board on Boards, a goal or a target on Agents, each
from its tab's first screen, and Now scrolled to the card, with the filter set
to show every kind (`NowModel.focus(on:)`, which asks for the list again when
the card is not in it yet). It closes Settings and the notifications prompt,
and keeps a New task draft open over the new screen. A web destination comes
back to `RootView`, which opens it in the browser with `web=1`
(`StrideWeb.onWeb`) so the link does not come straight back into the app. A
check that is still on its way when the device signs out, or when a newer
route arrives and cancels it, opens nothing.

Pushes arrive through `StrideAppDelegate`, the notification centre's delegate
from launch, which turns the banner tap and the Open action into a route, opens
nothing for a dismissal, and then calls iOS's completion handler on the main
thread ([Opening a push](ios-push-registration.md#opening-a-push)). A text typed
on a review's notification is not a route and opens nothing; the notice that it
was not sent is one, a review from `.notice`, which also opens Request changes. Links
arrive through `RootView`'s `onOpenURL`, which hands each to
`RouteInbox.receive(url:)`: a Stride page the app has no screen for comes straight back, marked `web=1`, for the browser, signed in or not,
and another site or scheme names nothing. Both hand the route to `RouteInbox`,
which keeps the latest one until the shell is on screen, so a tap that opened the app before its sign-in finished still lands
once the person is signed in.

## The corner buttons and the badge

**New task** and the person's avatar, which opens **Settings**, sit in the top
corner of Now on a phone. On an iPad **New task** sits above the sidebar's
rows, and the avatar is the last row, **Settings**, as the TabletReview
artboard draws it, so every tab can reach both. On a phone they are a row in the screen, above the large title, rather
than navigation bar items, because bar items do not grow with the text size.
Each tab's first screen hides the navigation bar; the screens pushed after it
show theirs, with the back button (`TabRoot(tab:isPushed:)`, until each route's
own screen is built). On an iPad the first screen shows its empty bar only while the
sidebar is hidden, because the button that brings the sidebar back is then in
that bar. Each corner button is a 44-point target. **Settings** opens the
Settings sheet ([iOS Settings](ios-settings.md)), whose **Close** button and
title are in the sheet's content for the same reason, and because the audit
fails the contrast of a glass bar button. **New task** opens the capture sheet
(`CaptureView`), described below. The avatar shows the person's initials from `GET /api/me`, and VoiceOver
reads it as Settings.

The Now tab's badge is `summary.waiting` from `GET /api/me/decisions`: every
item waiting on the person, counted before the list's cap of 100. A count of
zero hides the badge. On a phone it is the tab bar's badge; in the sidebar the
row draws the count as a pill of ink on surface, which reads the same on the
selected row and the other rows, in light and dark, because a list badge fails
the contrast audit on the selected row. VoiceOver reads the count as the tab's
value, as it reads a badge.

Each sidebar row is a plain button that draws its own selection, as the design
does: `stride-orange-ink` text on a `stride-orange-soft` background, with the
selected trait for VoiceOver. The list's own selection sometimes fills the row
with the tint and draws white text on it, which in dark, where the tint is
light, falls far below 4.5:1. The shell asks for both again each time the app
becomes active, and a failed answer leaves what it already shows.

## New task

The capture sheet (design 6.11, `Capture.dc.html`) has Cancel, its title and
Save across the top, stacked at the accessibility text sizes, then the board,
Work or Defect, the title, one sentence about it and a hint that the
keyboard's microphone dictates. `CaptureModel` offers only the boards the
person can change (`owner` or `modify` access), grouped as the Boards picker
groups them, and the server checks the access again. Save sends
`POST /api/me/tasks` with the text as typed and nothing added; the server
stores the task at the end of the board's Backlog with `created_via: "mobile"`.
After a save the sheet says where the task went and that acceptance criteria
and key files are added on the web before it moves to Ready, clears the two
fields for another task, and Cancel reads Close; the Boards tab asks for its
counts again. A refused title shows under the field; a read-only board, a
board no longer shared, a missing or full Backlog and a plan without the app
each say why in a notice, and the first two drop the board from the picker.
Offline, the cached boards show and Save waits for the connection. With no
answer from the server and nothing cached, the sheet says it is offline with
nothing saved, or that it couldn't reach Stride with a Reload button, rather
than that there is no board. One save runs at a time, and the view only reads
what `CaptureModel` decides (the board row, the picker, the Cancel or Close
label and Save's hint). The sheet opens on the board last saved to
(`LastCaptureBoard`, kept in the app's defaults), which a sign-out forgets,
and a save still on its way at the sign-out is not remembered. A debug build
started with `-StrideStubCapture offline` shows the sheet offline, and
`-StrideStubCapture refuse-title` has every save's title refused with the
server's field error (`StubCapture`), which `CaptureUITests` checks on screen.

## The notifications prompt

The first time the shell shows after a sign-in, the router opens the Turn on
notifications sheet (design 6.2), which closes only through its Turn on and
Not now buttons and never shows again on that install once answered. On every
later start, and each time the app comes back to the front
(`AppRouter.cameToFront()`, which also calls `refresh()` and sends the device's
time zone when it changed), the router asks iOS
for the push token again when notifications are allowed. After Not now,
[Settings](ios-settings.md) offers **Turn on notifications**. [iOS Push Registration](ios-push-registration.md) has the prompt, the
token and the `-StrideStubNotify` stub.

## Seeing and testing it

Start a debug build with `-StrideStubSignIn allow` and press **Sign in**: the
shell then reads the fixtures in `mobile/shared/fixtures/`, so Now shows a badge
of 4, Review lists three reviews, one of them too large to approve on a phone,
and the avatar reads "Alex Example". `ReviewQueueModelTests` covers the queue's
order, sizes, states, cache and live updates, and `ReviewModelTests` the review
screen's sections, file order, offline copy and 409 states. `LargeChangeTests` covers the large-change guard, its counts, a server refusal and the web link, and `LargeChangeUITests` checks the guard without leaving the app (the test CI's gate runs), opens the web review from the notice's screen and fits German at the largest text. `ReviewConnectivityTests` covers the review through a lost connection: what it keeps showing offline, one reload when the connection returns, and a review decided meanwhile. Add `-StrideStubOpenReview` followed by `review`, `changes` or `kept` to open the queue's first review (`StubOpenReview`, task 4812) on Review once signed in, alone, with its Request changes sheet, or with that sheet filled from a note typed on its notification, which its `ReviewModel` opens on the first load that can take changes (`opensRequestChangesOnLoad`; a failed or offline load keeps the ask, and a review gone drops it) and never again; any other value opens nothing. `LaunchStubTests` covers both launch stubs: their parsing, opening once after sign-in, an open task winning over the review, the notifications prompt winning over Settings, and the Request changes ask through a gone, offline or failed load. `launchIntoReview` in `StubSignIn.swift` uses it, and `ReviewUITests`' Next test, `RequestChangesUITests.testRequestsChangesFromAReview`, `RequestChangesUITests.testAPlanThatLapsedFitsTheLargestTextInGerman` (which launches into the review and taps Request changes, in German at the largest text) and `ReviewWorkspaceUITests.testApprovesALargeChangeOnIPad` still get there by taps (W3013). `DiffUITests` and `LargeChangeUITests` launch into the review too; `FoldUITests` and `KeyboardShortcutUITests` keep their taps, for the reasons their doc comments give, and `SmokeUITests` taps on purpose. Add `-StrideStubOpenTask` followed by `top`, `comments`, `decided`, `archived`, `bare` or `gone` to open the fixtures' task on Boards once signed in (`StubOpenTask`); `decided` says its review was already decided, and `bare` is a long description with every other section empty (`FixtureAPI.bareTask`). `TaskDetailModelTests` covers the task's sections, empty lines, scrolling, cache and 404, and `TaskUITests` audits an archived task and a bare one in light and dark, the gone state, and the comments in German at the largest text. Add `-StrideStubTarget` followed by `open`, `viewer`, `notFound`, `noGoals`, `slipOnly` or `archived` to open the fixtures' target on Agents once signed in (`StubTarget`): as a read-only viewer gets it (`FixtureAPI.targetForViewer`), answered 404 for `notFound`, with no goals (`FixtureAPI.targetWithNoGoals`), at risk from its estimate alone (`FixtureAPI.targetSlippedOnly`), or archived (`FixtureAPI.targetArchived`), which shows the Archived pill beside the status. Add `-StrideStubTargets closed` to answer the Targets list with its second target closed to the person (`StubTargets`, `FixtureAPI.targetsWithOneClosed`, `can_open` false), so its row does not open, or `archived` to answer it with that target archived (`FixtureAPI.targetsWithOneArchived`), so its row shows the Archived pill (`AgentsUITests.testAnArchivedTargetsRowReadsArchived`). `TargetsModelTests` covers which rows open by `can_open`, and by `owner` when a server sends no `can_open`. `TargetModelTests` covers the header, the risk box and its reasons in every locale, the progress, the goal rows, the empty line, a viewer's copy shown, cached and reopened offline, the 404 and its copy in every locale, the cache, offline and the races, and `TargetUITests` audits the target in light and dark, opens a goal, opens a viewer's target from Targets, shows the slip-only, no-goals, archived and not-found states, the not-found copy in light and dark and in German at the largest text, and reads German at the largest text. Add `-StrideStubGoal` followed by `open`, `empty`, `gone` or `rug` to open the fixtures' goal on Agents once signed in (`StubGoal`): with a task in every column (`FixtureAPI.goalWithEveryColumn`), with none (`FixtureAPI.goalWithNoTasks`), answered 404, or shown first and answered 404 after it, as when the goal is archived while its screen is open. `GoalModelTests` covers the header, the groups in the web's order, the empty and archived lines, each task's route, the 404 and the goal archived while open, the cache, offline and the races, and `GoalUITests` audits the goal in light and dark, checks the groups' order, opens a review and a read-only task, shows the empty and gone states and the goal going on a refresh, and reads German at the largest text. `GoalsModelTests` covers the Goals list's filters and counts, the rows in the server's order across workspaces, each row's route, Show more, the empty, offline and cached states, a failed refresh, the reconnect and the races, and `GoalsUITests` audits the list in light and dark, checks the No target and Done filters, opens a goal, shows the empty state (`-StrideStubGoals empty`) and reads German at the largest text. `BoardsModelTests` covers the picker's groups, the header and chips, the cards' counts, Show more, the empty, offline and gone states, the races and the goal cards (a goal over its tasks, a later page's task joining its goal, an archived goal's tasks left alone and a column change dropping the goals), `BoardColumnSectionsTests` covers the grouping, the rows and the goal card's reading in English and German, `SnapshotTests.goalCardTitleHyphenatesInGerman` draws a long German goal title breaking with a hyphen at the largest text, and `BoardsUITests` checks the picker, the chips, Done, a card opening its task and a goal card above its indented tasks, audited in light and dark and in German at the largest text. `PromoteTests` covers what a promote sends, when the bar shows and Move and the checks can be tapped, the 100-card limit, offline, a read-only board, each refusal's notice, the selection kept or pruned across pages and on a refresh, and a stale answer, and `PromoteUITests` moves two tasks to Ready, audited in light and dark, picks every card, checks that a read-only board has no checks, and checks the bar at the end of the cards in German at the largest text. `ReviewUITests`
launches straight into the queue's first review, audits it in light and dark and opens its flagged
file; its Next test opens the review from the queue. `DiffModelTests` covers the diff screen's notes, header, highlighting,
paging, cache, 409 and 404, and `DiffUITests` reads its lines with VoiceOver,
audits it in light and dark and in German at the largest text, and pages with
Previous file, Next file and a swipe. Add `-StrideStubOpenURL` followed by an address to hand it to the app at launch, as iOS hands over a universal link (`StubOpenURL`). `RouteResolverTests` covers each push event, each web path, the paths that stay in the browser, a decided review, a cleared card, the target a person may not view, archived, gone and unreachable tasks and goals, a board outside the person's boards and the offline fallbacks; `RouteOpeningTests` covers where the router opens each destination, Now's focus, the sheets, a sign-out during the check, the inbox, the notification delegate and iOS's completion handler; and `RouteUITests` opens a review and a mention's comments from a link. `AppRouterTests` covers the screen
choice, the stacks and the badge, a sign-out after the workspace dropped a decided review, and `ShellUITests` opens every tab in light
and dark, the two sheets and the German tab names at the largest text size,
auditing each for accessibility, hides the iPad's sidebar and brings it
back, on the Agents tab's columns too, and checks the sidebar's board rows
and its Settings row. `SplitLayoutTests` covers the size-class choice, which
tab gets the columns, the bars' rules, the columns for the window's shape,
an out-of-date first report giving way to it while a first tap stands, and a selection kept across a
size change; `StatusColumnsTests` covers reading the Agents stack as a selection,
a detail stack and a sheet; `SidebarContentTests` covers the rows, the
selected row and what each row opens; and `StatusColumnsUITests`, on an iPad
only, opens a goal beside the list in light and dark, a task as a sheet over
it, turns the iPad with the goal kept, shows all three columns on an iPad
already lying down, and keeps an open task across a change of width. `ReviewWorkspaceTests` covers
the review workspace: the selection and its stack, the spec and the first
file, a file picked in the spec, a 14-file review a tablet may approve, the
decided review kept picked while other reviews wait and dropped once the queue is
empty, a review not decided here left open, a file screen over the review holding the
close, the empty detail and the layout's widths; and
`ReviewWorkspaceUITests` approves a large change beside the queue on an iPad
lying down, audited, turns the iPad to stack the spec and the file, audits the
workspace in both appearances and in German at the largest text, where the
buttons follow the spec, shows the empty queue's detail, shows a large
change no device may approve (`-StrideStubLargeReview`) with the large-change
notice and the web's Approve, and (`-StrideStubReviewWorkspace last`) shows
the empty detail without Next once the queue's last review is approved and the
queue answers empty, upright and lying down. With a file screen pushed over
that review, which a turn into a compact width (`-StrideStubNarrowLyingDown`)
and back leaves there, the queue beside it shows its empty answer while the
file holds the close, and Back then closes the review; lying down again, the
compact layout, which is the phone's, keeps the review with its toast and Next
once the queue is known to be empty. It runs on an iPad only. A debug build started with `-StrideStubNarrowLyingDown` lays the
shell out in a compact width while the window is wider than tall
(`StubNarrowLyingDown`), so that test turns the iPad to move from the sidebar
to the tab bar and back, as Slide Over or a narrow Stage Manager window does,
which XCUI cannot do. `-StrideStubWideLyingDown` does the opposite on a phone,
laying it out in a regular width while it lies on its side, so `FoldUITests`
turns an iPhone to move from the tab bar to the sidebar and back, as folding an
iPhone Duo does, and checks that a Request changes draft and a paged file
stay. `-StrideStubHoldDecision` holds a request for changes on its way until
the device has turned on its side and back upright (`StubHoldDecision`), so
`FoldUITests` sees changes sent before a fold land once, while the upright turn
builds the shell again, and the sheet close. An iPad upright is already regular, so there `FoldUITests` launches with
`-StrideStubNarrowLyingDown` and the turn moves it from the sidebar to the tab
bar and back. A file screen keeps its page there too: the iPad opens it on
its side, where the stub lays it out compact, and turns upright, where the file
screen sits over the workspace. `ScreenModelsTests` covers the kept models: the same model for a screen
built again, one per tab, a new one after the route leaves its stack or Next
replaces the review, none kept for a route off its stack, and none after a
sign-out.
