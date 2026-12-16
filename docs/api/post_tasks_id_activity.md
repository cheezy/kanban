# POST /api/tasks/:id/activity

Report activity on a task you hold the claim on. In this release a report carries **heartbeats only**: proof that the agent holding the claim is still working, so the apps and the `/agents` page do not show a working agent as Stuck on a long task. Send one about once a minute while you work.

An accepted heartbeat moves the task's last-signal time to the moment the server received it. Nothing else is stored: no event row, no change to the task's `updated_at`, no board update and no history entry. The claim's expiry is not extended.

## Authentication

Requires a valid API token in the Authorization header:

```bash
Authorization: Bearer <your_api_token>
```

The token's user needs owner or modify access to the board. Read-only members are refused.

## Request

**Method:** POST
**Endpoint:** `/api/tasks/:id/activity`
**Content-Type:** application/json

### URL Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `id` | string | Yes | Task ID (numeric) or task identifier (e.g., "W21"). |

### Request Body Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `claim_id` | integer | Yes | The `claim_id` the claim response returned ([POST /api/tasks/claim](post_tasks_claim.md)). It must name the task's latest claim. A missing or `null` value is answered `409 not_claim_holder`; a value that is not an integer (a string such as `"48213"` included) is a `422`. |
| `agent_name` | string | No | Your agent's name, at most 255 characters. It is checked for length and not stored, and it never decides who holds the claim, so a subagent may report with its own name. |
| `events` | array | Yes | 1 to 20 events. |
| `events[].step` | string | Yes | Must be `heartbeat`. Other steps are refused with `422` until step events are accepted. |
| `events[].state` | string | No | Must be absent or `null`: a heartbeat takes no state. |
| `events[].at` | string | No | Ignored. The server always uses its own receive time. |
| `client` | object | No | `plugin` and `version`, each a string of at most 40 characters. Checked and not stored. |

Unknown fields are ignored and not stored.

### Request Body Example

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [{"step": "heartbeat"}],
  "client": {"plugin": "stride", "version": "1.94.0"}
}
```

## Response

### Accepted (202)

```json
{
  "accepted": 1,
  "directive": null
}
```

`accepted` is the number of events accepted. `directive` is always `null` for now; it is where a later release will return instructions to the agent.

### Unauthorized (401)

The token is missing, invalid or revoked. Removing a member from the board, or changing them to read-only, revokes their tokens, so the claim holder's token answers `401` after that, not `403`.

### Forbidden (403)

The token's user no longer has owner or modify access to the board, or is a read-only member:

```json
{
  "error": "Not authorized — board write access (owner or modify) required",
  "documentation": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/README.md",
  "getting_started": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/GETTING-STARTED-WITH-AI.md"
}
```

This is checked before the task is looked up, so the response is the same whether the task exists and whatever state it is in.

### Not Found (404)

The task is not on the token's board:

```json
{
  "error": "Task not found"
}
```

### Conflict (409)

The report does not come from the current claim holder. Both codes tell the agent to stop reporting on the task.

`not_claim_holder`: the `claim_id` is missing, names an earlier claim of the task or another task's claim, or the claim is held by another user.

```json
{
  "error": "not_claim_holder",
  "message": "This token does not hold the task's current claim. Send the claim_id the claim returned."
}
```

`claim_released`: the claim named by `claim_id` has ended. The task was unclaimed, its claim was released, or it was finished and is no longer in Doing or Review.

```json
{
  "error": "claim_released",
  "message": "The claim has ended (unclaimed, released or finished). Stop reporting on this task."
}
```

### Unprocessable Entity (422)

A field is invalid. Every invalid field is listed under `errors`, keyed by its path:

```json
{
  "error": "invalid_event",
  "message": "The activity report has invalid fields.",
  "errors": {
    "events.0.step": ["must be heartbeat; step events are not accepted yet"],
    "client.plugin": ["must be a string of at most 40 characters"]
  }
}
```

String lengths are counted in Unicode code points, as the OpenAPI `maxLength` counts them, so a letter with a combining accent counts as two. A body that is a JSON array rather than an object is answered with the single error `"body": ["must be a JSON object"]`.

### Too Many Requests (429)

Each API token may send 120 reports a minute. Over the limit the response carries a `Retry-After` header with the number of seconds to wait:

```json
{
  "error": "rate_limited",
  "message": "Too many activity reports for this token. Retry after the number of seconds in the Retry-After header."
}
```

## Notes

- Only the claim holder may report: a token of the user who claimed the task, with write access to the board, on a task in Doing or Review, naming the task's latest claim. The agent name is never part of the check.
- Only `POST` is routed. `GET`, `PUT` and `DELETE` on this path answer `404`.
- A heartbeat does not extend the claim. A claim past its `claim_expires_at` is still held until it is unclaimed or released, so its heartbeats are still accepted.
- Any token of the claim holder's user is accepted, not only the token that made the claim.

## See Also

- [POST /api/tasks/claim](post_tasks_claim.md) — returns the `claim_id`
- [POST /api/tasks/:id/unclaim](post_tasks_id_unclaim.md)
