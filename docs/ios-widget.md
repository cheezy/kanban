# iOS Widget

This document is for contributors who work on the native iOS and iPadOS app in
`mobile/ios`. It describes the Home Screen widget, which shows what waits on
the person in the small and medium sizes. It is section 6.13 of the
[Phase 1 design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md) (the widget
artboard in `Surfaces.dc.html` of the design artifact).

## What it shows

The **small** widget shows how many decisions wait, the words "waiting on you",
and how many of them are reviews and problems ("1 review · 3 problems"). A tap
anywhere opens Now at its top.

The **medium** widget shows the logo, "Waiting on you" and the count in its
header, then the first three decisions in the server's order, each as its
kind's dot, its identifier and its kind with how many tasks it holds up
("W2701 Review · holds up 3"). A tap on a row opens what that decision's push
would open; a tap elsewhere opens Now.

The count is the server's `summary.waiting`, which it counts before its
100-item cap. The reviews and problems are counted from the list's items, by
`DecisionKind.isProblem`, as Now's filters count them. A kind this build does
not know is skipped, as Now skips it.

The widget has four states (`DecisionsWidgetState`):

| State | When | Shows |
|---|---|---|
| `decisions` | signed in, with a cached list | the count, the counts by kind and the rows; under a count of 0, Now's "Nothing is waiting on you." line |
| `signedOut` | no sign-in is stored | "Sign in to see what is waiting on you." |
| `notLoaded` | signed in, but the app has cached no list yet | "Open Stride to see what is waiting on you." |
| `unavailable` | the Keychain or the cache cannot be read yet, as before the first unlock after a restart, or the target lacks the app group | the title alone, never "signed out" |

A list fetched more than a day before the entry is stale: the small widget
shows "Updated 1d ago" in place of the counts by kind, and the medium widget
shows it in place of its third row.

## No titles

A row keeps no title, only the identifier, the kind, how many tasks it holds
up and its link (`DecisionsWidgetRow`). The widget shows only an item's
structured fields (design section 9.4), so an Organization's hidden titles
(`hide_titles_in_notifications`) never reach the Home Screen. The API does not
tell the app whether titles are hidden, so the widget leaves them out for
everyone rather than guess.

## Where the data comes from

The widget never calls the API. It reads only what the app left in the app
group, through `DecisionsWidgetLoader`:

1. `AuthStore`, through StrideKit's `SignInChecking`, says whether a sign-in is
   stored. It asks the Keychain only whether the item is there, with no
   `kSecReturnData`, so the token pair never leaves the Keychain for the
   widget's process. It is read first, so a signed-out device never shows a
   list that a wipe has not reached yet.
2. `GroupDecisionsReader`, StrideKit's `DecisionsReading`, reads the decisions
   list from [the cache](ios-cache.md) with its fetch time. It opens a fresh
   `Cache` for every read, because a wipe deletes the store files, and it
   never stores, forgets or wipes. The decisions are kept in the
   `AfterFirstUnlock` store, so the widget can read them while the phone is
   locked.

`DecisionsWidgetContent` turns the list into the counts and rows, and the
views only draw it. The widget stores nothing and logs nothing.

## When it updates

WidgetKit asks for a new entry every 30 minutes
(`DecisionsWidgetLoader.refreshInterval`). Sooner than that:

- `NowModel` reloads the widget's timelines after it saves a new list, from a
  fetch or the live channel (`WidgetReload.decisions`).
- `SignInModel` reloads them after every sign-in change, once the cache is
  wiped on a sign-out, so the widget moves to `signedOut` straight away.
- `StrideNotificationService` reloads them for every visible push
  ([iOS Push Registration](ios-push-registration.md)).

A push that arrives while the app is closed reloads the widget, but the
widget can only read the list the app last stored, so it shows the new
decision once the app has fetched the list. This is a known limit, kept on
purpose: the notification service cannot fetch the list itself, because an
extension must not use the API client (a token refresh writes to `AuthStore`)
and only the app writes the cache. Showing a new decision sooner needs the
app to fetch the list in the background, which W2815 left for later.

## Taps

A tap opens a `stride-widget` address (`WidgetLink`): `stride-widget://now`
for the small widget and the medium widget's header, and
`stride-widget://decision?board_id=…&kind=…&task_id=…` for a row, with the
keys of the decision's push. `Route(url:)` turns it into the same route as the
push, and it goes through the same check against the server
([iOS App Shell](ios-app-shell.md#taps-and-links)):

| Decision | Push kind | Opens |
|---|---|---|
| `review` | `review_requested` | the review |
| `released` | `task_unclaimed` | Now, at the card |
| `claim_expired` | `claim_expired` | Now, at the card |
| `hook_failed` | `after_goal_failed` | Now, at the goal's card |
| `ready_empty` | none | Now, at its top |

A tap only opens a screen; it never approves, moves or sends.

## Where the code lives

The widget's model and views are in `mobile/ios/Stride/Widget/`, which
`project.yml` builds into both the app and the `StrideWidgets` extension, so
`StrideTests` reach them. The extension also builds the parts of the design
system they draw with (the text styles, `ColorToken`, `DecisionKind`,
`ElapsedTime`, `DecisionIdentifier`) and carries the string catalog and the
colour and image catalogs, so it shows every locale and both themes.
`StrideWidgets/` holds only the extension's own files: the bundle,
`DecisionsWidget` and `DecisionsProvider`.

`DecisionsWidgetView` turns the widget's family into a `DecisionsWidgetSize`
and draws `DecisionsWidgetFace` for it, which the drawing tests draw
directly. The text grows
with Dynamic Type up to `.xxLarge` (`DecisionsWidgetFace.largestText`). A
widget cannot grow, so
at the larger sizes the small face leaves out the logo, then the note, and the
medium face lists fewer rows, through `ViewThatFits`, rather than cut text
off.

## Tests

- `WidgetProviderTests` covers the counts, the top three rows, each state, the
  stale line, that no title is kept, that each row's link opens what its push
  opens, the face for each size, the 30-minute refresh, and that the
  extension's bundle carries the strings, colours and logo.
- `SharedViewSnapshotTests` draws both faces in light and dark, and every
  state in German at `.xxLarge` and at the largest accessibility size inside
  the smallest widget, an iPhone SE's.
- `NowModelTests` and `SignInModelTests` check the reloads.
- StrideKit's `DecisionsReaderTests` and `AuthStoreTests` cover the readers;
  `AuthStoreTests` checks that `isSignedIn` reads no pair, and
  `AuthStoreKeychainTests` asks the simulator's own Keychain.
