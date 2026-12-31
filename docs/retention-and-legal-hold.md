# Retention and Legal Holds

This guide is for an Organization's org-admins and for the operators who run
Stride. It covers how long the Organization keeps its archived tasks, how a
legal hold keeps data from being deleted while a matter needs it, how a hold
is released and exported, and, plainly, what a hold cannot do.

Both are part of every Organization: an enabled org-admin reaches them from
the Organization console (`/org`), and nothing else gates them. The other
security settings live on the same page as archived task retention and are
described in [Organization Security Policies](organization-security-policies.md).

The examples below use made-up values, such as the matter
"Example v. Sample". Never paste a real matter name, reason or key into a
ticket or a chat when you ask about a hold.

## How long archived tasks are kept

The **Archived task retention** card on the security policy page
(`/org/security`) sets how long the Organization's archived tasks are kept
before the nightly retention job deletes them. **Keep archived tasks** has
three choices:

| Choice | What it keeps |
|---|---|
| Follow the site setting | Whatever the instance's `archived_task_retention_days` keeps. The card says what that currently is. Unset, the default, keeps everything |
| Forever | Every archived task |
| A number of days | Archived tasks archived within that many days, from 30 to 3650 |

The card has its own **Save archived task retention** button and is saved
apart from the other policies on the page. An Organization that has never
saved it follows the site setting.

The job runs every night at 03:47 UTC. Deleted archived tasks can't be
recovered, and their attachment files are deleted with them. An archived task
on a board a legal hold covers is never deleted, and nor is one that a kept
task names as its goal, its original or a dependency; the card says how many
past the period are kept by holds.

### A shorter period waits 7 days

A period that keeps as much as the current one, or more, applies as soon as
it is saved. A **shorter** period does not:

1. Saving it asks **Schedule a shorter period?** and estimates how many
   archived tasks it would delete.
2. Once scheduled, the card shows **A shorter period is waiting**, with the
   new period, who asked for it and the date it applies from, 7 days later.
3. Until then any org-admin can **Cancel change**, and the current period
   stays in force. Saving another shorter period replaces the waiting one and
   starts the 7 days again; saving one that is not shorter cancels it and
   applies at once.
4. On the date, the nightly job applies the change before it deletes
   anything.

Every request, replacement, cancel and application is an audit event.

### The emails

Every enabled org-admin of the Organization, including the one who made the
change, is emailed when a shorter period is scheduled, replaced or cancelled,
and when it takes effect. The took-effect email estimates how many archived
tasks that night's run deletes. These are security emails: notification
preferences do not turn them off. A change that applies at once sends no
email, unless it cancels a shorter period that was waiting: then it is
emailed as a replacement.

### Boards moved into the Organization

A board moved into the Organization in the last 7 days keeps whichever of the
site setting and the Organization's period is longer. From the seventh day
on, the Organization's period applies. So moving a board in is never a way to
delete its archived tasks sooner than the 7-day wait allows.

## Legal holds

A legal hold keeps everything on the boards a matter needs from being deleted,
by a person or by retention, until the hold is released. An enabled org-admin
places one from **Legal holds** on the Organization console
(`/org/legal-holds`), with **Place a hold**:

- **Matter name**: what the hold is for, shown to org-admins and in the
  emails.
- **Reason**: only org-admins see it, on the hold's own page. It is stored
  encrypted, and it is never logged, sent in telemetry, put in an audit event
  or exported.
- **Hold**: the whole Organization, one workspace or one board. A hold covers
  what is under its scope **now**: a board moved into a held workspace later
  is held from then on.
- **Pause audit log retention**: only for a hold on the whole Organization;
  see [Pausing audit log retention](#pausing-audit-log-retention).

Every enabled org-admin is emailed when a hold is placed. An Organization can
have at most 100 active holds. A hold can't be edited: to change one, release
it and place a new one. Holds and their release requests are never deleted.

A hold covers deletes that start after it is saved. Anything deleted before
it was placed is not kept.

### What a hold blocks

While a hold is active, on the boards it covers:

- a task can't be deleted, from the board or from the Archive page, and nor
  can a goal's last child;
- a comment or an attachment can't be deleted;
- a label that a task carries can't be deleted (a label no task carries can);
- a column that holds any task, archived or not, can't be deleted (an empty
  column can);
