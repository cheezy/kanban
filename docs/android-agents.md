# Android Agents

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Agents destination's first screen in
`:feature:agents`: where the roster comes from, how it stays live, what each
row and goal card shows, what the switch's three sides do, what the Target and
Goal screens show, and what shows while loading, with nothing to show and
offline.
The endpoint is `GET /api/me/agents` in the [API reference](api/README.md),
the live channel is in [Android Live Channel](android-live-channel.md), the
cache is in [Android Cache](android-cache.md), and the screen follows the iOS
app's Agents screen and the AndroidAgents board of the Stride Mobile 1.0
design artifact.

## Where the roster comes from

core:data's `AgentSource` is what the screen reads, and `AgentRepository` is
the one the app builds (`AgentsModule` in `:app`):

- `load` asks `GET /api/me/agents` through `StrideApi` and hands the answer
  to the screen, which says whether it showed it. Only an answer the screen
  showed is cached, under `CacheKey.agents` and the cache epoch read before
  the request, so an answer that set out before a sign-out is never kept.
- `live` follows `me:agents` through the app's `LiveUpdates`. Each push is
  the whole roster, the same body as the endpoint; the screen replaces what it
  shows with it and the repository caches it.
- `reconnects` says when the channel is live again after a break, and the
  screen loads again then, since a push may have been missed meanwhile.
- `cached` reads the kept roster with its fetch time, and `online` is
  `Connectivity`'s state.

`AgentMapping.kt` turns the response into an `AgentRoster` of `Agent`s and
`AgentGoal`s. A status the app does not know reads as idle, a missing count
as 0, and a failure of the client or the cache becomes a `DecisionError` in
the repository, so no exception reaches the view model. A debug build's stub
sign-in reads the fixtures through `StubAgents` instead, which keeps nothing.

## What the screen shows

`AgentsViewModel` puts everything in `AgentsUiState`, and `AgentsScreen` only
draws it:

