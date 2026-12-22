# Android Boards

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Boards destination's first screen in
`:feature:boards`: where the boards and their columns come from, how the
picker groups them, where each count comes from, how Show more pages a
column, what happens when a board is gone, and what shows offline. The
endpoints are `GET /api/me/boards` and `GET /api/me/boards/{id}/columns/{name}`
in the [API reference](api/README.md), the cache is in
[Android Cache](android-cache.md), the task a card opens is in
[Android Task](android-task.md), and the screen follows the iOS app's Boards
screen and the AndroidBoard board of the Stride Mobile 1.0 design artifact.

## Where the boards come from

core:data's `BoardSource` is what the screen reads, and `BoardRepository` is
the one the app builds (`BoardsModule` in `:app`):

- `boards` asks `GET /api/me/boards` through `StrideApi` and hands the
  answer to the screen, which says whether it showed it. Only a list the
  screen showed is cached, under the cache epoch read before the request.
- `column` asks one page of a column. Only a first page the screen showed is
  cached, under the board and the column, so offline a column reads its first
  page. A 404 means the board is gone only when `GET /api/me/boards` no
  longer lists it: the repository then forgets the board in the cache and
  answers `Gone`. A column renamed on the web answers 404 too, so a 404 for a
  board the list still has, or one whose list read fails, is `Failed` and
  keeps the cache.
- `cachedBoards` and `cachedColumn` read what the cache kept, with its fetch
  time, and `online` is `Connectivity`'s state.

`BoardMapping.kt` turns the responses into `Board`s and `ColumnPage`s. A card
keeps its `parent_id` and a page its `goals` list, in the model and in the
cache, for the goal cards the screen draws. Any failure other than a gone
board becomes `Failed` in the repository, so no client or cache exception reaches
the view model. A debug build's stub sign-in reads the fixtures through
`StubBoards` instead, which keeps nothing.

## What the screen shows

`BoardsViewModel` puts everything in `BoardsUiState`, and `BoardsScreen` only
draws the parts its `items` list names:

- **The picker**: the chosen board's initials, its name, a Read-only pill on
  a board shared from another Organization, and a status line of idle agents
  and Ready. A tap opens a menu of every board as wide as the picker's row.
- **The groups**: `BoardSections` files the boards as section 5.1 of the
  design says: the Organization workspaces by name in the reader's language,
  then Personal, then Shared with you, each board by name, no group empty.
  The board the person is in stays chosen across reloads; the first board is
  chosen when it is gone or none was.
- **The column chips**: Backlog, Ready, Doing, Review and Done, each with the
  server's count. Done is read-only: its chip shows no count, its cards carry
  no check, and a line under the chips says so.
- **The cards**: the identifier, the priority dot, the label, the title and
  the criteria, key files and security counts, as plurals. On a Backlog the
  person may change, each card carries a check that selects it; a tap on a
  card opens the read-only task screen.
- **The goal cards**: a task's goal heads its tasks, as the next section
  says.
- **The states**: loading, no boards, nothing saved offline, an empty column
  ("Nothing in Backlog."), the offline banner with the oldest fetch time of
  what shows, and the gone board's notice.

## Goal cards

`BoardColumnSections` sets a column's cards under the goals its pages name,
as the iOS app does. A goal's small violet card stands at its first task's
place in the column, with the goal's other tasks of the column after it in
column order and set in 16 dp. A task with no goal keeps its place, and so
does a task whose goal the pages did not name, such as a goal archived
between loads. The card shows Goal, the identifier, done of total from the
page's `goals` list (the web's own fraction) and the title; it opens nothing,
and TalkBack reads it as one element through the `boards_goal_card` string.
Each column builds its own groups, so a goal with tasks in two columns has a
card in each. At the largest font scale the done of total moves under the
identifier. The goal cards are never counted: a chip's count is still the
server's task count.

## Counts come from the server

The app never counts cards. A chip shows the count the boards list gave,
and the chosen chip shows the total of that column's newest page instead,
when that page was asked for after the list. `BoardColumnTotals` keeps each
page's total with the number of the ask that fetched it, and one counter
numbers list and page asks alike, so an answer asked for before the count
that shows never replaces it, and a list asked for later replaces every total
asked for before it.

## Show more

A page holds 100 cards. When a page has a `next_page`, Show more asks it and
adds its cards under the ones that show, leaving out any card already shown.
A goal both pages name keeps the later page's counts, and a later page's task
joins its goal's group rather than starting a second one.
When the next page's total differs from the first page's, the column changed
under its pages, so the screen drops them and reads the column again from
page 1. A column of exactly 100 cards has no next page and offers no Show
more.

## A board that is gone

When a column answers 404 and the boards list no longer has the board, it
leaves the picker, a notice says it is
gone, and the first remaining board shows. The repository has already called
the cache's `forgetBoard`, which removes the board's columns and its row in
the cached boards list, and refuses any store of them whose epoch was read
before the forget. The view model also remembers the ask that found the 404,
so a boards list asked for earlier never brings the board back.

## Offline

A failed load keeps what shows and marks it offline. With nothing showing,
the list and the column come from the cache, marked offline with their fetch
time; with nothing cached, the screen says nothing is saved. When the device
comes back online, the list and the column are fetched again.

