# Stride iOS data: widget

The decisions widget: what it may read, sign-in checks, row links and reloads.

## Widget

- The widget reads only: `DecisionsWidgetLoader` asks `SignInChecking` first,
  so a signed-out device never shows a list a wipe has not reached, then
  `GroupDecisionsReader`, which opens a fresh `Cache` for every read since a
  wipe deletes the store files. A Keychain or cache read that fails (before
  the first unlock, or a target without the app group) is `unavailable`, the
  title alone, never `signedOut` (W2815).
- `/api/me/decisions` does not say whether the Organization hides titles, so
  the widget keeps no title for anyone (`DecisionsWidgetRow` has no title
  field). If a later contract adds the flag, the widget still needs none.
- Only the app writes the cache, so the service extension's widget reload on
  a push re-reads the list the app last stored; the widget shows the new
  decision once the app has fetched it. `NowModel` reloads after a store that
  succeeded, and `SignInModel` after every sign-in change, once the wipe has
  run (W2815).
- A row's tap is a `stride-widget://decision` address carrying the decision's
  push keys, so `Route(url:)` and `Route(push:)` agree; `rowLinks` checks
  each kind against the push route (W2815).
- A process that needs only whether a sign-in is stored asks the Keychain
  whether the item is there, with no `kSecReturnData` (`AuthStore.pairExists`
  through `KeychainClient.exists`), never `read() != nil`, which decodes the
  token pair in the widget's process. Test it with an item that is not a
  pair and `copyData` refused, which still reads as signed in (W2815's
  review).
- Choosing the widget's face with `family == .systemMedium` in the view is
  logic the review counts: map the family in a type
  (`DecisionsWidgetSize(family:)`) and test each size (W2815's review).
- A push reloads the widget but cannot fetch the list: an extension must not
  use the API client, and only the app writes the cache. Showing a decision
  before the app opens needs a background fetch in the app (W2815's review).
