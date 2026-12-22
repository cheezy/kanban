# Android Task

The Android app's task screen shows one task, read only. It is the AndroidTask
board of the Stride Mobile 1.0 design, and every screen that opens a task
opens this one.

## Opening it

A task opens through `ShellViewModel.openTask`, which pushes
`ShellRoute.Task` over the screen it was opened from, on the destination that
shows. The route carries a `TaskTarget`: the task's id, its board when the
caller knows it, whether to open scrolled to the comments, and whether its
review was already decided (a review push opened it). It never carries the
task itself, so the screen always loads it. `ShellRoute.Task` lives in the
app's `ShellState.kt` rather than in `feature:boards`, because a feature module
cannot depend on another, and every destination can open a task.

A tap outside the app opens a task on Boards when what it was about is over: a
review already decided, or a card Now no longer has
([Android App Shell](android-app-shell.md#taps-from-outside)). Such a task can
open in the place of another. The old screen leaves after the new one shows, so
`TaskDetailViewModel.leave` names its task and clears nothing once another shows;
the Review and goal screens do the same.

The bar title is Task. The back arrow reads Back to Boards over a task opened
from Boards, and Back elsewhere. The navigation bar hides under a task and
shows again on the way back. Beside the rail, which stays, a task opened from a
goal takes the detail's place and the status list stays beside it
([Android App Shell](android-app-shell.md#wide-windows)).

## What it shows

`TaskDetailScreen` in `feature:boards` draws the task's identifier, priority dot,
column and title, then a card each for the description, the acceptance criteria (or a line
saying there are none), the key files in their position order, the security
notes and the comments. Server text is shown as it comes, never as Markdown or
HTML. An archived task shows the archived notice, and a task a review push
opened after its review was decided shows Already decided.

The comments are the last 20, oldest first, with the agent's name as the
author of an agent's comment. When the task has more, a line says the older
ones are on the web. A task opened at its comments scrolls there once the task
shows, and rings the comments card.

## Loading, 404 and offline

`TaskRepository` in `core:data` loads `GET /api/me/tasks/{id}` and keeps the
answer in the cache only when the screen showed it. A 404 shows that the task
is gone and calls `Cache.forgetTask`, so the task does not reopen offline; when
the cache cannot open, its row stays until the next wipe. Any
other failure, a refused sign-in, an empty answer or one that does not decode
included, is `TaskLoad.Failed`: the screen keeps the task it shows, or shows
the cached copy marked offline with its fetch time, or says nothing was saved.
A cache that cannot open now still shows the answer and the 404.

`TaskDetailViewModel` keeps a request counter and a session counter, so only
the latest load's answer shows and an answer for a closed screen or another
task is dropped. It loads again when the network comes back.

## Open on the web

Open on the web shows whenever the board is known, offline too, as the browser
may reach it. It opens `/boards/{board}/tasks/{task}/edit?web=1` on the server
the build signs in to (`StrideWeb.task`) in a Custom Tab in a browser named by
package, so the app's own App Links never catch the link
([Android Sign-in](android-sign-in.md)).

## Testing it

`TaskDetailViewModelTest` covers the content, the 404, the comments, the
flags, offline and the late-answer cases against a fake `TaskSource`;
`TaskDetailScreenTest` and `TaskDetailScreenshotTest` cover the screen on the
phone and the tablet, light and dark, at 100% and 200%; `TaskRepositoryTest`
covers each status through the real client and cache, and `CacheTaskTest`
covers `forgetTask` ([Android Cache](android-cache.md)).
