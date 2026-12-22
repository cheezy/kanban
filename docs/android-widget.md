# Android Widget

This document is for contributors who work on the native Android app in
`mobile/android`. It describes the home screen widget in `:widget`, which shows
what waits on the person in a small and a medium layout. It is section 6.13 of
the [Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md) (the
AndroidSurfaces artboard of the Stride Mobile 1.0 design artifact). The iOS
app's twin is [iOS Widget](ios-widget.md).

## What it shows

There is one widget, drawn with Glance, and its width picks the layout
(`DecisionsWidgetFit.layout`): medium from 250 dp, small below that, so a size
between the two takes the small one.

The **small** layout shows the logo, how many decisions wait, the words
"waiting on you", and how many of them are reviews and problems ("1 review · 3
problems"). A tap anywhere opens Now.

The **medium** layout shows the logo, "Waiting on you" and the count on one
line, then the first three decisions in the server's order: the kind's dot, the
identifier, and the kind with how many tasks it holds up ("W2701 Review · holds
up 3"). A tap on a row opens what that decision's push opens; a tap elsewhere
opens Now. A row's tap area reaches up over the gap above it, so a tap between
two rows opens one of them. The board's three rows leave it about 34 dp tall.

The count is the server's `summary.waiting`, which it counts before its
100-item cap. The reviews and problems are counted from the list's items, by
`DecisionKind.isProblem`, as Now's filters count them. A kind this build does
not know is skipped, as Now skips it.

| State (`DecisionsWidgetData`) | When | Shows |
|---|---|---|
| `Waiting` | signed in, with a cached list | the count, the counts by kind and the rows; under a count of 0, Now's "Nothing is waiting on you." line |
| `SignedOut` | no sign-in is stored | "Sign in to see what is waiting on you." |
| `NotLoaded` | signed in, but the app has cached no list yet | "Open Stride to see what is waiting on you." |
| `Unavailable` | the phone has not been unlocked since it restarted, or a store cannot be read | the title alone, never "signed out" |

Before the first unlock Android does not run the app at all, so the launcher
shows the widget's initial layout, `widget_title.xml`, which is the title alone
as well.

A list fetched more than a day ago is stale: the small layout shows "Updated 1d
ago" in place of the counts by kind, and the medium layout shows it in place of
its third row.

## No titles

A row keeps no title, only the identifier, the kind, how many tasks it holds up
and the keys of its tap (`DecisionsWidgetEntry`). The widget shows only an
item's structured fields (design section 9.4), so an Organization's hidden
titles (`hide_titles_in_notifications`) never reach the home screen. The API
does not tell the app whether titles are hidden, so the widget leaves them out
for everyone rather than guess. core:data hands it `WaitingDecisions`, which
has no title either.

## Where the data comes from

The widget never calls the API, and neither does the work that refreshes it.
`DecisionsWidgetLoader` reads what the app left on the phone, in this order:

1. Whether the phone is unlocked.
2. Whether a sign-in is stored, from core:auth's `TokenStore`. It reads no
   token out of it, and it is asked before the cache, so a signed-out phone
   never shows a list that a wipe has not reached yet. It is the token store's
   own answer (`@StoredSignIn`), not the app's sign-in store's, which wipes the
   cache when it reads signed out.
3. The decisions list and its fetch time, from the app's one
   [cache](android-cache.md).

Android makes the receiver and the widget itself, so nothing is injected into
their constructors: they reach the app's graph through the Hilt entry point
`DecisionsWidgetEntryPoint`. Glance keeps a widget's state in a file by
default; `DecisionsWidgetState` reads the stores at each update instead, so the
widget itself stores nothing.

## When it updates

`DecisionsWidgetWorker` runs every 30 minutes through WorkManager, from when a
widget is placed until the last one is removed, and needs no network. Android's
own `updatePeriodMillis` is off. The widget is also drawn again:

- when a list reaches the cache, from a fetch or the live channel
  (`DecisionRepository`'s `onStored`);
- when the person signs in or out, whatever did it (`WidgetSignInWatcher`, which
  at signed out also takes away the notifications still shown);
- when a push reaches `StrideMessagingService`
  ([Android Push Registration](android-push-registration.md));
- when it is placed or resized, after a restart, after an app update and when
  the phone's language changes, through `DecisionsWidgetReceiver`.

A push, the lists and the sign-in ask through core:push's `WidgetRefresher`,
which `DecisionsWidgetRefresher` implements. With no widget placed it does
nothing, and WorkManager starts only when the first widget asks for it, so an
app without the widget stores nothing for one.

A push reaches the widget with the app in the background too, because Stride's
Android pushes are data-only
([Push Notifications](push-notifications.md#the-android-message)). One limit
follows from reading only what the phone holds: a push draws the widget from the
list the app last cached, so a new decision shows once the app has fetched the
list.

## Taps

A tap sends `MainActivity` the keys its push would carry (`RouteKeys`: `kind`,
`task_id` and `board_id`), and the app's route table takes both the same way,
with the same check against the server
([Android App Shell](android-app-shell.md#taps-from-outside)):

| Decision | Push kind | Opens |
|---|---|---|
| `review` | `review_requested` | the review |
| `released` | `task_unclaimed` | Now, at the card |
| `claim_expired` | `claim_expired` | Now, at the card |
| `hook_failed` | `after_goal_failed` | Now, at the goal's card |
| `ready_empty` | none | Now |

`DecisionPush` in core:push holds the pairs of the first two columns. A tap
only opens a screen; it never approves, moves or sends.

## How it looks

The colours are the design tokens' in both themes (`StrideDayNight` in
core:designsystem), never the wallpaper's, and the launcher picks the theme. A
launcher draws the widget from `RemoteViews`, which cannot load the app's Geist
fonts, letter spacing or line heights, so its text is the system's font at the
board's sizes, in the nearest of the weights Glance has.

A widget cannot grow or scroll. When the text does not fit, as at a large font
size, `DecisionsWidgetFit` leaves out the logo, then the note, then rows from
the end on medium and the words under the count on small. A row's words stay on
one line and are cut at the end; TalkBack reads all of them. A change of the
font size resizes the text at once, and what fits is measured again at the next
refresh.

The picker's preview is the initial layout, the title alone, since it is drawn
before the app runs. The launcher inflates that layout itself and cannot read
the Compose theme, so `mix mobile.tokens` writes the colours it uses as
resources, in core:designsystem's `res/values/colors.xml` and
`res/values-night/colors.xml`
([design tokens](../mobile/shared/tokens/README.md#the-android-colour-resources)).

## Tests

In `:widget`, on Robolectric unless named otherwise:

- `DecisionsWidgetDataTest` covers the counts, the top three rows, the stale
  line, each state's words, that no title is kept and that each row's keys are
  its push's.
- `DecisionsWidgetLoaderTest` covers the order the stores are read in and what a
  failure shows.
- `DecisionsWidgetFitTest` covers the layout for a size and what is left out,
  and `DecisionsWidgetTextSizeTest` the same at 200% with the real text.
- `DecisionsWidgetViewTest` draws the real `RemoteViews` and reads their texts,
  their taps and what TalkBack gets; `DecisionsWidgetColorsTest` holds the
  colours, the initial layout's too, to the tokens.
- `DecisionsWidgetRefresherTest`, `DecisionsWidgetWorkerTest` and
  `DecisionsWidgetInfoTest` cover the refreshes, the 30-minute work and what
  the widget declares to Android.
- `DecisionsWidgetScreenshotTest` records both layouts and each state in light
  and dark, at 100% and at 200% in German.

`WidgetIntentTest` and `WidgetSignInWatcherTest` in `:app` cover the intent of a
tap and the watch on the sign-in, and `RouteActivityTest` a tap's way through
the real activity.
