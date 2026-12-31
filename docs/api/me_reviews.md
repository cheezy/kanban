# GET /api/me/reviews/:task_id

What the Stride mobile app's review screen shows for one task waiting in Review
([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §6.4, §7.5): the
agent's summary, the reviewer's verdicts, the acceptance criteria, the security
review, the behaviour matrix, the changed files with the flagged ones first, the
size of the change, and whether this device may approve it.

The app lists the reviews waiting on the person with
[GET /api/me/reviews](me_decisions.md#get-apimereviews), the review queue, and
opens one here.

This is not an agent endpoint. Agents keep using the routes in the
[API reference](README.md) with their API token.

## Authentication

A device access token, sent as `Authorization: Bearer <token>`, exactly as for
[GET /api/me](get_me.md#authentication). The app sends the same
[`X-Stride-App` header](get_me.md#the-version-header), and an outdated app is
answered `426` before its token is checked.

## Who can see a review

The task must be waiting in the Review column for a decision, on a board the
person can **write** to: the same pending-review query and board-write check
the web Review Queue (`/review`) uses before an approval. A task that is
missing, not waiting for review, archived, on a board the person cannot see, on a board
they can only read, and an id that is not a positive integer in the signed
64-bit range all answer the same `404 {"error": "Not Found"}`, so the answer
reveals nothing about the task.

## Plans

The route is plan-gated with the `mobile_app` feature (design §10). While paid
plans are enforced, Stride checks the person's plan first and then the task's
board, so a person in an Organization still cannot use the app on a board
outside it. The board is checked only once the person is known to be able to
review the task. A refusal is:

```json
{
  "error": "plan_required",
  "feature": "mobile_app",
  "message": "The Stride app is available to boards in an Organization."
}
```

with `403 Forbidden`. `error` is always `plan_required`, so the app can show its
locked panel without matching the message.

## The response

`200 OK`:

```json
{
  "data": {
    "task": {
      "id": 4812,
      "identifier": "W2701",
      "title": "Show the member list on the org page",
      "priority": "high",
      "completed_by_agent": "Claude Opus 4.6",
      "time_spent_minutes": 45,
      "board": {"id": 55, "name": "Stride Development"},
      "goal": {"id": 4800, "identifier": "G530", "title": "Organization console"},
      "attachments": [
        {
          "id": 731,
          "filename": "sync-button.jpg",
          "content_type": "image/jpeg",
          "byte_size": 2481133,
          "sha256": "3f0a9b6c1d2e4f5a6b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c",
          "comment_id": null,
          "uploaded_at": "2026-12-30T14:05:09Z",
          "uploaded_by_name": "Sam Rivera"
        }
      ]
    },
    "summary": "Added the member list and its query.",
    "verdicts": [
      {"section": "acceptance_criteria", "status": "passed", "note": null},
      {"section": "testing_strategy", "status": "passed", "note": null},
      {"section": "patterns", "status": "failed", "note": "The member query is written in the LiveView."},
      {"section": "pitfalls", "status": "passed", "note": null},
      {"section": "security_considerations", "status": "passed", "note": null}
    ],
    "acceptance_criteria": [
      {"criterion": "Members are listed by name", "status": "met", "evidence": "test/kanban_web/live/org_live_test.exs"}
    ],
    "security_considerations": [
      {"consideration": "Only members see the list", "status": "mitigated", "detail": "Scoped to the Organization"}
    ],
    "security_findings": {"critical": 0, "important": 0, "minor": 0},
    "project_checks": {"met": 12, "not_met": 0, "not_applicable": 3},
    "exploratory": {"count": null, "note": "see_notes_on_web"},
    "behaviour_matrix": [
      {"category": "Happy path", "behaviour": "Lists the members", "test_name": "lists members", "type": null, "status": "passing"}
    ],
    "files": [
      {"index": 1, "path": "lib/kanban_web/live/org_live/show.ex", "additions": 11, "deletions": 2, "truncated": false, "flagged": true, "flag_reason": "issue"},
      {"index": 0, "path": "lib/kanban/organizations.ex", "additions": 20, "deletions": 0, "truncated": false, "flagged": false, "flag_reason": null}
    ],
    "files_version": "q2l9v0ZsB3m7xQ1a",
    "review_fingerprint": "3f9a1c0e6b2d4f8a7c5e9b1d3f7a2c4e6b8d0f2a4c6e8b0d2f4a6c8e0b2d4f6a",
    "size": {"files": 2, "files_unknown": false, "changed_lines": 33, "truncated": false, "large_change": false},
    "approvable_here": true,
    "approvable_here_reason": null,
    "device_limits": {
      "max_files": 10,
      "max_files_set_by": "stride",
      "max_changed_lines": 500,
      "max_changed_lines_set_by": "stride"
    },
    "review_requested_at": "2026-11-18T09:30:00Z",
    "waiting_since": "2026-11-18T09:30:00Z",
    "holds_up": [
      {"id": 4813, "identifier": "W2702", "title": "Invite members from the org page"}
    ]
  }
}
```

Every key is always present, and a value that is not known is `null`. Keys are
only ever added, never removed or renamed, while a supported app version reads
them (design §7.2).

### The verdicts

`verdicts` has one entry per section, always in this order:
`acceptance_criteria`, `testing_strategy`, `patterns`, `pitfalls` and
`security_considerations`. `status` is `passed`, `failed`, `not_assessed` or
`null`, resolved by exactly the functions the `/review` verdict cells use, so
the app and the web never show one task with different verdicts. `note` is the
reviewer's note for the section. A task with no review verdicts at all, for
example one whose review was skipped, has `verdicts: []`.

`acceptance_criteria` and `security_considerations` are the reviewer's
per-item results. When the reviewer gave none, they are the task's own criteria
and considerations, with a `null` status. A reviewer criterion whose text is
missing or blank keeps its status with a `null` `criterion`, so a `not_met` is
never dropped. `security_findings` counts the reviewer's security issues by
severity, a severity outside the three counting as `minor` as `/review` groups
it, and `project_checks` counts its project checks by status.

`behaviour_matrix` is the matrix the reviewer echoed back, as `/review` shows
it, and is empty when it echoed none. A row's `type` is the kind of test it
names, such as unit or integration, or `null` when the reviewer gave none.

`task.attachments` lists the task's files, oldest first, as
[the task's own answer](me_tasks.md#get-apimetasksid) does, and is `[]` when
there are none. The bytes come from
[the download](me_task_attachments.md#downloading-a-file).

`exploratory.count` is always `null` today: no structured exploratory result is
stored, and the completion notes are free text that is never parsed. The app
shows "See notes on the web" for it.

### The files

`files` lists each changed file once. `additions` and `deletions` come from the
stored diff, and `truncated` says whether that diff was cut at the per-diff
cap. `index` is the file's position in the stored changed files, which
[the file's diff route](me_review_file.md) takes. A task that stored no diffs lists the files it
named instead, with `index`, `additions` and `deletions` all `null`.

A file is **flagged** when a reviewer issue names it, or when the security
section does:

- `flag_reason: "security"` when a security issue names the file, when the
  text of a security consideration whose status is not `mitigated` or
  `not_applicable` names it (a `partial`, `unmitigated` or status-less one),
  or when the security section failed and its note names it;
- `flag_reason: "issue"` when any other issue names it.

An issue may write its file as `path`, `./path`, `path:12`, `path:12:3`,
`path:12-15` or `path#L12`, with backslashes or doubled slashes, or as a longer
path that ends in `/` plus the listed one (a `b/` diff prefix or an absolute
path). Security text may name a file as `path` or `./path`. Two stored entries
that spell one path differently are one file. An issue that names a file that
is not in the list flags nothing. Flagged files
come first; otherwise the files are in diff order. When the reviewer's issues
carry no file at all, nothing is flagged and the files stay in diff order.

The diffs themselves are not in this response: the app fetches one file's
highlighted diff at a time from
[GET /api/me/reviews/:task_id/files/:index](me_review_file.md).

`files_version` is the version of the stored file list the `index` values
point into. It changes whenever an agent reorders, renames, adds or removes a
stored file or changes a diff, including a change that leaves
`review_requested_at` as it was. The app sends it back with each file request,
which answers `409 files_changed` instead of another file's diff once the list
has changed (see [the file route](me_review_file.md#errors)).

### Size and approvable_here

`size` counts the change as the large-change guard does (design §7.6): the
files, the added plus deleted lines of the stored diffs, and whether any diff
was cut at the cap. `size.files` counts the same paths `files` lists, under the
same spellings, so `./lib/a.ex` and `lib/a.ex` are one file. A stored entry's
path is the file's name as it stands, so `data/t:1` and `data/t:2` are two
files.

What the guard cannot read is never small:

- A task that stored no diffs has its files counted from the list it named,
  split on commas, semicolons, newlines and spaces, with list markers
  (`- `, `1. `) and quotes dropped, and a trailing location such as
  `lib/a.ex:40` read as its file. When that list holds anything that is not
  a path, such as a count (`14 files`, `14.`) or a sentence, `files` is
  empty, `size.files` is `0` and `size.files_unknown` is `true`.
- A stored diff with no usable path (`./`, `:12`) makes the files unknown in
  the same way, since the app could not list or open it.
- A stored diff that is not a plain unified patch (a combined, context or
  word diff, a `--stat` summary, a patch indented by its sender, a hunk
  header that does not parse, a sentence) has lines the guard cannot count.
  Neither can it count one that announces a change and shows none: a file's
  `diff` line or a hunk header with nothing changed after it.
- A diff whose last line is the truncation marker, with or without
  whitespace around it, was cut at the cap.

`large_change` is `true` above 10 files or 500 changed lines, in each of those
four cases, and whenever this device may not approve the change.

`device_limits` is the size of change **this device** may approve on the task's
board, and who set it:

```json
{
  "max_files": 4,
  "max_files_set_by": "organization",
  "max_changed_lines": 500,
  "max_changed_lines_set_by": "stride"
}
```

- The limits are those of the Organization the task's **board** belongs to
  ([Approval limits](../organization-security-policies.md#approval-limits)),
  not of the person's own Organization. A board in a personal workspace has
  Stride's.
- Where the Organization set nothing, Stride's own limits hold: 10 files and
  500 changed lines on a phone, and none on a tablet. A number that is no limit
  is `null`, and so is its `_set_by`.
- An Organization's phone limit above 10 files or 500 lines counts only on a
  phone that passed its [check](me_devices.md#check-a-device). Any other phone
  gets Stride's number, with `"stride"`.
- `0` means the Organization does not let that kind of device approve at all.
- A change whose files are unknown is over any limit. A change whose lines are
  unknown, or whose diff was cut, is over any limit of lines.
- A change that stored no diff has 0 changed lines, not unknown ones, so of the
  limits of lines only `0` refuses it.

`approvable_here` says whether **this device** may approve the review: whether
the change is within `device_limits`. `approvable_here_reason` is
`"too_large_for_phone"` when it is `false`, on a tablet too, the same code the
approve route answers with, and `null` otherwise. Requesting changes is never
limited. The app must not work this out for itself, and the answer gives no
right to approve: the server reads the limits again when the approval is made.

App version 1.0 does not know `device_limits`. It shows its own sentence for a
change that is too large for a phone, which a tablet over its limit shows too.
On an Android tablet, version 1.0 may also say that a change cannot be
approved on a phone when the Organization's raised limit lets a checked phone
approve it.

To approve, the app asks for an approval challenge and sends a signed
approval: see [Approve a review in the app](me_review_approval.md). The
challenge request sends back `review_fingerprint` from this response
unchanged. It is a SHA-256 fingerprint, in 64 lowercase hexadecimal
characters, of what this screen shows that decides the approval: the task
fields in `task` but not its `attachments`, the description, the submission's
completion fields and the status of each entry in `verdicts`. When the task has
changed since this response, the challenge answers `409 edited`, and the app
reloads the review. Treat the value as opaque and compare it only for equality.
To send the task back with feedback, see
[Request changes on a review in the app](me_review_request_changes.md).

### Timestamps and holds_up

`review_requested_at` is when the task last entered Review, and is `null` for a
task that predates that stamp. An approval is bound to it. `waiting_since` is
the age `/review` shows: `review_requested_at`, else when the task was last
updated.

`holds_up` lists the tasks on the same board that depend on this one and are
not yet completed, by id.

## Errors

- `401 {"error": "Invalid access token"}` for a missing, expired or revoked
  device token, and for a device revoked while the request was in flight,
  which never receives the data.
- `403` with the `plan_required` body above.
- `404 {"error": "Not Found"}` as described in
  [Who can see a review](#who-can-see-a-review).