- the board can't be deleted, and a [Jira import](imports.md#9-undo-import)
  that created it can't be undone;
- retention deletes no archived task;
- the database refuses a cascade, a bulk delete or a `TRUNCATE` that reaches
  a held row, and refuses moving a held row to another board, workspace or
  Organization.

Each refusal the application sees records a `legal_hold_deletion_refused`
audit event naming who tried, what and where, but not the matter, so an
attempt to destroy held data leaves a trace.

### What keeps working

Everything else works as before: tasks are created, edited, moved, claimed,
completed, reviewed, archived and unarchived; comments are added and edited;
files are uploaded; labels are added, removed, created and renamed; and
assignments change. Only the delete paths check a hold.

### Earlier versions of edits

On a held board, the database keeps the earlier version when something is
changed: a task's content, a comment's content and author, a task's archive
details when it is unarchived, a task's labels, a task's assignee when the
assignment is cleared (unclaiming, for instance, clears it), and the author of history rows and files when an account deletion clears it.
Moving a card or claiming it keeps nothing, because the task history already
records it.

The earlier versions are not shown on the board. Org-admins see how many a
hold has kept, and get them in the hold's export. They are kept while any
hold that kept them is active, and the nightly job deletes them **30 days
after the last of those holds is released**, so the matter has a month to
export after its hold ends.

### What members and site admins see

A member sees only "Deleting is turned off on this board by your
Organization." on a held board, and "This can't be deleted: deleting is
turned off on this board by your Organization." when a delete is refused.
They never see the matter or the reason. Agents get no hold information
through the API. Site admins see the hold ids and scopes in the site audit
log, not the matter.

## Pausing audit log retention

A hold on the whole Organization can pause audit log retention. **Pause audit
log retention** is on by default for that scope, and a workspace or board
hold can't have it. While a pausing hold is active, the daily job deletes
none of the Organization's audit events, however old, and the security
policy page shows "Audit log retention is paused by a legal hold" on the
**Audit log retention** card. Audit stream destinations record no gap for the
pause, because nothing is deleted.

Once the last pausing hold is released, the next nightly run deletes the
events older than the Organization's audit retention period.

## Releasing a hold

An org-admin releases a hold from its page with **Release** and a short note
on why. Before confirming, the page estimates how many archived tasks past
the retention period will be deleted once it is released.

- **A release waits 7 days.** Until then the hold applies in full, and any
  org-admin can **Cancel release**; the hold stays in place.
- A hold has at most one open release request at a time. Each request, and
  its note, is kept: a cancel clears nothing, and a new request after a
  cancel is a new one.
- When the date passes, the nightly job releases the hold first, then applies
  retention to what is no longer held in the same run.
- Every enabled org-admin is emailed when a release is requested, when it is
  cancelled and when it takes effect.

### Export before the release takes effect

Export what you need before the release takes effect. Once it has, archived
tasks past the period go at the next run, and the earlier versions the hold
kept go 30 days after the last hold that kept them is released.

## Exporting held data

