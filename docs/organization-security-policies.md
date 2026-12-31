# Organization Security Policies

An Organization's org-admins set these security policies for everyone in it:

- **Require two-factor authentication**, with a grace period, for every member.
- **Audit retention**: how long the Organization's audit events are kept
  before a daily job removes them.
- **Archived task retention**: how long the Organization's archived tasks are
  kept before the same job deletes them.
- **Notification privacy**: whether push notifications to its members leave
  out task, goal and target titles, so none shows on a lock screen.
- **Approval limits**: the largest change a phone and a tablet may approve on
  the Organization's boards.

This page describes what each setting does, how the requirement is enforced,
what the daily retention job removes, and what an operator has to do after
deploying it. Organizations themselves, their roles and their console are
described in [Organizations and Workspaces](organizations.md). Two-factor
itself is described in
[Two-Factor Authentication](TWO-FACTOR-AUTHENTICATION.md), and the database
side of audit retention in
[Audit Log Ownership Hardening](audit-log-hardening.md#retention-purge).

## The settings page

Org-admins open the security policy page (`/org/security`) with **Security**
on the Organization console (`/org`). Only an enabled org-admin of the Organization
reaches it. Anyone else is sent to `/boards` with "You must be an org-admin of
an Organization to access this page." and the refusal is recorded as a
`permission_denied` audit event. The role is checked again on every change and
save, so an org-admin demoted while the page is open cannot save.

The page has five cards, **Two-factor authentication**, **Audit log
retention**, **Code diffs**, **Mobile approvals** and **Notification privacy**,
saved together with **Save security policy**. Below them, the **Archived task
retention** card is a form of its own, saved with **Save archived task retention**; see
[Archived task retention](#archived-task-retention).

| Setting | Allowed values | Default |
|---|---|---|
| Require two-factor authentication for every member | On or off | Off |
| Grace period in days | 1 to 30 days | 7 days |
| Retention in days | 90 to 3,650 days, or empty (the field shows "Keep forever") to keep events forever | Empty |
| Refuse all code diffs | On or off | Off |
| Hide task titles in push notifications | On or off | Off |
| Files a phone may approve (`phone_max_files`) | 0 to 10,000, or empty | Empty: 10 files |
| Lines a phone may approve (`phone_max_lines`) | 0 to 1,000,000, or empty | Empty: 500 lines |
| Files a tablet may approve (`tablet_max_files`) | 0 to 10,000, or empty | Empty: no limit |
| Lines a tablet may approve (`tablet_max_lines`) | 0 to 1,000,000, or empty | Empty: no limit |
| Keep archived tasks (its own card) | Follow the site setting, Forever, or 30 to 3,650 days | Follow the site setting |

An Organization without a saved policy behaves as if it had the defaults.
The policy is stored in `organization_security_policies`, one row per
Organization (`Kanban.Organizations.SecurityPolicy`), and changed only through
`Kanban.Organizations.SecurityPolicies.update_policy/2`, which takes the
Organization from the actor's own membership, never from the request.

Each save that changes something records an `organization_policy_updated`
audit event with the Organization, the org-admin, and the old and new values
of the fields that changed.

A save that changes nothing writes nothing. The page still shows "Security
policy saved.", but the stored policy keeps its `updated_by_id` and
`updated_at`, so they still name the last org-admin who changed a field and
when. No audit event or telemetry is recorded. An Organization with no saved
policy gets no row from a save that keeps every default.

**Save security policy** sends every field on its five cards. When two
org-admins have the page open, the later save wins, and it also puts back the
fields the other one changed after this page was opened. The audit log has both
saves, each with the values it replaced. Two saves at the same moment are made
one after the other, also when they are the Organization's first. A refused
save shows why beside the field, and the message of an earlier save goes.

Every org-admin sees the **Notification privacy** card. Until the Stride app
shipped it was behind the `:mobile_app_preview` feature flag, which W2913
removed ([The mobile app preview](feature-flags.md#the-mobile-app-preview)).

The notification privacy setting is stored as `hide_titles_in_notifications`.
Organizations that existed before it was added keep titles in their
notifications until an org-admin turns it on.
`Kanban.Organizations.SecurityPolicies.hide_titles?/1` answers whether one
recipient's titles are hidden. It answers false for someone in no
Organization, and a person belongs to at most one Organization, so there is
only ever one policy to read. When it is on, a notification names the event
and the identifier only, for example "W2701 is ready for review", as the
[mobile apps design](plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md#94-what-a-notification-and-the-widget-may-show)
describes.

## Approval limits

An Organization can set the largest change a phone and a tablet may approve in
the Stride app, in changed files and in changed lines (added plus deleted). The
server keeps and applies the four values. An org-admin sets them on the **Mobile
approvals** card, with **Changed files** and **Changed lines** for a phone and
for a tablet. A field takes a whole number from 0 to its largest value; anything
else is refused beside the field, and no card of the form is saved.

- **They follow the board.** A review follows the limits of the Organization
  its task's board belongs to, whoever reviews it. A board that moves to
  another Organization follows that one's limits from then on, and a board in a
  personal workspace has Stride's own.
- **Empty keeps Stride's rule**: 10 files and 500 lines on a phone, and no
  limit on a tablet. An Organization that sets nothing sees no change. Each of
  the four values stands alone.
- **A lower limit applies to every device.**
- **Zero** means that kind of device cannot approve at all.
- **A phone limit above 10 files or 500 lines counts only on a phone that
  passed Apple's or Google's check**
  ([the device check](api/me_devices.md#check-a-device)). Any other phone keeps
  10 files and 500 lines. The check belongs to the sign-in: signing out takes it
  away. A tablet limit needs no check, since a tablet has no limit of
  Stride's to raise. The app reports what kind of device it is, so a changed
  app on a phone that says it is a tablet gets the tablet's limit: an
  Organization that wants a bound on every device sets the tablet's too.
- **A change Stride cannot read in full is over the limits it could break**: one
  whose files are unknown over any limit, and one whose stored diffs are cut or
  unreadable over any limit of lines.
- **A change with no stored diff counts as 0 lines**, so a limit of lines above
  zero lets it through and only the limit of files holds it back. An Organization
  that also turns on [Refuse all code diffs](#refusing-code-diffs) stores none: it bounds
  approvals with files, or with zero.
- **Requesting changes is never limited**, and neither is approving on the web.

The server works the limits out again when an approval is made, and once more
under the lock that records it, so what an app showed earlier gives no right to
approve. An approval already past that last read when an org-admin saves a new
limit is still recorded, with the limits it was checked against.

An approval made in the app records the limits used, who set each one, the kind
of device and whether it was checked, in its `review_approved` audit event. A
refused one, or its challenge, records the same in an `approval_limit_refused`
event, shown on the audit log page as **App approval refused by the size
limit**.

`Kanban.Reviews.MobileLimits` works the limits out for every caller: the
approval, [the review answer](api/me_reviews.md#size-and-approvable_here), the
Now list and `GET /api/me`. `Kanban.Reviews.MobileGuard` compares a change with
them.

## Refusing code diffs

The **Code diffs** card turns on **Refuse all code diffs**, stored as
`refuse_code_diffs`, for an Organization that does not want any code to leave
the company, not even the diffs kept for a human review. While it is on:

- `PUT /api/tasks/:id/changed_files` stores nothing for any board in the
  Organization's workspaces, even for a task with `needs_review: true`, and
  answers `200` with `discarded: true`, as it does for a task that needs no
  review, so plugins do not retry. A board in a personal workspace belongs to
  no Organization and keeps the usual rules.
- Turning it on deletes the diffs already stored on the Organization's
  boards, including those of tasks waiting in Review, in the same transaction
  that saves the policy. An upload running at that moment either lands before
  the deletion, which then removes it, or waits and is discarded.
- A board moved into the Organization while the policy is on has its stored
  diffs deleted as it moves.
- The review queue and the task view say that the Organization has turned off
  code diffs, in place of the diff panel or the "Diff not uploaded" banner,
  and the missing-diff checks (`mix kanban.scan_missing_diffs` and the
  completion-time warning) skip those tasks. A review queue or task view
  opened before the policy was turned on reads it again before it shows a
  diff, and reads the diff again when the policy has deleted diffs since,
  so it never shows one the policy deleted, even after the policy is turned
  off again.

Turning it off restores nothing: diffs deleted while it was on are gone, and
later uploads are stored again. Each deletion is stamped on the policy as
`code_diffs_cleared_at`, so a task still in Review whose diff it deleted is
shown as deleted by the policy, with a hint to re-run the task's completion,
rather than as an upload lost in transit, and the missing-diff scan skips it. Only an org-admin can change it, checked on
the server, and each change is recorded in the `organization_policy_updated`
audit event like the other settings. Organizations that existed before it was
added keep storing diffs until an org-admin turns it on.
`Kanban.Organizations.CodeDiffPolicy` holds the rule, and
[diff-contract.md](diff-contract.md) describes how long a diff is kept
otherwise.

## Requiring two-factor

When the requirement is on, every member without two-factor gets a grace
period to turn it on.

- **The deadline** is the later of the moment the requirement was turned on
  and the moment the member first joined the Organization under it, plus the
  grace period. Existing members are never locked out the moment it is
  enabled, and someone who joins later gets their own grace period.
- **Grace counts once per person.** When the grace period starts is recorded
  for each member (`Kanban.Organizations.TwoFactorGrace`): for everyone who is
  a member when the requirement is turned on, and for anyone else the first
  time Stride checks their status. Leaving and re-joining keeps it, so a SCIM
  deactivate and re-activate, being removed and re-added, or a single sign-on
  rejoin never starts a new grace period. Turning the requirement off and on
  again, or shortening the grace period, starts everyone's grace again, and
  someone who first joins after that gets their own.
- **Turning the requirement on** starts the clock (`two_factor_enforced_at`).
  Shortening the grace period while it is on restarts the clock from that
  moment, so no member is put past their deadline by the change. Turning it
  off clears it, and it takes effect on the member's next request.
- **During the grace period** every signed-in page shows a card that cannot be
  dismissed, with the deadline in UTC and links to **Settings → Two-factor**
  and the in-app guide. It replaces the optional two-factor reminder.
- **Once the deadline passes**, every signed-in page and request sends the
  member to **Settings → Two-factor** (`/users/settings?section=two_factor`)
  with a flash asking them to turn it on. The settings page stays open, so
  there is always a way to comply, and it shows the card with the deadline
  marked as passed. A LiveView page left open across the deadline redirects
  at its next navigation.
  Pages that also work signed out, such as signing in or accepting a
  workspace invitation (`/invitations/:token`), are not gated; the board an
  accepted invitation leads to is.
- **While it is required**, a member cannot turn two-factor off. The settings
  page shows why instead of the **Turn off two-factor** form, and
  `Kanban.Accounts.TwoFactor.disable/2` refuses with
  `{:error, :required_by_organization}` without checking or using up a code.
  They can still create new recovery codes.

The requirement covers the browser only. API tokens are not affected, as
described in the [Authentication Guide](AUTHENTICATION.md).

A session signed in through single sign-on is exempt, because the identity
provider enforces its own second factor. The gate treats a session as SSO only
when `"sso_authenticated"` holds the id of the member's current Organization.
Only a single sign-on sign-in sets it, to the Organization it signed the
person in to; a password sign-in removes it. Someone who leaves that
Organization and joins another in the same session is held to the new
Organization's requirement, since its identity provider never signed them
in. The security
policy page says that members who sign in through single sign-on are not
affected. See [Single Sign-On](single-sign-on.md).

The check lives in `KanbanWeb.UserAuth.OrganizationTwoFactorGate`: a plug in
the `:enforce_organization_two_factor` pipeline for controller routes, and
`on_mount` hooks for the LiveView sessions (`:enforce` redirects, `:banner`
only shows the card and is used on the settings pages).

## Audit retention

When an Organization sets an audit retention period, the daily retention job
removes its audit events older than that. Events with no Organization (site
events) and other Organizations' events are never touched by its setting.

The 90-day minimum is enforced twice: by the form, and by the database
function that does the delete,
`audit_events_purge_organization(org_id, cutoff, batch_limit)`. It refuses a
cutoff inside 90 days with SQLSTATE `KAP01`, so even a compromised
application cannot erase recent history. It is installed and hardened the same
way as the site purge; see
[Retention purge](audit-log-hardening.md#retention-purge).

### The audit pause

A legal hold on the whole Organization can pause audit retention. While one
does, the daily job deletes none of the Organization's audit events, however
old, and the **Audit log retention** card says "Audit log retention is paused
by a legal hold". Once the last pausing hold is released, the next run removes
what is past the period. The database purge functions themselves know nothing
of holds; only the application skips a paused Organization. See
[Pausing audit log retention](retention-and-legal-hold.md#pausing-audit-log-retention).

## Archived task retention

The **Archived task retention** card sets how long the Organization's
archived tasks are kept: **Follow the site setting** (the default, which
follows `archived_task_retention_days`), **Forever**, or a number of days from
30 to 3,650. The daily retention job deletes archived tasks older than that,
with their attachment files, and they can't be recovered.

- A period that keeps as much as the current one, or more, applies at once.
- A shorter period waits 7 days, shown as **A shorter period is waiting**,
  and every enabled org-admin is emailed. Any org-admin can **Cancel change**
  until it applies.
- A board moved into the Organization in the last 7 days keeps whichever of
  the site setting and the Organization's period is longer.
- An archived task on a board a legal hold covers is never deleted.

[Retention and Legal Holds](retention-and-legal-hold.md#how-long-archived-tasks-are-kept)
describes the wait, the emails and legal holds in full.

## The daily retention job

`Kanban.Retention.PurgeWorker` runs every day at 03:47 UTC on the
`:maintenance` Oban queue. It:

0. first applies every legal hold release whose 7 days are up, each in its own
   transaction with `legal_hold_released` and an email to every org-admin, so
   the same run applies retention to what is no longer held;
1. removes each Organization's audit events older than its retention period;
2. removes site events (no Organization) older than
   `site_audit_retention_days`, only when that is set (90 days in
   `config/config.exs`, the period `/privacy` promises);
3. applies every waiting archived task retention change whose 7 days are up,
   each in its own transaction with `archived_task_retention_change_applied`
   and an email to every org-admin, then removes archived tasks per
   Organization: each Organization's boards use its period in force (`site`
   follows `archived_task_retention_days`, `forever` keeps everything, `days`
   keeps that many days), a board moved into the Organization less than 7
   days ago keeps whichever of the site setting and the Organization's period
   is longer, and boards outside an Organization, like Organizations with no
   policy, use `archived_task_retention_days`. An archived task on a board
   under an active legal hold is never deleted. Then it deletes the earlier
   versions legal holds kept whose holds were all released more than 30 days
   ago;
4. removes expired SAML sign-in state (request records and the assertion IDs
   kept against replay) on every run; see
   [Single Sign-On](single-sign-on.md#a-saml-sign-in).

The site and archived-task settings are application config. `config/config.exs`
keeps site events for 90 days and archived tasks for ever; `nil` keeps
everything:

```elixir
config :kanban, Kanban.Retention.PurgeWorker,
  site_audit_retention_days: 90,
  archived_task_retention_days: nil,
  batch_size: 1_000
```

- A site retention below 90 days, or any setting that is not a positive whole
  number of days, removes nothing for that step and logs a warning.
- Every step deletes `batch_size` rows per statement until a batch comes back
  short (an archived-task batch also takes the tasks that point at its own), so no statement holds a long lock. Running the job twice removes
  nothing the second time.
- An archived task is kept while a kept task points at it, as its child, its
  duplicate in the same Organization (in any, if its board is held) or a task
  on the same board that depends on it. A kept task is one
  that is not archived, was archived after the cutoff, is on a board under a
  legal hold, or is itself kept by this rule.
- A step that fails, for example because the database refuses the purge
  function, is logged and named in `failed_steps`; the other steps still run.
  A failed hold release is named `legal_hold_release:<id>`, a failed
  retention change `archived_task_retention_change:<id>`, one Organization's
  archived tasks `archived_tasks:<id>`, and the deletion of earlier versions
  `legal_hold_revisions`.
  An archived-task step that fails after some batches still counts the rows
  those batches removed, in `archived_task_count` and `archived_task_counts`.
  The log line names the step and the error's SQLSTATE (its condition name,
  such as `raise_exception`, or the five-character code for a custom one), or
  the exception type when there is none, never the error message.
  The job is not retried, because the next day's run repeats it.
- Retention is never held back for an audit stream destination. For an
  Organization with destinations, the purge first takes each destination's
  lease, waiting up to 30 seconds, then records every event a destination
  loses before receiving it as a gap, with an `audit_stream_gap` audit event
  that no destination can exclude. A destination created while the purge
  runs, starting from everything the audit log holds, gets a gap too, which
  can overstate how many events it lost. When the purge fails part way, its
  gap's last time is never later than the first event it was owed that is
  still there, as for every other destination, and never earlier than the
  gap's first time. When a lease can't be taken,
  that Organization's purge is skipped for the day and named in
  `audit_stream_skipped`; the other Organizations and steps still run.

Each run records one `retention_purge` audit event with the rows removed per
Organization (`organization_counts`), for site events (`site_count`), for
archived tasks (`archived_task_count`), for expired SAML sign-in state
(`saml_count`) and for unconfirmed release-list signups
(`release_signup_count`), plus `failed_steps` and `audit_stream_skipped`. A count is
`nil` when its step did not run.

## After deploying

Production runs migrations as the application role, so the migration that
installs the Organization purge function installs it in degraded form on a
hardened database, and the function cannot delete there. After deploying, run
the hardening command again and check the status, as described in
[Future migrations that alter audit_events](audit-log-database-roles.md#future-migrations-that-alter-audit_events).
Until then `Kanban.Release.audit_log_status/0` reports a reason such as
`:organization_purge_function_not_owned_by_owner_role`, and the daily job
records each Organization's purge in `failed_steps`. The site step fails the
same way, because it calls the same function, so `failed_steps` also holds
`"site"` and audit events with no Organization are kept past
`site_audit_retention_days` (90 days by default) until the hardening command
has been run again.

After every deploy, also check the legal hold guards with
`Kanban.Release.legal_hold_status/0`, as described in
[After every deploy](retention-and-legal-hold.md#after-every-deploy). It
reports whether every guard trigger is in place, and which Organizations a
hold pauses audit retention for; while it lists any, do not run the database
audit purge functions by hand.

The cron schedule is read when the application boots, so a running server
picks up the job only after a restart.
