# Android Now

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the Now screen in `:feature:now`: where its
cards come from, how it stays live, what it shows offline, and how the shell
starts it and opens what a card names. The endpoint is
`GET /api/me/decisions` in the [API reference](api/README.md), the live channel
is in [Android Live Channel](android-live-channel.md), the cache is in
[Android Cache](android-cache.md), and the screen follows the iOS app's Now
(W2793) and the AndroidMain and AndroidDark boards of the Stride Mobile 1.0
design artifact.

## Where the cards come from

core:data's `DecisionSource` is what the screen reads, and
`DecisionRepository` is the one the app builds (`NowModule` in `:app`):

- `load` asks `GET /api/me/decisions` through `StrideApi` and hands the
  answer to the screen, which says whether it showed it. Only an answer the
  screen showed is cached, under the cache epoch read before the request.
- `cached` reads the last answer the cache kept, with its fetch time.
- `onStored`, which the app gives it, runs after each list the cache kept, and
  draws the home screen widget again ([Android Widget](android-widget.md)).
- `live` is each whole state `me:inbox` pushes, through `LiveChannel`'s
  `updates`; each one is cached too.
- `reconnects` fires each time the live channel connects again after it was
  connected, and `online` is `Connectivity`'s state.

`DecisionMapping` turns the generated models into `Decision`s and leaves out a
kind or an action this app does not know, so a server that adds one never
breaks the screen.

## What the screen shows

`NowViewModel` holds one `NowUiState`: the cards in the server's order, the
header counts, the selected filter (All, Reviews, Problems, Ready), the fetch
time, and whether the network is up and the last request failed.
`NowCard.of` maps each `Decision` to what a card draws, including its age, a
claim's holder and minutes, a failed hook's exit code and duration, and its
buttons. The model decides everything a composable would otherwise decide:
each card's sentence as a `NowText` (a string resource and its arguments),
which card opens and when, and the header's parts, so the composables only
read them.

A filter chip with no card in it is disabled, and a chosen filter whose last
card leaves shows All selected, so a filter never leaves the list blank. The
iOS app shows an empty list there instead; Android needs no string for it.

A card's buttons are the server's `actions`, in its order, and never approve
or request changes: those belong to the Review screen. A Review card opens its
review, Open on the web opens the server's `web_url`, and a Ready card opens
its board's Backlog. Reply, Move to Backlog and View attempt stay on Now
(W2837, below). Card text is shown as it comes, never as a link or markup.

Below the filters the screen shows one of four things:

- the cards of the selected filter,
- three skeleton cards while the first answer is on its way,
- "nothing is saved on this device yet" when it is offline with nothing
  cached, in the offline banner's notice (`OfflineNotice` in
  core:designsystem), and
- the empty state when nothing waits on the person.

While the network is down or the last request failed, the offline banner names
the fetch time of what shows, and every button is disabled and says "Needs a
connection" to TalkBack.

## The card actions

`NowViewModel.act` does what a button names, through core:data's
`TaskActions`, which `TaskActionRepository` answers over `StrideApi`:

- Move to Backlog calls `POST /api/me/tasks/:id/move_to_backlog`. The card's
  buttons wait while the move is on its way, so a second tap does nothing. A
  done move takes the card away at once, says "Moved to Backlog", and loads
  the list again; a list that set out before the move is dropped, so it never
  brings the card back. A push can be built before the move and arrive after
  its answer, so a pushed list leaves the moved card out until a list without
  it comes or a load answers, and the header's waiting count leaves it out
  too. A reload after an action's answer that fails
  keeps what shows and marks nothing offline, since the answer came from the
  server.