- **The switch**: Agents, Targets and Goals, as tabs. The side the person
  picked is kept in the view model's `SavedStateHandle`, so it outlives a
  rotation and the process being stopped; a side this build does not know
  opens Agents, and a sign-out goes back to Agents. Goals counts the person's
  open goals and Targets the targets, each once its own list has answered.
  Targets shows the targets ([The Targets side](#the-targets-side)) and Goals
  the goals ([The Goals side](#the-goals-side)).
- **Working now**: a heading with how many agents are busy, then one card of
  rows. A row shows the agent's avatar, its name, its task (the identifier in
  the code type, then the title) or Waiting for review, when it was last
  active, and its pill. The pill reads Stuck for a stuck agent, then Doing,
  Review or Dormant by its status, and Idle otherwise; each pill says its state
  in words. A row opens nothing, idle or not, and TalkBack reads it as one.
- **Last active**: the time since `last_active_at` in its largest whole unit,
  as the locale's relative time says it ("22 minutes ago", "yesterday"), and
  No activity yet when the server sends none. A time after now, from a clock
  running ahead, reads as now. It counts again as the tab comes back and on
  each minute while it shows, as the iOS app does.
- **Goals**: a heading with the count of open goals, then core:designsystem's
  `GoalSection`, one card a goal, with its done fraction, the tasks waiting on
  the person in Review and Hook failed when the goal's last hook failed. A tap
  opens the goal on Agents' stack ([Android App Shell](android-app-shell.md)).
- **The Live marker**: the shell's top bar shows it beside Agents while the
  roster is current, and takes it away offline or after a failed reload.

Two agents with one name stay apart: a row's id is its owner's id and its
name. A roster with goals but no agent shows the goals without Working now.

## Loading, empty and offline

- While the first answer is on its way the screen shows three sunken rows, read
  by TalkBack as one label, Loading agents.
- With no agent and no open goal it says so in one line.
- Offline, or when a load fails before any answer came, it shows the cached
  roster with its fetch time, or says nothing is saved. A failed reload keeps
  the roster it shows and only takes the Live marker away. When the network
  comes back the screen loads again.

## Late answers and sign-out

The shell starts the screen through `AgentsSession` when it shows signed in
and on each return to the front, and forgets it at Sign in. The view model
counts sessions and versions: an answer that arrives after a sign-out, or
after a push already replaced what the screen shows, is dropped and not
cached, so the next person never sees the last one's agents.

`selectGoals` and `selectTargets` turn the switch for a tap from outside whose
target is gone: Goals after a push and Targets after a link
([Android App Shell](android-app-shell.md#taps-from-outside)).

## The Targets side

The Targets side follows the iOS app's Targets list and the AndroidTargets
board. core:data's `TargetSource` reads `GET /api/me/targets`, and
`TargetRepository` is the one the app builds (`AgentsModule`); a debug
build's stub sign-in reads the fixtures through `StubTargets`. As with the
roster, only an answer the screen showed is cached, under `CacheKey.targets`
and the epoch read before the request, and a failure becomes a
`DecisionError`.

`TargetsViewModel` puts the side in `TargetsUiState`, and the shell starts and
forgets it with the roster through `AgentsSessions`:

- **The heading and tiles**: Targets with how many are at risk, then one tile
  per status (On-track, At-risk, Missed, Complete) with its count, read by
  TalkBack as one. In a column narrower than a phone the tiles are two to a
  row, and at the largest text they stack one to a row.
- **The rows**, in the server's order: the name, the server's status as its
  pill (Unknown status for a value this build does not know) and Archived
  after it for an archived target, the done fraction as a bar, the due date
  with the forecast's p50 estimate when there is one, and the tasks done and
  goals. The dates are calendar dates, so each reads as the same day in every
  time zone.
- **Opening a row**: a row opens its Target screen, with a chevron, only when
  the server's `can_open` is true, or, when it sends no `can_open`, only when
  the person owns the target. Any other row is plain text with no tap.
- **Loading, empty and offline**: a skeleton read as Loading targets, a line
  when the person has no target, and offline the saved list under the banner
  with its fetch time, or that nothing is saved. A pull to refresh, or
  TalkBack's **Reload** action, asks again on this side alone; a failed
  refresh keeps the list and shows the banner. The Goals side and the Target
  and Goal screens refresh the same two ways.

A late answer, one after a newer answer showed or after a sign-out, is
dropped and not cached, as on the roster.

## The Goals side

The Goals side follows the iOS app's Goals list and the AndroidGoals board, as
section 6.19 of the design says: the person's goals across every workspace,
with their status, board and target. core:data's `GoalListSource` reads
`GET /api/me/goals`, and `GoalListRepository` is the one the app builds
(`AgentsModule`); a debug build's stub sign-in reads the fixture through
`StubGoalList`.

`GoalsViewModel` puts the side in `GoalsUiState`, and the shell starts and
forgets it with the roster through `AgentsSessions`:

- **The filters**: Open, Done and No target, each with the server's count. The
  app sends the chosen filter to the API and never filters on the device. The
  chips are radio buttons in a group named Filter goals, so TalkBack says
  Selected or Not selected beside the orange, and they wrap at large text. Two
  lines of chips are 16 dp apart, the switch's line and the filters' too, not
  the board's 10: any closer, the 32 dp chips' 48 dp touch areas overlap and
  the emulator's accessibility check cuts one short.
- **One list for each filter**: a filter keeps its own rows, total and next
  page, and shows them at once when it is chosen again, while its first page
  is asked for again. A sign-out clears the lists and goes back to Open.
- **The rows**, in the server's order: the identifier and title, the done
  fraction, or Hook failed or Done in its place, the bar in the status colours,
  how many tasks wait on the person and how many are in progress, the board,
  and the target or No target. A tap opens the Goal screen by the goal's id, so
  two workspaces' goals with one identifier stay apart.
- **Show more** asks for the next page, 100 goals at a time, and waits while it
  is on its way. When the page's total differs from the total its first page
  gave, a goal came or went meanwhile, so the filter is read again from page 1
  rather than showing a goal twice or missing one.
- **Loading, empty and offline**: a skeleton read as Loading goals, No goals
  match this filter under the filters, and offline the filter's saved goals
  under the banner with their fetch time, or that nothing is saved. A pull
  refreshes the chosen filter alone; a failed refresh keeps the list and shows
  the banner.

Only a filter's first page is cached, under `CacheKey.goals(filter)` and the
epoch read before the request, and only when the screen showed it. An answer
that arrives after a newer first page of its filter, or after a sign-out, is
dropped.

## The Target screen

A target opened from the list shows over the Agents board, under the title
Target with the navigation bar still below it, as the AndroidTarget board
draws. core:data's `TargetDetailSource` reads `GET /api/me/targets/:id`, and
`TargetDetailRepository` is the one the app builds (`AgentsModule`); a debug
build's stub sign-in reads the fixture through `StubTargetDetail`.

`TargetViewModel` puts the open target in `TargetUiState`:

- **The header**: the name, the status pill, Archived after it for an archived
  target, and the due date with the estimate, as on the list's row.
- **Why it's at risk**: a box only on an at-risk target whose `risk` gives a
  reason, as section 6.17 of the design says: the slip, as one sentence with
  both dates, and each stalled goal with its agents and whether each is Stuck,
  Dormant or both. The sentences come from the answer's structured fields,
  never from free text. An at-risk target with no `risk`, and a missed one,
  show no box.
- **The progress**: a bar, the percent and tasks done, and the estimated
  finish, marked when the server says it slipped and left out when there is
  no estimate.
- **The goals**, in the server's order: the identifier and title, the goal's
  tasks as a bar with its fraction, or Hook failed or Done in place of the
  fraction, how many wait on the person and how many are in progress, and the
  board. A tap opens the goal. A target with no goals says so.
- **The web**: the top bar's button opens the target's page on the web
  (`StrideWeb.target`) in a Custom Tab, for a person who only views the target
  too. The app edits nothing here.

The answer decides who sees it. Any 200 is shown and cached under
`CacheKey.target`, whatever its `owner` says, as on the web. A 404 removes the
cached copy first and then clears the screen for "This target can't be
opened", with Show Goals leading to the Goals side of Agents; an answer that
set out before the 404 is dropped, and a later failure never reads the cache
for that target ([Android Cache](android-cache.md#forgetting)). Any other
failure keeps what shows, or shows the saved copy, under the offline banner
with its fetch time.

The target loads as its screen opens, on each return to the front, on a pull
and when the network comes back; a rotation loads nothing. A target answered
after another one opened, or after a sign-out, is dropped.

## The Goal screen

A goal opened from its card on the Agents board, from the Goals side or from
its row on a target shows over that screen, as the AndroidGoal board draws,
with the navigation bar still below it. The top bar is titled with the goal's
identifier once the goal shows and Goal until then, and its back arrow is named
Back to the target over a target. core:data's `GoalDetailSource` reads
`GET /api/me/goals/:id`, and `GoalDetailRepository` is the one the app builds
(`AgentsModule`); a debug build's stub sign-in reads the fixture through
`StubGoalDetail`.

`GoalViewModel` puts the open goal in `GoalUiState`:

- **The header**: the name, the identifier and board, the done fraction with a
  bar in the status colours, the agents in the locale's list format, and Part
  of the target when the goal belongs to one. The counts are the server's
  `counts`, archived work included, so they match the target's row; the app
  never recounts them from the tasks below.
- **The groups**: Backlog, Ready, Doing, Review and Done, in the web's order
  whatever order the answer uses, each with its count. An empty group says
  Nothing in its column, and Done ends with how many of its tasks are archived.
- **A task's row**: the identifier and title, its agent, and its time in the
  column, counted from the server's `in_column_since` and read by TalkBack in
  words. It counts on at each new minute while the screen shows.
- **A tap** opens the task's review, over the goal, only when the task needs a
  review and the server says this person can review it (`reviewable`); any
  other task opens read-only through `ShellRoute.Task`. The column alone never
  decides it.

A 404, as for an archived goal, removes the cached copy first and then clears
the screen for a sentence saying the goal is gone, with Show Goals leading to
the Goals side of Agents. An answer that set out before the 404 is dropped,
and a later failure never reads the cache for that goal
([Android Cache](android-cache.md#forgetting)). Any other failure keeps what
shows, or shows the saved copy, under the offline banner with its fetch time.
The cache keeps the last 20 goals opened, under `CacheKey.goal`. A goal loads,
and a late answer is dropped, as on the Target screen.

## Beside the rail

On a window of 600 dp and wider the board is a list with the picked target or
goal beside it, and a task opened from there takes the detail's place. The
shell reads the columns from its one Agents stack
([Android App Shell](android-app-shell.md#wide-windows)) and
`StatusListDetailPane` here lays them out. No artboard draws them. No row is
drawn as selected, and until a pick the detail says "Pick a target or a goal to
see it here." The list can be as narrow as 256 dp, so a row's pills, a
section's count and a filter's long label go onto another line there instead of
being cut.

## Tests

`AgentRepositoryTest` covers the mapping, the cache and the pushes;
`AgentsViewModelTest` the states, the switch, the late answers and the
network; `AgentsScreenTest` the rows, pills, headings, taps and TalkBack
labels; `LastActiveTest` and `LastActiveUnitTest` the relative time; and
`AgentsScreenshotTest` each state in light and dark, at 100% and 200% text, on
a phone and a tablet. For Targets, `TargetRepositoryTest` covers the mapping
and the cache, `TargetStatusTest` each status the contract names through the
real client, `TargetsViewModelTest` the states, opening, refresh and late
answers, `TargetsScreenTest` the rows, tiles, taps and pull, `TargetDaysTest`
the calendar dates, `StatusTileTest` the tile's TalkBack text, and
`TargetsScreenshotTest` each state as the roster's are.
`StatusListDetailPaneTest` covers the columns' widths, a hinge, the pick and
the task in the detail's place, and `StatusListDetailPaneScreenshotTest` draws
them on a tablet and at their narrowest.

For the Goals side, `GoalListRepositoryTest` covers the mapping and the cache
of each filter, `GoalListStatusTest` each status the contract names and the
filter and page the request carries, `GoalsViewModelTest` the filters, Show
more, a changed total, late answers, the saved copy, two workspaces and the
sign-out, `ListedGoalContentTest` what a row says, `GoalsScreenTest` what
TalkBack reads, the taps and the wrapping filters, `GoalsLocalesTest` the
filters and the empty line in every language, `GoalsScreenshotTest` each state
as the roster's are, `:app`'s `ShellActivityTest` a goal opened from the list,
and `GoalsTest` the same on a device.

For the Target screen, `TargetDetailRepositoryTest` covers the mapping, each
status and the cache, `CacheTargetTest` forgetting a target,
`TargetDetailContentTest` and `TaskSharesTest` the risk box, the progress and
the goal rows, `TargetViewModelTest` the 404, the saved copy, late answers and
the session, `TargetScreenTest` what TalkBack reads and the taps,
`TargetLocalesTest` the explainer and the not-found sentence in every
language, `TargetScreenshotTest` each state as the roster's are, `:app`'s
`ShellActivityTest` opening one from the list, and `TargetTest` the same on a
device.

For the Goal screen, `GoalDetailRepositoryTest` covers the mapping, each
status and the cache, `CacheGoalTest` forgetting a goal and the last 20 kept,
`GoalDetailContentTest` the header, the groups and where a row leads,
`GoalViewModelTest` the 404, the saved copy, late answers, the minutes and the
session, `EachMinuteTest`, `ColumnTimesTest` and `NameListsTest` the minute,
the time in the column and the agents' names, `GoalScreenTest` what TalkBack
reads and the taps, `GoalLocalesTest` the sentences in every language,
`GoalScreenshotTest` each state as the roster's are, `:app`'s `AppRouterTest`
and `ShellActivityTest` the title, the back arrow and the review and task over
the goal, and `GoalTest` a goal opened from its target on a device.