## Moving Backlog tasks to Ready

On a Backlog the person may change, each card's check picks it, up to 100
picks. With one or more picked, a bar under the list holds the "Review them
before Done" switch, Clear and "Move N to Ready"; a heading over the cards
says what the checks are for. Done, Ready and the other columns, and a
read-only board, show no checks.

- **The call**: `BoardSource.promote` sends `POST /api/me/boards/{id}/promote`
  with the picked task ids and the switch as `needs_review`.
  `BoardRepository` turns the answer into a `PromoteResult`: `Moved` with the
  moved and already-Ready counts, or the refusal the status and its `error`
  name (403 forbidden, 404 gone, 409 a task moved at the same moment, 422
  `not_promotable`, `wip_limit_reached` or `no_ready_column`). Anything else
  is `Failed`.
- **All or nothing**: the server moves every picked task or none, so the app
  never shows a partial move. A refusal shows a notice that says why and keeps
  the picks and the switch, so the person can change them and try again. A
  move shows how many moved and how many were already in Ready, clears the
  picks and reads the column again.
- **Offline**: the checks and the switch still work, Move is disabled, and a
  line in the bar says moving needs a connection.
- **The picks survive**: the chosen board, the picks and the switch live in
  the view model's `SavedStateHandle`, so a rotation or a process the system
  ended brings them back. Another board or column, a sign-out, a board turned
  read-only, and a reload that no longer lists a picked task drop them; picks
  on a page that has not shown yet stay until the column has no next page.
- **A late answer**: an answer to a move asked before another board, column
  or sign-out is dropped.

### Picking a goal

On the same Backlog, each goal card has a check of its own beside it (W3040).
Picking a goal picks all of its Backlog tasks: they show picked with a locked
check, which TalkBack reads as "Picked with its goal", and the goal card gets
the orange edge. TalkBack reads the goal's check as "Select G512" with the
hint "Moves all of this goal's Backlog tasks to Ready." Clearing the goal's
check unpicks it and leaves its tasks unpicked.

- **What is sent**: the picked goals go in `goal_ids` beside the picked tasks
  in `task_ids`; a task under a picked goal is not sent again, since the server
  expands a goal to its live Backlog tasks itself. A promote of goals alone
  leaves `task_ids` out.
- **Counting**: a goal counts once in "Move N to Ready", and goals and tasks
  share the 100-pick limit. Picking a goal frees the picks of its tasks, so a
  goal can still be picked at the limit when its tasks are among the picks.
- **The answer**: the notice gives the server's counts, the goal's tasks
  included. When a goal comes to more than 100 tasks the server answers 422 on
  `goal_ids`, which is `PromoteResult.GoalTooLarge` and says so; a goal that
  is archived or has no Backlog task left is 404, `Gone`. Both keep the picks,
  as a 403, a 409 and Ready's WIP limit do. Offline a goal's check stays on
  and only Move waits.
- **Later pages and lost processes**: a task a later page shows under a picked
  goal shows picked with it, and the picked goals live in the
  `SavedStateHandle` with the tasks.

The bar is the AndroidBoardPromote board of the Stride Mobile 1.0 design
artifact; its strings are the `boards_promote_*` msgids of the `mobile`
gettext domain.

## The shell

`MainActivity` hands the shell `BoardsRoute` as the Boards destination's first
screen and gives `ShellViewModel` the view model as a `BoardsSession`: the
shell calls `start` when it shows signed in and on a return to the front, and
`forget` at Sign in, which drops every answer in flight. `openBacklog(boardId)`
selects Boards and asks the screen to open that board on its Backlog, and
`openBoard(boardId)`, for a link to a board, on the column that shows; a board
the shown list leaves out opens once the boards are read again. The
chosen board lives in the view model, so the shell pushes no route for it
([Android App Shell](android-app-shell.md)).

## Tests

- `BoardRepositoryTest` and `CacheBoardTest` in core:data: the requests, what
  is cached and when, the 404 and the forget.
- `BoardsViewModelTest`, `BoardsModelTest` and `BoardsScreenTest` in
  feature:boards: the grouping, the counts and their order, Show more, the gone
  board, offline, and what the screen draws and sends.
- `BoardPromoteTest` in core:data: the promote request and each answer and
  refusal it maps.
- `BoardColumnSectionsTest` in feature:boards: a goal card at its first
  task's place, loose tasks keeping theirs, a later page's task joining its
  goal, a goal the page did not name, and done of total from the goals list.
- `PromoteTest` in feature:boards: the picks, the switch, the 100-pick limit,
  offline, a refusal keeping the picks, the counts a move shows, the picks
  across a lost process, and picking a goal: its `goal_ids`, the tasks it
  holds, its count and the shared limit, and its refusals.
- `BoardsScreenshotTest`: each state in light and dark, at 100% and 200% text,
  on the phone and the tablet, the goal cards, a picked goal, the promote bar,
  a move's notice and a refusal included.
- `PromoteScreenTest` on the emulator: picking two cards and moving them to
  Ready through the real view model, moving a goal's tasks, and TalkBack
  picking a goal from its check, with the accessibility checks.
