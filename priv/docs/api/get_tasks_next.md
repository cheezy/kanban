# GET /api/tasks/next

Get the next available task from the Ready column that matches your agent's capabilities.

## Authentication

Requires a valid API token in the Authorization header:

```bash
Authorization: Bearer <your_api_token>
```

## Request

**Method:** GET
**Endpoint:** `/api/tasks/next`

### Query Parameters

All four parameters are optional. Only `exclude` changes which task is
returned; the other three change how and when it is answered.

| Parameter | Values | Default | Effect |
|---|---|---|---|
| `skills_version` | Your installed Stride skills version, e.g. `1.0` | absent | Every 200 response that returns a task carries `current_skills_version`; the 403 and 404 bodies do not. When the version you send is strictly older than it, the response also carries a `skills_update_required` object. An equal, newer or unreadable version adds nothing |
| `response_view` | `slim` | absent (full) | `slim` returns an eleven-key summary of the task instead of the full object, the same summary [GET /api/tasks](get_tasks.md#selecting-the-response-view) uses. Any other value returns the full task. The skills-version keys are present under both views |
| `wait` | A whole number of seconds from `1` to `50` | absent (answer at once) | When no task is claimable, hold the request open for up to that many seconds and answer as soon as one becomes claimable. See [Long polling](#long-polling). Any other value is a 422 |
| `exclude` | A comma-separated list of up to 50 task identifiers, e.g. `W19,W21` | absent (exclude nothing) | Leave those tasks out of the candidates, so the next one in order is returned instead. Applies to the immediate answer and to every re-check of a `wait`. See [Excluding tasks](#excluding-tasks). A malformed or over-long value, or `exclude` named more than once, is a 422 |

## Response

### Success (200 OK)

Returns the first task that meets every condition in
[Task Selection Logic](#task-selection-logic) below.

```json
{
  "data": {
    "id": 123,
    "identifier": "W21",
    "title": "Implement authentication",
    "description": "Add JWT authentication to the API",
    "status": "open",
    "priority": "high",
    "complexity": "medium",
    "needs_review": true,
    "type": "work",
    "column_id": 5,
    "created_by_id": 1,
    "created_by_agent": null,
    "assigned_to_id": null,
    "completed_by_agent": null,
    "time_spent_minutes": null,
    "review_status": null,
    "review_report": null,
    "parent_id": null,
    "dependencies": [],
    "inserted_at": "2025-12-28T10:00:00Z",
    "updated_at": "2025-12-28T10:00:00Z",
    "completed_at": null
  },
  "current_skills_version": "1.0"
}
```

### Forbidden (403)

Your token is a board token, and the user who created it no longer has access
to the token's board. Every read checks this again on every request, so a board
token stops reading once its user is removed from the board, or stops being an
org-admin of (or leaves) the Organization their access came from. Any access is
enough to read, read-only included. See [Token Scope](../AUTHENTICATION.md#token-scope).

```json
{
  "error": "Not authorized — board membership required",
  "documentation": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/README.md",
  "getting_started": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/GETTING-STARTED-WITH-AI.md"
}
```

### Not Found (404)

No tasks available that match your capabilities:

```json
{
  "error": "No tasks available in Ready column matching your capabilities"
}
```

### Unprocessable Entity (422)

`wait` is not a whole number of seconds from 1 to 50. It is rejected rather
than clamped, so a client bug shows up instead of waiting a different time:

```json
{
  "error": "wait must be a whole number of seconds from 1 to 50",
  "documentation": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/get_tasks_next.md#long-polling",
  "common_causes": ["..."]
}
```

`exclude` is not a comma-separated list of at most 50 task identifiers (see
[Excluding tasks](#excluding-tasks)). The message never repeats the value you
sent:

```json
{
  "error": "exclude must be a comma-separated list of at most 50 task identifiers, such as W19,W21",
  "documentation": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/get_tasks_next.md#excluding-tasks",
  "common_causes": ["..."]
}
```

When both `exclude` and `wait` are malformed, the `exclude` error is the one
returned.

### Too Many Requests (429)

Your token already holds as many waiting requests as it may (10 by default),
and no task is claimable right now. The response carries a `retry-after`
header. A request without `wait` is never refused for this reason.

```json
{
  "error": "Too many requests"
}
```

## Example Usage

```bash
curl -X GET \
  -H "Authorization: Bearer stride_dev_abc123..." \
  https://www.stridelikeaboss.com/api/tasks/next
```

## Long polling

Add `wait=N` to wait up to `N` seconds (1 to 50) for a claimable task instead
of polling:

```bash
curl -H "Authorization: Bearer $STRIDE_API_TOKEN" \
  "$STRIDE_API_URL/api/tasks/next?wait=30"
```

- If a task is already claimable, it is returned at once.
- Otherwise the request stays open. Each change on your token's board wakes it
  and the server re-runs the same selection query, so it answers with a task
  as soon as one becomes claimable for your token, with the same 200 body as
  without `wait`.
- If nothing becomes claimable in time, it answers with the usual 404 body.
  A claim that expires during the wait is picked up at that point, not sooner.
- Only changes on your token's own board can wake the request; a task on a
  board your token cannot see never does.
- One token may hold up to 10 waiting requests at once; beyond that a request
  that finds nothing gets a 429 instead of waiting.
- The server holds no database connection while it waits. A deploy closes any
  waiting request, so treat a dropped connection like an empty answer and ask
  again.
- Every response the endpoint itself answers (200, 404, 422 and 429) carries
  the header `x-stride-wait: 1`, so a client can tell the server supports
  `wait`. Responses refused before the endpoint runs (401, 403, 406) do not.
  An older server omits the header and ignores `wait`, answering at once.
- This endpoint does not claim the task, so two agents waiting on the same
  board can both be offered the same task; only one claim will succeed.
- The MCP tool `stride_next_task` does not wait.
- `exclude` applies to every re-check. A task you excluded that becomes
  claimable during the wait wakes the request, is skipped, and the request
  keeps waiting.

## Excluding tasks

Add `exclude` when you hold a task you cannot finish yet (it is waiting on an
outside merge, it failed, or its review is blocked) and want the task after it
instead of the same one again:

```bash
curl -H "Authorization: Bearer $STRIDE_API_TOKEN" \
  "$STRIDE_API_URL/api/tasks/next?exclude=W19,W21&wait=30"
```

- **Format**: task identifiers separated by commas, each letters followed by
  digits (`W19`, `D7`). Spaces around an entry, lowercase, repeats and a
  trailing comma are accepted: `w19, W19,` excludes `W19`.
- **Cap**: at most 50 distinct identifiers. More is a 422, as is an entry that
  is not 1 to 10 letters followed by 1 to 10 digits, `exclude` sent as
  `exclude[]=...`, or `exclude` named more than once
  (`exclude=W19&exclude=W21`): send one comma-separated value. A query that
  is not valid UTF-8 is a 400 before `exclude` is read.
- **Unknown identifiers are ignored.** Identifiers are matched on your own
  board only. One that names no task there changes nothing and is never an
  error, and a task on another board is never affected, so `exclude` cannot
  be used to learn whether a task exists.
- **The order does not change.** The first candidate in the usual order that
  is not excluded is returned. Excluding every candidate is the usual 404.
- **It is not a lock.** An excluded task stays claimable by anyone, and its
  dependents still wait for it to be completed. `POST /api/tasks/claim` does
  not read `exclude`, so claim the task `/next` offered by its identifier: a
  claim with no identifier picks from all candidates and can hand you the
  task you excluded.
- The MCP tool `stride_next_task` does not take `exclude`.

## Task Selection Logic

A task is a candidate only when **all** of these hold:

1. **Column**: It is in the column named Ready on your token's board
2. **Type**: It is a `work` or `defect` task. Goals are never offered
3. **Human Task**: Its `human_task` flag is `false`
4. **Status**: It is `open`, or it is `in_progress` and its claim has expired
5. **Archived**: It is not archived
6. **Capabilities**: Your token holds every entry in its `required_capabilities`. A task with no required capabilities matches every token, and a token with no capabilities is not filtered at all
7. **Dependencies**: Every task in its `dependencies` array is completed
8. **Assignment**: It is unassigned, or assigned to the user who owns your token
9. **Exclude**: Its identifier is not named in `exclude`, when you send one

Candidates are then ordered:

1. **Priority**, highest first: `critical`, `high`, `medium`, `low`
2. **Position in the Ready column**, top first, for tasks of equal priority

The first candidate in that order whose `key_files` do not overlap a task in
progress in Doing or Review, or one saved there as Open or Blocked while an
agent's claim on it still runs, is returned. The same rules, with examples, are in
[How the next task is chosen](../AGENT-CAPABILITIES.md#how-the-next-task-is-chosen).

## Available Capabilities

Agent capabilities are configured in your API token. Common capabilities include:

- `code_generation` - Writing new code, implementing features
- `testing` - Writing and running tests
- `documentation` - Writing documentation
- `code_review` - Reviewing code and changes
- `devops` - CI/CD, Docker and deployment pipelines

A task's `required_capabilities` accepts only the 16 values listed in
[Standard Capabilities](../AGENT-CAPABILITIES.md#standard-capabilities).

## Notes

- This endpoint does NOT claim the task - it only shows what's available
- Use `POST /api/tasks/claim` to actually claim a task
- Without `response_view=slim`, the response includes ALL task fields (same as GET /api/tasks/:id)
- A Ready task whose `key_files` (files being modified) overlap a task in progress in Doing or Review is skipped. A task there that someone saved as Open or Blocked counts too while an agent's claim on it still runs. A goal never counts. A claim that names a task with `identifier` does not run this check
- Claims expire after 60 minutes without a heartbeat, or four hours after the agent began to [wait for its user](post_tasks_id_activity.md#how-long-the-claim-is-kept), if the task is not completed. An expired claim stays in Doing until it is unclaimed or moved back to Ready

## See Also

- [POST /api/tasks/claim](post_tasks_claim.md) - Claim a task to start working on it