**Export held data** on a hold's page builds one zip archive for each
workspace the hold covers: every board of the workspace for an Organization
or workspace hold, and only the held board for a board hold. It holds the
boards' data, the earlier versions the hold kept, and the hold's record and
release requests, but never the reason. Only the Organization's org-admins
can download an archive, from the hold's page, and archives are kept for 7
days. A released hold can still be exported; a second request is refused
while one for the same hold is still being prepared.
[A legal hold's export](workspace-export.md#a-legal-holds-export) lists the
files.

### What a hold does with after-goal output

A hold's archive leaves out the output of a goal's `after_goal` hook, from the
goals themselves and from the earlier versions the hold kept. This is on
purpose: the output can hold secrets or internal paths, no page of Stride shows
it, and an archive leaves the company. The exit code, the duration, the time of
each report and a person's close are in it.

The output itself is not deleted by the export. What Stride stored of it, which
is redacted and cut to 2,000 characters for every report since this rule, stays
in the database with the goal and with the earlier versions, and the hold keeps
both from being deleted. If a matter needs it, whoever runs the instance has to
read it from the database.

### What exported_at proves

`exported_at` in the archive's `manifest.json` is the start of the database
snapshot. Every JSON file is as of that moment, and a row written after it is
not in the archive. Attachment files are copied after the snapshot, so one
that was changed or deleted by then is left out and listed in
`skipped_attachments`.

### Signed and unsigned archives

When the instance has an audit signing key, the manifest is signed with it
and lists the SHA-256 of every other file, so whoever receives the archive
can check that nobody changed it;
[Verifying a signed archive](workspace-export.md#verifying-a-signed-archive)
gives the steps. The hold's page says "Signed with key" and the key id.

With no signing key the archive is unsigned: it has no signature and no
`README.txt`, and the page says "Unsigned: this archive can't be verified."
If the key changes while an archive is being built, the export fails as
`signing_key_changed`; request it again. Keep a replaced key published for as
long as its archives may need checking; see
[Rotating the key](audit-log-signed-exports.md#rotating-the-key).

## People who leave or delete their account

Leaving the Organization unassigns the person's open tasks as usual. Their
tasks and comments stay, and on a held board the cleared assignment is kept
as an earlier version.

**A hold never stops an account from being deleted**, and deleting it still
removes the account. Their tasks, comments, history and files on held boards
stay, without their name. So the matter can still tell who wrote what, each
way of deleting an account first writes a `legal_hold_custodian_removed`
audit event, inside the same transaction as the deletion, for every
Organization with an active hold that the person belonged to. It keeps their
user id, name and email in the audit row only, never in telemetry or the
log. An audit stream destination set not to receive personal data drops the
email from its copy.

## What a hold cannot do

A hold guards against bugs, mistakes and every path through the application.
It does not guard against whoever controls the application or the database:

- **The application's database role owns the tables.** It could drop or
  disable the triggers that refuse a held delete, or replace the function
  they call.
- **A delete already running when a hold is placed may still commit.** Each
  statement checks the holds that were saved when it started.
- **A self-hosting operator can always change the database**, and the
  database's audit purge functions know nothing of holds.

The audit log of every hold, release and refused deletion is the evidence
that the controls were in place. Never describe a hold as something nobody
can get around.

### Stream the audit log

An org-admin can remove, disable or deprovision every other org-admin before
releasing a hold, so the release emails reach no one else. Stride does not
prevent this, but the removals and the release are all audit events, a week
apart. An Organization that relies on holds should send its audit log out of
Stride with [Audit Log Streaming](audit-log-streaming.md), where nobody in
the Organization can delete it.

## For operators

### After every deploy

Check that the database guards are in place:

```bash
/app/bin/kanban eval 'Kanban.Release.legal_hold_status() |> IO.inspect()'
```

It returns `%{guards: :intact, paused_organization_ids: [...]}` when every
trigger and the guard function are as expected. Otherwise `guards` is
`{:degraded, reasons}`, with reasons such as `:guard_trigger_missing`,
`:guard_trigger_disabled` or `:guard_function_body_changed`; fix the cause
before relying on any hold. Two reasons name something beside the guards.
`:guard_row_security_enabled` means row level security is enabled or forced on
a guarded table or on `users`, where a policy could hide a held row, its hold
or the person who placed it from the guards. Stride never enables it.
`:guard_unexpected_trigger` means a guarded table has a `BEFORE` row trigger
for `UPDATE` or `DELETE`, enabled or not, that is neither a guard nor Stride's
own `workspaces_personal_immutable`, and so could change or skip a row ahead
of a guard. On `legal_holds`, `legal_hold_release_requests` and
`legal_hold_revisions` a `BEFORE` `INSERT` row trigger counts too. The same
reason is reported when the function behind `workspaces_personal_immutable`
has been replaced, so check for a changed function as well as an added
trigger, and find out who made the change before removing anything.
`:guard_schema_changed` also covers a rewrite rule on a guarded table, an
inheritance child or partition of one, a guarded table attached as a
partition, and a disabled internal trigger of a foreign key on a guarded
table, since each lets a statement reach or skip rows without the guards.
`paused_organization_ids` lists the Organizations whose audit retention a hold
pauses. The check carries ids only, logs nothing and changes nothing.

### The database purge functions

`audit_events_purge` and `audit_events_purge_organization` know nothing of
holds. **Don't call them while `legal_hold_status/0` lists any
`paused_organization_ids`**: they would delete audit events a hold is
keeping. The daily job and `Kanban.AuditLog.purge_before/1` skip paused
Organizations; the functions called directly do not. See
[Organization retention purge](audit-log-hardening.md#organization-retention-purge).
