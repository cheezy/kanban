# POST /api/agent_sessions/signal

Tell Stride that an agent session is still working between tasks. After a task is completed, a session may still run the `after_review` or `after_goal` hook, or a retro, while it holds no claim. A heartbeat ([POST /api/tasks/:id/activity](post_tasks_id_activity.md)) needs a claim, so without this signal the session shows as Idle on the `/agents` page and in the apps. Send one about once a minute while the session works between tasks.

A signal names its session by a `session_key`, the SHA-256 hash of the session's id. Stride keeps one row per token and key, records when the last signal arrived, and shows the session as working between tasks. A signal for a key the token already holds updates that row. The rows of a token end when it claims a task, and when the token is revoked or deleted, and a row with no signal past the Silent threshold is removed. A review, or a move on the board, that sends a task from Review back to Doing ends the rows of the agent that holds its claim, those of its parent and other subagents included. While an agent holds a live claim on a task in Doing, its signals are answered `202` but record nothing, and end the session they name: it is working, not between tasks. Nothing about a task is changed.

## Authentication

Requires a valid board API token in the Authorization header:

```bash
Authorization: Bearer <your_api_token>
```

The token's user needs owner or modify access to the board. Read-only members are refused. A workspace token is refused, because it has no board of its own to show the session on.

The live view is on every plan, so no plan feature is needed.

## Request

**Method:** POST
**Endpoint:** `/api/agent_sessions/signal`
**Content-Type:** application/json

### Request Body Parameters

| Parameter | Type | Required | Description |
|-----------|------|----------|-------------|
| `session_key` | string | Yes | The SHA-256 hash of your session's id: exactly 64 lowercase hexadecimal characters. Hash the id on the client; a raw session id is refused with `422`, so it is never stored. |
| `agent_name` | string | No | Your agent's name, at most 255 characters, shown on the session. Control, direction and invisible characters are removed from it, and a name with nothing left counts as none. A token with an agent model shows that model instead, the same rule a claim uses. |
| `activity` | string | No | What the session is doing: `after_review` or `after_goal`. Leave it out for anything else, such as a retro. |
| `client` | object | No | `plugin` and `version`, each a string of at most 40 characters without a null character (U+0000). |

Unknown fields, such as `claim_id` or `session_id`, are ignored and not stored.

### Request Body Example

```json
{
  "session_key": "3f8a0c4e5b1d2a7f9e6c8b0a1d3e5f7a9c2b4d6e8f0a1b3c5d7e9f1a2b4c6d8e",
  "agent_name": "Claude Opus 5.5",
  "activity": "after_goal",
  "client": {"plugin": "stride", "version": "1.95.0"}
}
```

## Response

### Accepted (202)

```json
{
  "directive": null
}
```

`directive` is always `null` for now; it is where a later release will return instructions to the agent. The response never repeats a field of the request.

### Unauthorized (401)

The token is missing, invalid or revoked. Removing a member from the board, or changing them to read-only, revokes their tokens, so their token answers `401` after that, not `403`.

### Forbidden (403)

The token's user does not have owner or modify access to the board, or is a read-only member:

```json
{
  "error": "Not authorized — board write access (owner or modify) required",
  "documentation": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/api/README.md",
  "getting_started": "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/docs/GETTING-STARTED-WITH-AI.md"
}
```

This is checked before the body, so nothing is written.

The token is a workspace token, which has no board of its own:

```json
{
  "error": "board_token_required",
  "message": "Session signals need a board token; a workspace token has no board of its own."
}
```

### Unprocessable Entity (422)

A field is invalid. Every invalid field is listed under `errors`, keyed by its path, and no message repeats the value sent:

```json
{
  "error": "invalid_signal",
  "message": "The session signal has invalid fields.",
  "errors": {
    "session_key": ["must be 64 lowercase hexadecimal characters"],
    "activity": ["must be one of: after_review, after_goal"]
  }
}
```

A missing `session_key` is `"can't be blank"`. String lengths are counted in Unicode code points, as the OpenAPI `maxLength` counts them. A body that is a JSON array rather than an object is answered with the single error `"body": ["must be a JSON object"]`.

### Too Many Requests (429)

Each API token may send 60 signals a minute. This limit is separate from the activity report's, so heartbeats and signals never use up each other's. Over the limit the response carries a `Retry-After` header with the number of seconds to wait:

```json
{
  "error": "rate_limited",
  "message": "Too many session signals for this token. Retry after the number of seconds in the Retry-After header."
}
```

A token may hold at most 20 live sessions. A signal with a new key past that is refused, and nothing is written. It has no `Retry-After`: a key frees up when its session claims a task or stops signalling. A key the token already holds still signals.

```json
{
  "error": "too_many_sessions",
  "message": "This token already has 20 live sessions. A session ends when it claims a task or stops signalling."
}
```

## Notes

- A signal holds no claim, so this endpoint never answers `not_claim_holder`, `claim_released` or `claim_expired`.
- Only `POST` is routed. `GET`, `PUT` and `DELETE` on this path answer `404`.
- The token, board and owner of a session always come from the authenticated token, never from the body, so one token can never create or update another token's sessions.
- A claim ends every session of the claiming token. A session still between tasks signals again within a minute.
- A signal sent while the same agent holds a live claim on a task in Doing on the token's board is ignored: `202`, nothing recorded. If the token already has a session with that `session_key`, it ends. The same agent is the token's user under the same agent name, where a subagent and its parent count as one: a task claimed as `Claude Opus 5.6 (stride:task-runner)` also silences signals from `Claude Opus 5.6`, and the other way round. A task waiting in Review does not count, so a session waiting on its review still shows as between tasks.

## See Also

- [POST /api/tasks/:id/activity](post_tasks_id_activity.md) — the heartbeat a claim holder sends
- [POST /api/tasks/claim](post_tasks_claim.md)
