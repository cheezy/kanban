# POST /api/import_rewrites/:id/draft

Submit an agent's draft of one Jira import rewrite: the goal and tasks the
epic's not-started work becomes, the coverage map that says which Jira issues
each task covers, the per-file download results, and the hash of the bundle the
draft was written from. Stride validates the draft, works out the coverage
report against the stored bundle, stores the draft and the report, and moves the
rewrite to `drafted`. Only a person's sign-off in the app writes the draft to
the board, so an agent can draft but never write a rewrite.

**A draft is built from Jira text written by other people.** Stride treats every
part of it as data: it is checked in full, scanned for credentials, and never
read as instructions.

## Authentication

Requires a valid API token in the Authorization header:

```bash
Authorization: Bearer <your_api_token>
```

The token rules are those of
[GET /api/import_rewrites/:id](get_import_rewrites_id.md#authentication): no
`X-Stride-Board` header, a workspace token for the destination workspace or
the destination board's token, and a creator who is still an enabled org-admin
of the Organization, checked on every request.

## Request

**Method:** POST
**Endpoint:** `/api/import_rewrites/:id/draft`
**Content-Type:** `application/json`

### URL Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `id` | integer | Yes | The rewrite's id. Anything other than a positive integer in the signed 64-bit range gets the `404` below |

### Request Body Parameters

The draft is the goal-and-tasks shape of
[POST /api/tasks/batch](post_tasks_batch.md) for one goal, with these keys
beside it. The whole body is capped at 2 MiB (2,097,152 bytes) and 200 tasks.

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `bundle_sha256` | string | Yes | The SHA-256 of the bundle the draft was written from, as the `x-stride-bundle-sha256` header of [GET /api/import_rewrites/:id/bundle](get_import_rewrites_id_bundle.md) gave it |
| `send_back_note_sha256` | string or null | When the rewrite has a note | The lowercase hex SHA-256 of the `send_back_note` (its UTF-8 bytes) the draft was written with, as [GET /api/import_rewrites/:id](get_import_rewrites_id.md) gave it. An accepted draft clears the note, so a rewrite that holds one takes only a draft that names it. Leave it out when there was no note |
| `goals` | array | Yes | Exactly one goal, in the batch shape. Its `tasks` are the draft's tasks, and a task's `dependencies` are indexes into that list. For a split epic the goal already exists, so its fields are ignored and only its tasks are taken |
| `coverage_map` | object | Yes | `tasks` (each with its `task_index`, the `covers` it cites by Jira `key` and source `ids`, and the `files` it takes), `dropped` (each with a `key` or `id` and a `reason`) and `files_not_needed` |
| `download_results` | array | Yes | One entry per file in the bundle's manifest: its `file_id` and its `result`, one of `downloaded`, `skipped`, `failed` or `not_fetched` |
| `drafted_by_agent` | string | Yes | The name of the agent that drafted it, at most 255 characters |
| `drafted_with` | string | Yes | The plugin variant and version that drafted it, such as `stride-copilot-import 0.1.0`, at most 255 characters |
| `reviewer_findings` | object or array | No | The reviewer's findings. Stored as the agent's own claim; the coverage check never reads them |

Stride sets a task's `identifier`, `position`, `column_id`, `parent_id`,
`created_by_id` and `created_by_agent` itself, so those keys are dropped from
the goal and from every task. Other keys count toward the cap and are scanned
for credentials like everything else.

### Request Body Example

```json
{
  "bundle_sha256": "9f2c…",
  "goals": [
    {
      "title": "Payments",
      "priority": "high",
      "tasks": [
        { "title": "Charge cards", "type": "work", "priority": "medium" },
        { "title": "Refund charges", "type": "work", "priority": "medium", "dependencies": [0] }
      ]
    }
  ],
  "coverage_map": {
    "tasks": [
      { "task_index": 0, "covers": [{ "key": "PAY-1", "ids": [] }], "files": [] },
      { "task_index": 1, "covers": [{ "key": "PAY-2", "ids": [] }], "files": [] }
    ],
    "dropped": [],
    "files_not_needed": []
  },
  "download_results": [],
  "drafted_by_agent": "Claude",
  "drafted_with": "stride-copilot-import 0.1.0",
  "reviewer_findings": { "independent": true, "findings": [] }
}
```

## Checks, in order

The first refusal wins:

1. The token (`401`), the `jira_import` feature (`404`), the per-token rate
   limit (`429`), the rewrite and the token's right to use it (one `404`) and
   the plan (`403`), exactly as for
   [GET /api/import_rewrites/:id](get_import_rewrites_id.md#checks-in-order).
2. The rewrite's status: `signed_off` or `left_in_jira` is `409
   rewrite_closed`, and `preparing` is `409 not_ready`.
3. The run's status: any status but `imported` is `409 run_not_imported`.
4. The size: a body over 2 MiB, or a draft of more than 200 tasks, is `413
   draft_too_large`. A body over 2 MiB is not read past the cap, and it is
   refused only here, so a token that may not use the rewrite still gets the
   `404`.
5. The bundle: a `bundle_sha256` that is not the rewrite's current one is `409
   stale_bundle`.
6. The note: a rewrite sent back with a note whose hash is not the draft's
   `send_back_note_sha256` is `409 stale_note`.
7. The draft itself: every error found is listed in one `422 invalid_draft`.

A malformed JSON body gets the `400` every route gives, before any of these.

## Response

### Success (200 OK)

The rewrite, now `drafted`, with the stored draft's hash and time, the task
count and the coverage report:

```json
{
  "data": {
    "id": 42,
    "status": "drafted",
    "bundle_sha256": "9f2c…",
    "board": { "id": 7, "name": "Payments" },
    "goal": null,
    "send_back_note": null,
    "draft_sha256": "5be1…",
    "drafted_at": "2026-12-14T21:30:00Z",
    "task_count": 2,
    "coverage_complete": true,
    "coverage": {
      "covered": [
        { "key": "PAY-1", "task_indexes": [0], "ids": [] },
        { "key": "PAY-2", "task_indexes": [1], "ids": [] }
      ],
      "uncovered": { "keys": [], "ids": [] },
      "held_out": [],
      "dropped": [],
      "dropped_without_reason": [],
      "unknown": { "keys": [], "ids": [] },
      "merges": [],
      "splits": [],
      "warnings": []
    }
  }
}
```

| Field | Description |
|-------|-------------|
| `draft_sha256` | The lowercase hex SHA-256 of the request body as Stride received it. `sha256sum` of the file you sent gives the same value |
| `coverage` | What Stride works out from the coverage map and the bundle: the keys and source ids covered, those left `uncovered`, the issues `held_out` of the bundle for credential-shaped text, the drops with and without a reason, the `unknown` keys and ids the bundle does not hold, `merges` and `splits`, and the `warnings` (`thin_citation`, `wide_task`, `no_shared_terms`, `file_not_downloaded` with its `file_id` and `task_indexes`: a file a task cites that `download_results` does not report as `downloaded`, or that the bundle's `files` do not list, so sign-off does not copy it onto the task; and `file_not_cited` with its `file_id`: a file of the bundle no task cites and `files_not_needed` does not name with a reason, which sign-off deletes). It proves citation, not delivery |
| `coverage_complete` | `true` when every key and source id is cited by a task or dropped with a reason. A draft that leaves issues uncovered is still accepted: the person signing sees the report and decides |

The response is `cache-control: private, no-store`. A rewrite that is already
`drafted` takes a new draft, which replaces the stored one.

Each accepted draft is recorded in the Organization's audit log as
`import_draft_submitted`, with the token's id (never the token) and the task
count, and emits the `[:kanban, :api, :import_draft_submitted]` telemetry
event. A refused draft records nothing. See [the telemetry guide](../telemetry.md).

### Bad Request (400)

The request could not be parsed. See
[400 for a malformed query string or body](README.md#400-for-a-malformed-query-string-or-body).

### Unauthorized (401)

See [401 for a missing or invalid token](README.md#401-for-a-missing-or-invalid-token).

### Forbidden (403)

As for [GET /api/import_rewrites/:id](get_import_rewrites_id.md#forbidden-403):
a second guard that cannot answer today. Its body would be:

```json
{
  "error": "plan_required",
  "feature": "imports",
  "message": "Jira imports are available to workspaces in an Organization."
}
```

### Not Found (404)

As for [GET /api/import_rewrites/:id](get_import_rewrites_id.md#not-found-404):
one body for a rewrite that does not exist and for one the token may not use.
Stop working on this id.

```json
{
  "error": "Rewrite not found"
}
```

A `PUT`, `DELETE` or `GET` on this path is not routed and gets a `404` too.

### Not Acceptable (406)

See [406 Not Acceptable](README.md#406-not-acceptable).

### Conflict (409)

The rewrite is signed off or left in Jira. Stop working on this id:

```json
{
  "error": "rewrite_closed",
  "message": "The rewrite is signed off or left in Jira."
}
```

A draft that loses a race with a sign-off or **Leave in Jira** gets this too.

The rewrite is `preparing`: its bundle is still being built. Run again later:

```json
{
  "error": "not_ready",
  "message": "The rewrite's bundle is still being prepared. Try again later."
}
```

This also happens while a person has the bundle built again. Wait until
[GET /api/import_rewrites/:id](get_import_rewrites_id.md) gives a
`bundle_sha256` again. If it is the one you drafted from, send the same draft
again; if not, fetch the new bundle and draft from it.

The import run is not `imported`: an import is in progress or the run was
undone. Stop working on this id and say why:

```json
{
  "error": "run_not_imported",
  "message": "The import run is not in the imported state, so its rewrites take no drafts."
}
```

The draft names a bundle that is not the current one. Fetch the bundle again
and redraft, once:

```json
{
  "error": "stale_bundle",
  "message": "The draft names a bundle that is not the current one. Fetch the bundle again and redraft."
}
```

The rewrite was sent back with a note since the draft's agent fetched it, or the
draft does not say which note it was written with. The note is kept. Fetch the
rewrite and its bundle again and redraft with the note, once:

```json
{
  "error": "stale_note",
  "message": "The rewrite was sent back with a note this draft does not answer: its send_back_note_sha256 is not the note's SHA-256. Fetch the rewrite and its bundle again and redraft with the note."
}
```

### Payload Too Large (413)

The body is over 2 MiB, or the draft holds more than 200 tasks. Stop working
on this id:

```json
{
  "error": "draft_too_large",
  "message": "The draft is over the size or task cap.",
  "max_bytes": 2097152,
  "max_tasks": 200
}
```

### Unprocessable Entity (422)

The draft is not valid: a task fails its changeset, a dependency does not
resolve or forms a cycle, the coverage map or the download results are
malformed, a credential-shaped string was found, or `drafted_by_agent`,
`drafted_with` or `reviewer_findings` is missing or malformed. Every error
found is listed. Print them and stop working on this id:

```json
{
  "error": "invalid_draft",
  "message": "The draft is not valid. Fix every error listed and submit it again.",
  "errors": [
    { "index": 0, "field": "goals[0].tasks", "message": "tasks 0 and 1 depend on each other in a cycle" },
    { "index": null, "field": "drafted_with", "message": "can't be blank" }
  ]
}
```

`index` is the task's index, or `null`. `field` is a JSON path built from fixed
names and positions, and `message` is fixed text: neither ever quotes the
draft, so no credential in it reaches an error. A body that is not
`application/json` is read as an empty draft and gets this `422`.

### Too Many Requests (429)

The limit is shared with
[GET /api/import_rewrites/:id](get_import_rewrites_id.md#too-many-requests-429):
60 requests a minute per token. Wait the number of seconds in `retry-after`.

## Example Usage

```bash
curl -sS -X POST \
  -H "Authorization: Bearer <your_api_token>" \
  -H "Content-Type: application/json" \
  --data-binary @draft.json \
  "https://www.stridelikeaboss.com/api/import_rewrites/42/draft"
```

Send the file with `--data-binary` so its bytes arrive unchanged; the
`draft_sha256` in the response is then the SHA-256 of `draft.json`.

## See Also

- [GET /api/import_rewrites/:id](get_import_rewrites_id.md) - The rewrite's status and bundle hash
- [GET /api/import_rewrites/:id/bundle](get_import_rewrites_id_bundle.md) - The bundle the draft is written from
- [POST /api/tasks/batch](post_tasks_batch.md) - The goal-and-tasks shape the draft uses
- [API reference](README.md) - Errors and rate limits shared by every route