- Reply opens the Reply sheet, which sends the draft as a comment
  (`POST /api/me/tasks/:id/comments`). A reply is 1 to 10,000 code points
  after trimming, counted as code points so an emoji counts once; Send is
  disabled outside that, for a draft of only invisible characters (such as
  U+200B, which the server refuses as blank, `VisibleText`, whose list of
  code points `test/kanban/mobile/visible_text_parity_test.exs` keeps the
  server's), offline, and
  while a reply is on its way, when
  Cancel waits too. A reply that fails stays in the sheet with its draft and
  says why.
- View attempt opens the Attempt sheet with the goal's last `after_goal`
  attempt (`GET /api/me/goals/:id/after_goal`): its exit code and duration
  only. The hook's output is never asked for or shown, since it can hold
  secrets or internal paths.
- Open on the web opens the page in a Custom Tab of the person's browser,
  with `web=1` in its query (`WebLink`) so the page stays in the browser
  rather than coming back to the app. `DecisionMapping` keeps a `web_url`
  only when it is a page of the configured Stride server.

A 404, a 409, or a 422 whose `error` is `not_movable` means the task moved
elsewhere: Now says the task has moved and loads the list again. A reply's
answer closes its sheet; a move's closes the sheet only when it shows the moved
task and is not sending, so another card's draft stays. A 403 says the person
may no longer act on the task; a move's 422 `wip_limit_reached` or
`no_backlog_column` says Backlog cannot take the task, since trying again would
fail the same way; any other failure says the action failed. All three keep
the card. Every action is disabled
offline and says "Needs a connection". The open sheet and its draft live in
`NowUiState`, so a rotation or a fold keeps both, and `KeptReply` saves an open
reply with its draft for a process that ends.

What Now opens elsewhere (a review, a board's Backlog, a web page) goes out as
a `NowEffect` through a buffered channel, which `NowRoute` collects only while
the screen is started, so a tap made just before the app went to the back
opens once when it returns and never twice. The notices above the cards are
core:designsystem's `StrideNotice`, which the offline notice shares: a done
action in the Done tone, a moved task, lost access or a failure in the Blocked
tone, each with a close button.

A browser opens the page as a Custom Tab only when it offers the Custom Tabs
service (`WebFallback.customTab`): the default browser when it does, else the
first that does, else the default browser as a plain page. Android 11 and
later show the app only browsers named by a `<queries>` entry, so the manifest
asks for the `android.support.customtabs.action.CustomTabsService` action as
well as the `https` view intent.

## A late answer never wins

The view model keeps two counters. `version` goes up with every list shown, and
`session` with every sign-out. A list request remembers both when it sets out,
and its answer, or its failure, is dropped when either moved: a slow answer
never replaces a newer push, and nothing from before a sign-out shows after it.
A dropped answer is not cached either. An action (a move, a reply, an attempt)
remembers only `session`, since its answer changes no list: one from before a
sign-out is dropped, and a done move raises `version` itself.

## How the shell starts it

`MainActivity` makes `NowViewModel` and hands it to `ShellViewModel.follow` as
a `NowSession`. The shell calls `start` when it starts showing signed in and
when the app comes back to the front, never on a configuration change, and
`forget` at Sign in, which clears the screen. `start` begins listening to
`me:inbox`, `reconnects` and `online` once, and loads; a reconnect or the
network coming back loads again. The `DecisionSource` is made only at the
first `start` (`dagger.Lazy`), so a launch that never signs in builds no cache
or channel for it.

A tap outside the app that names a card calls `focus` with the card's id
([Android App Shell](android-app-shell.md#taps-from-outside)): it closes an open
sheet, chooses All, and scrolls the card into view once, asking for the list
again when the card is not in it. Choosing a filter first drops the wait.

The activity's `NowNavigator` opens a Review card's review on Now's stack
(`AppRouter.openReview`), a board on the Boards destination's Backlog, and a
web page in the browser. The review screen is [Android Review](android-review.md).

A debug build's stub sign-in (`stride.stubSignIn`) reads Now from the shared
fixtures through `StubDecisions`, which keeps nothing and pushes nothing.

## Type sizes

The board draws a few sizes Material's type slots lack, and
`Kanban.Mobile.AndroidTextStyles` generates each into `StrideTextStyles`: the
claim's meta line and a quote as `detail` (13.5), a Ready card's body as
`cardBody` (14.5), a hook's quoted line as `detailMono` (mono 12.5), the
header's live line as `live`, a filter chip's label as `segment` and its
count as `segmentCount` (mono 11), and a problem card's buttons as
`buttonSmall`. A chip's count is written in the reader's locale.

## Tests

- `NowViewModelTest` covers loading, live pushes, reconnects, the network
  coming back, the offline and cached states, and the two counters.
- `NowCardsTest` and `HookDurationTest` cover the card mapping and the
  duration text; `NowCardStateTest`, `HookSentenceTest` and `NowUiStateTest`
  cover what the model decides for the composables.
- `NowActionsTest` covers each card action against fakes: a move that clears
  the card, a list or a push from before it that comes back late, a reload
  that fails after an action's answer, a reply sent once,
  its limits and its failures, the attempt sheet, a task that moved, access
  removed before a move, an answer after a sign-out, and `web=1`.
- `NowFocusTest` and `NowFocusScrollTest` cover a card a tap outside the app
  asks for: the filter, the sheet, a card not loaded yet, and the one scroll.
- `WebLinkTest` covers `web=1` with and without a query, a fragment, and a
  `web` value already there.
- `NowScreenTest` covers the taps, the filters and a disabled chip, a chosen
  filter left empty, the disabled offline buttons, each state, the header's
  12 dp gap, the tablet's 640 dp column of cards, and that card text is never
  a link, on Robolectric. `NowSheetsTest` covers the two sheets there, and
  `NowSheetRotationTest` that a recreated activity keeps the Reply sheet and
  its draft.
- `NowScreenshotTest` records the cards, each other state and the two notices,
  and `NowSheetScreenshotTest` the Reply sheet online, offline, sending and
  failed and the Attempt sheet shown, loading, not reported and unavailable,
  on the phone and the tablet in light and
  dark and at 200% in German, each in a window tall enough to hold it.
- `NowAccessibilitySettingsTest` covers Now whole in German and Japanese at the
  largest text, with bold text and at the largest display size, and the two
  sheets' buttons staying in the window
  ([Android Accessibility](android-accessibility.md)).
- `NowTest`, on an emulator, opens a review from a Review card over the shared
  fixtures, and opens the Reply sheet without focusing its field.
- In core:data, `TaskActionRepositoryTest` covers how each refusal reads.
- In `:app`, `ShellViewModelTest` covers when Now starts and forgets, and the
  routes a card opens.
