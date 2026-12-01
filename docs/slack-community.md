# Slack Community Invite

This document is for anyone who sets up, rotates or changes the invite to the
Stride community on Slack. The community lives in the Tango Slack workspace.
Right after a person confirms their account, the confirmation page
(`/users/confirm/:token`, `KanbanWeb.UserLive.Confirmation`) shows a
seventh Getting started step, **Join the Stride community**, with a
**Join the Stride community on Slack** link.

## How the invite works

The link is Slack's shareable invite link for the workspace. It opens in a new
tab, the person enters their email on Slack's own page, and they join with no
approval step. Stride sends no invite itself and calls no Slack API: Slack's
`admin.users.invite` needs Enterprise Grid. Stride never sends the person's
email to Slack either; Slack collects it on its own page.

Anyone who holds the link can join the workspace, so treat it like a door key
you can change, not like a secret that protects data.

## Configuration

`config/runtime.exs` sets `config :kanban, :slack_community, invite_url: ...`
to the workspace's current invite link, so the step is live on every deploy
with nothing to configure. When `STRIDE_SLACK_INVITE_URL` is set, its trimmed
value replaces that default; a blank or unset variable keeps the default. A
malformed value never stops the boot.

`KanbanWeb.SlackCommunity.invite_url/0` checks the value again every time the
page renders and returns it only when it is an `https` link on `slack.com` or
one of its subdomains, on the default port, with no user name in it and no
whitespace, quote or angle bracket. Anything else hides the step, so a bad
value can never become a `javascript:` or look-alike phishing link.

The step shows whenever the link passes that check. It is not behind a
feature flag. The page reads the link when it mounts, so a change shows on
the next load.

## Rotating the link

1. In Slack, deactivate the current invite link and create a new one.
2. Set `STRIDE_SLACK_INVITE_URL` to the new link in the production
   environment.
3. Restart the app. No deploy is needed.
4. Replace the default link in `config/runtime.exs` and its test,
   `test/kanban_web/slack_community_runtime_config_test.exs`, so the next
   deploy keeps working once the variable is removed.

Until step 2 is done, the page shows the old link, which Slack now refuses.

## What the link never leaks

The confirmation page URL holds the confirmation token. The link has
`rel="noopener noreferrer"`, so Slack receives no `Referer` header with that
URL and its page cannot reach the confirmation page through `window.opener`.
The step adds no request, analytics event or log line.

## Tests

- `test/kanban_web/slack_community_test.exs` covers the link check.
- `test/kanban_web/slack_community_runtime_config_test.exs` covers the
  default link and the variable that replaces it.
- `test/kanban_web/live/user_live/confirmation_slack_test.exs` covers the
  step on the page: shown with a valid link, hidden when the link is unset or
  invalid, and in the "Confirming your account…" state.

The page and link-check tests use the fake link
`https://join.slack.com/t/example/shared_invite/zt-test`. Only the default in
`config/runtime.exs` and its runtime config test hold the real link.
