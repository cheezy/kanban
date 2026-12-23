# Android New task

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the New task sheet in `:feature:capture`, which
the extended floating button on Now (the rail's button on a tablet) opens:
which boards it offers, how a save reaches the server, what each answer
shows, what shows offline, and what a sign-out forgets. The endpoints are
`GET /api/me/boards` and `POST /api/me/tasks` in the
[API reference](api/README.md), the cache is in [Android Cache](android-cache.md),
the shell that holds the sheet is in [Android App Shell](android-app-shell.md),
and the sheet follows the iOS app's New task sheet and the AndroidCapture
board, which wraps the Capture board, of the Stride Mobile 1.0 design artifact.

## Where the boards come from

core:data's `CaptureSource` is what the sheet reads, and `CaptureRepository`
is the one the app builds (`CaptureModule` in `:app`; a debug build's stub
sign-in builds `StubCapture` over the shared fixtures instead):

- `boards` asks `GET /api/me/boards` and keeps the answer under
  `CacheKey.boards`, the key the Boards screen reads, under the cache epoch
  read before the request. When the request fails it answers the cached copy,
  and with no copy it answers `Failed`. Either way it leaves out the boards
  the person can only read, so a read-only board, or one no longer shared,
  never shows in the menu.
- `save` sends `POST /api/me/tasks` with the board, Work or Defect, the title
  and the description, left out when blank. The server puts the task in that
  board's Backlog with `created_via: "mobile"`. A save the server took keeps
  the board's id under `CacheKey.captureBoard`, under the epoch read before
  the request, so an answer that lands after a sign-out's wipe remembers
  nothing.
- `lastBoard` reads that id back, and `online` is `Connectivity`'s state.

## What the sheet shows

`CaptureViewModel` holds the sheet's state in `CaptureUiState`, kept in its
`SavedStateHandle`, so a rotation or a process restart keeps what was typed.
The menu files the boards as the Boards picker does (`CaptureSections`):
workspaces by name, then Personal, then Shared. The chosen board is the one
the person picked while the menu still offers it, else the board the last
save went to, else the menu's first.

| Answer | What shows |
|---|---|
| Saved | the green notice that the task was saved in that board's Backlog, with a reminder to add acceptance criteria and key files on the web; the title and description clear, the board and type stay, Cancel reads Close, and the Boards counts are fetched again |
| 422 naming the title | the server's reason under the title, which keeps what was typed |
| 422 `no_backlog_column` or `wip_limit_reached` | a notice that the board has no Backlog, or that it is full |
| 403 `plan_required` | a notice that the app is for boards in an Organization |
| 403, or 404 | a notice that the board is read-only, or no longer shared, and the board leaves the menu for another one |
| anything else | a notice that the task was not saved |

Save waits until a board is chosen, the title is not blank and the device is
online. While a save is on its way the fields cannot change and the sheet
cannot close; a session counter drops a save's answer that lands after a
sign-out, and an ask counter keeps only the latest boards list.

## Offline and unreachable

Offline the sheet still opens on the cached boards, says that saving needs a
connection, and keeps Save disabled; the boards load again when the device
comes back online. When the boards could not load and none were cached, it
says that nothing is saved on the device while offline, with no Reload, and
says Stride could not be reached and offers Reload, which asks again, while
online. With no
board the person can change, it says so and the board row cannot open.

## Sign-out

The shell calls `CaptureSession.forget` at Sign in, as it does for Now: the
form, the boards and the remembered board go, and the cache's wipe removes
`CacheKey.captureBoard` with every other entry.

## Tests

- `CaptureRepositoryTest` (core:data): the boards, cached and kept offline
  with the read-only ones left out, each refusal's result, and the board
  remembered only after a save the server took, never across a wipe.
- `CaptureViewModelTest`: opening, the chosen board, typing, a save and each
  answer, a board dropped from the menu, offline and back, a late answer after
  a sign-out, and the restored form.
- `CaptureSheetTest`: what each state shows, what TalkBack reads, the menu's
  radio rows, which action each control sends, and the board's sizes.
- `CaptureScreenshotTest`: the filled form, saved, a refused title, the
  longest title, the menu, offline, unreachable and no boards, in both themes
  at 100% and 200% on a phone and a tablet.
- `CaptureAccessibilitySettingsTest`: the sheet whole in German and Japanese at
  the largest text, Cancel and Save in the window at the largest display size
  too, and a long board name beside its chevron
  ([Android Accessibility](android-accessibility.md)).
- `ShellViewModelTest` and `ShellActivityTest` (`:app`): a sign-out forgets the
  remembered board, and a new configuration keeps the sheet and what was typed.
