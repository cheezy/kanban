# Stride iOS: Stride review rules

What Stride's task reviewer and its classifier count against an iOS task, with the tasks that taught it.

## Stride review rules for iOS tasks

- Stride's fix-path classifier matches only lower-case `test/` and `tests/`
  paths, so an edit in `StrideTests/`, `StrideKitTests/` or `StrideUITests/`
  counts as a code fix. A fix there alone still does not earn review round two;
  only a code-path fix, a critical finding or a security finding does.
- Never log, print or snapshot a device token, refresh token, approval key or
  signature, and never put one in a snapshot test's fixture data.
- Render server text as plain `Text` (no Markdown, no links): use
  `Text(verbatim:)` or a `String` value, never a `LocalizedStringKey` built from
  server text.
- The reviewer counts even a one-line decision in a view as business logic:
  `canOpenOnWeb: model.webTaskURL != nil` and a scroll guard on
  `model.state == .task` in `.task(id:)` both failed W2802's pitfall. Give the
  model the Bool or the target (`canOpenOnWeb`, `pendingScroll`) and test it;
  the view only reads it. A system callback in a view (`onOpenURL`) only hands
  its value to a model and acts on the answer: W2813's `RootView` switched on
  `Route(url:)` and was the review's critical finding, now
  `RouteInbox.receive(url:)`, which returns the page to open.
- Each edge case the task names needs a test that shows it on the screen, not
  only in the model: W2802's "Long descriptions" and the empty lines each
  needed a stub state (`bare`) and a UI test, and a model test alone was
  marked failed. Plan the stub states with the screen, not after review.
