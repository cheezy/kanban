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
review, Open on the web opens the server's `web_url` in the browser, and a
Ready card opens its board's Backlog. Reply, Move to Backlog and View attempt
are drawn disabled until the next task builds what they open, since a button
is never enabled with nothing behind it. Card text is shown as it comes, never
as a link or markup.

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

## A late answer never wins

The view model keeps two counters. `version` goes up with every list shown, and
`session` with every sign-out. A request remembers both when it sets out, and
its answer, or its failure, is dropped when either moved: a slow answer never
replaces a newer push, and nothing from before a sign-out shows after it. A
dropped answer is not cached either.

## How the shell starts it

`MainActivity` makes `NowViewModel` and hands it to `ShellViewModel.follow` as
a `NowSession`. The shell calls `start` when it starts showing signed in and
when the app comes back to the front, never on a configuration change, and
`forget` at Sign in, which clears the screen. `start` begins listening to
`me:inbox`, `reconnects` and `online` once, and loads; a reconnect or the
network coming back loads again. The `DecisionSource` is made only at the
first `start` (`dagger.Lazy`), so a launch that never signs in builds no cache
or channel for it.

The activity's `NowNavigator` opens a Review card's review on Now's stack
(`AppRouter.openReview`), a board on the Boards destination's Backlog, and a
web page in the browser. The review screen itself is a placeholder until its
task builds it.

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
- `NowScreenTest` covers the taps, the filters and a disabled chip, a chosen
  filter left empty, the disabled offline buttons and the buttons with nothing
  behind them yet, each state, the header's 12 dp gap, the tablet's 640 dp
  column of cards, and that card text is never a link, on Robolectric.
- `NowScreenshotTest` records the cards and each other state on the phone and
  the tablet in light and dark and at 200% in German, each in a window tall
  enough to hold the whole screen.
- `NowTest`, on an emulator, opens a review from a Review card over the shared
  fixtures.
- In `:app`, `ShellViewModelTest` covers when Now starts and forgets, and the
  routes a card opens.
