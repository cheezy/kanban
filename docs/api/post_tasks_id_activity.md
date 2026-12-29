# POST /api/tasks/:id/activity

Report activity on a task you hold the claim on. A report carries **heartbeats**, **workflow step events** and **hook outcomes**. A heartbeat is proof that the agent holding the claim is still working, so the apps and the `/agents` page do not show a working agent as Stuck on a long task: send one about once a minute while you work. A step event says that one of the workflow steps `claim`, `explorer`, `planner`, `implementation`, `reviewer`, `complete` or `review_gate` has `started`, `finished`, `failed` or was `skipped`, so the apps can show which step the agent is in. A hook outcome is a step event on one of the hook steps `before_doing`, `after_doing`, `before_review` or `after_review`: it says a hook run started, passed (`finished`), `failed` or timed out, and which attempt it was. A report can also say that the agent has stopped to wait for its user, and that the wait is over: see [Waiting for the user](#waiting-for-the-user).

An accepted report moves the task's last-signal time to the moment the server received it, and moves the claim's expiry (`claim_expires_at`) to 60 minutes after that moment, the same duration a claim starts with. While the agent waits for its user the claim lasts up to four hours instead: see [How long the claim is kept](#how-long-the-claim-is-kept). Otherwise a claim expires only after 60 minutes without a heartbeat; a claim whose holder never heartbeats expires 60 minutes after it was made, as before.

Each step event and hook outcome is stored as an activity event of the task, in the same write that extends the claim, so a report refused with a `409` stores nothing. Heartbeats are never stored. A wait for the user is kept on the task itself, not as an activity event. Nothing else changes: no change to the task's `updated_at`, no board update and no history entry. A report that stored a step event or hook outcome, or that started, changed or ended a wait, refreshes open `/agents` pages.

Every `reason` and `failed_command` is redacted before it is stored or shown: control characters and terminal escape codes are removed, anything shaped like a credential (a provider's key format, an `Authorization` header, a private key, the password of a URL, a `TOKEN=value` or `--password value` argument, `curl -u user:value`, `"password": "value"` in JSON and the like) becomes `[redacted: <kind>]`, and the text is cut to 200 characters. A redaction is recorded in the audit log with the task and the kind only, never the text. Redaction is a safety net, not permission: never put a secret in either field.

**Never send hook output.** A hook outcome carries the attempt, the result, the duration and the failing command only. There is no field for the hook's `stdout`, `stderr` or `output`; a key with any of those names is unknown, so it is ignored and never stored.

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
| `agent_name` | string | No | Your agent's name, at most 255 characters. Control, direction and invisible characters are removed from it, and a name with nothing left counts as none. It is stored with each step event for display, and it never decides who holds the claim, so a subagent may report with its own name. |
| `events` | array | Yes | 1 to 20 events, heartbeats, step events and waits for the user in any mix. `accepted` counts them all. |
| `events[].step` | string | Yes | `heartbeat`, `user_wait`, one of the steps `claim`, `explorer`, `planner`, `implementation`, `reviewer`, `complete` or `review_gate`, or one of the hook steps `before_doing`, `after_doing`, `before_review` or `after_review`. |
| `events[].state` | string | For a step | Required on a step event: `started`, `finished`, `failed` or `skipped`. Required on `user_wait` too, where only `started` and `finished` are allowed. Must be absent or `null` on a heartbeat. |
| `events[].kind` | string | To start a wait | `user_wait` only: what the agent waits for, `permission` or `question`. Required with `started`. It may be left out with `finished`, but an unknown kind is refused there too. Ignored on any other step. |
| `events[].at` | string | No | When the step event happened, as an ISO 8601 date-time with a time zone. Kept when it is within 5 minutes of the server's receive time, the 5 minutes included; otherwise the receive time is stored and the event is marked as clock skew. Without it the receive time is stored. Ignored on a heartbeat. |
| `events[].duration_ms` | integer | No | How long the step or hook run took, from 0 to 2147483647. |
| `events[].reason` | string | No | Why the step was skipped or failed, at most 200 characters. Stored after redaction. |
| `events[].reason_code` | string | No | One of `decision_matrix_skip`, `ran_inline`, `hook_body_empty`, `subsumed_by_task_spec`, `folded_into_prior_step`, `matrix_deviation` or `timed_out`. `timed_out` is allowed only on a hook step with state `failed`. Stored. |
| `events[].attempt` | integer | No | Hook steps only: which run of the hook this is for the current claim, from 1 to 2147483647. The first run is `1`; a hook run again after a fix is `2`, and so on. On any other step it is refused with `422`. |
| `events[].failed_command` | string | No | Hook steps with state `failed` only: the command that failed (or was running when the hook timed out), at most 200 characters. Stored after redaction. Refused with `422` on any other step or state. |
| `client` | object | No | `plugin` and `version`, each a string of at most 40 characters. Stored with each step event. |

Unknown fields are ignored and not stored, hook output included. A heartbeat ignores every field but `step` and `state`, and a `user_wait` ignores every field but `step`, `state` and `kind`.

### Hook outcomes

Report a hook run as two events on its hook step:

| When | Event |
|------|-------|
| The hook starts | `state: "started"` with its `attempt` |
| It passes | `state: "finished"` with its `attempt` and `duration_ms` |
| It fails | `state: "failed"` with its `attempt`, `duration_ms` and the `failed_command` |
| It times out | `state: "failed"` with `reason_code: "timed_out"`, its `attempt`, `duration_ms` and the command that was running as `failed_command` |

Count attempts per claim: a hook that fails, is fixed and runs again reports `attempt: 2`. Two reports for different attempts may arrive in either order; both are stored.

A hook that failed or timed out notifies the people who follow the agent, once per claim, hook and attempt, so sending the same report again does not notify them twice. A failure without an `attempt` counts as the first. At most 5 failed attempts of one hook notify in one claim, whatever numbers they carry: see [Limits for one claim](#limits-for-one-claim).

### Waiting for the user

An agent that has asked its user something can do nothing until the user answers. Report it, so that Stride can tell an agent that needs its user from one that is busy:

| When | Event |
|------|-------|
| The agent asks to be allowed to do something | `step: "user_wait"`, `state: "started"`, `kind: "permission"` |
| The agent asks a question | `step: "user_wait"`, `state: "started"`, `kind: "question"` |
| The user has answered | `step: "user_wait"`, `state: "finished"` |

The task keeps two things: the kind, and the time the server received the start. **Never send the text of the prompt, the command, the path or the name of the tool.** There is no field for any of them; a key that holds one is unknown, so it is ignored and never stored.

A task has one wait at a time:

- A second start keeps the first start time and takes the new kind. When several prompts are open at once, send the end only after the last one is answered.
- An end with no wait on is accepted and changes nothing.
- The events of one report are taken in order, so a start and then an end leave no wait.
- A wait is kept only while the task is in Doing. A report on a task in Review is accepted, and extends the claim, but stores no wait.

These end a wait: a `finished` report, completing the task, unclaiming it or releasing its claim, a new claim, and any move out of Doing. A heartbeat or a step event does not end it, so keep sending heartbeats while you wait. When the claim expires, the wait no longer counts.

While it is on, the `/agents` page shows the task as **Waiting for you** with the kind and the time of the wait. See [An agent that waits for you](../live-agent-view.md#an-agent-that-waits-for-you). Two minutes after the start, the people who follow the agent are notified if that wait is still on, once for each wait. They are told the kind, never what was asked.

#### How long the claim is kept

A task is not given to another agent while yours waits for an answer, for up to four hours:

| When | The claim expires (`claim_expires_at`) |
|------|-------|
| A wait starts | 4 hours after the server received the start |
| During the wait: a heartbeat, a step event, a hook outcome or a second start | Unchanged, still 4 hours after the first start |
| The wait ends and the claim is still held | 60 minutes after the end, even when that is earlier than before |
| Another wait starts later | 4 hours after that start |

After the four hours the claim runs out as any other does: the next report is answered `409 claim_expired`, and once the task is back in Ready it can be claimed. An agent that was closed while it waited therefore does not hold its task for good. An unclaim or a release during a wait frees the task at once.

While the wait is on, the agent is neither **Silent** nor **Stuck** in the apps, however long it reports nothing, and its followers get no notice that it went silent. A failed hook still shows.

`GET /api/tasks/:id` returns the claim's `claim_expires_at`.

Send a wait in a report of its own. A server that does not know `user_wait` yet refuses the whole report with `422`, along with any other event in it.

### Request Body Example

A heartbeat:

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [{"step": "heartbeat"}],
  "client": {"plugin": "stride", "version": "1.94.0"}
}
```

Step events:

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [
    {"step": "explorer", "state": "finished", "at": "2026-12-17T10:04:12Z", "duration_ms": 61000},
    {"step": "planner", "state": "skipped", "reason_code": "decision_matrix_skip"},
    {"step": "heartbeat"}
  ],
  "client": {"plugin": "stride", "version": "1.96.0"}
}
```

A hook outcome, a failed `after_doing` on its second attempt:

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [
    {"step": "after_doing", "state": "started", "attempt": 2},
    {"step": "after_doing", "state": "failed", "attempt": 2, "duration_ms": 48200, "failed_command": "mix credo --strict"}
  ],
  "client": {"plugin": "stride", "version": "1.96.0"}
}
```

The agent has asked its user for permission:

```json
{
  "claim_id": 48213,
  "agent_name": "Claude Opus 5.5",
  "events": [{"step": "user_wait", "state": "started", "kind": "permission"}]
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

`accepted` is the number of events accepted, heartbeats included. `directive` is always `null` for now; it is where a later release will return instructions to the agent.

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

The report does not come from the current claim holder, or the claim has expired. Every code tells the agent to stop reporting on the task. The checks run in the order listed, so once another agent has claimed the task an earlier `claim_id` gets `not_claim_holder`, never `claim_expired`.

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

`claim_expired`: the claim's `claim_expires_at` has passed: no heartbeat arrived for 60 minutes, or the agent waited for its user for four hours. The report changes nothing, and the claim is not extended. Stop work on the task; another agent may claim it. A heartbeat received within the expiry second itself is still accepted, since the task is not yet free to claim, unless it is written after that second has passed.

```json
{
  "error": "claim_expired",
  "message": "The claim has expired. Stop work on this task; another agent may claim it."
}
```

### Unprocessable Entity (422)

A field is invalid. Every invalid field is listed under `errors`, keyed by its path:

```json
{
  "error": "invalid_event",
  "message": "The activity report has invalid fields.",
  "errors": {
    "events.0.failed_command": ["is only allowed when state is failed"],
    "client.plugin": ["must be a string of at most 40 characters"]
  }
}
```

These are all refused here, and nothing in the report is stored:

- an unknown step, or a step event without a `state`;
- a `user_wait` whose `state` is not `started` or `finished`, one that starts without a `kind`, or a `kind` other than `permission` or `question` (`"must be one of permission, question"`);
- an `at` that is not an ISO 8601 date-time with a time zone;
- `attempt` or `failed_command` on a step that is not a hook step (`"is only allowed on a hook step"`);
- `attempt` that is not an integer from 1 to 2147483647;
- `failed_command` on a hook event whose state is not `failed` (`"is only allowed when state is failed"`), or longer than 200 characters;
- `reason_code: "timed_out"` on anything but a failed hook step;
- a null character (U+0000) in `client.plugin` or `client.version` (`"contains characters that are not allowed"`).

An over-long `failed_command` or `reason` is refused, never cut: cutting happens only after redaction, for a value that already fits. No error message repeats the value you sent.

String lengths are counted in Unicode code points, as the OpenAPI `maxLength` counts them, so a letter with a combining accent counts as two. A body that is a JSON array rather than an object is answered with the single error `"body": ["must be a JSON object"]`.

### Too Many Requests (429)

Each API token may send 120 reports a minute. Over the limit the response carries a `Retry-After` header with the number of seconds to wait:

```json
{
  "error": "rate_limited",
  "message": "Too many activity reports for this token. Retry after the number of seconds in the Retry-After header."
}
```

## Limits for one claim

Two limits hold for each claim. Stride counts them from what it has stored for the claim, never from the `attempt` or the `at` that is sent, and a new claim starts from zero.

- **2,000 stored events.** Step events and hook outcomes count. Of a report that crosses the limit, the first events that still fit are stored. Later ones are not stored, shown or notified.
- **5 failure notifications for each hook.** The first 5 different attempts of a hook that fail notify the agent's followers. Later failures are stored but notify nobody.

A report past a limit is not an error. It is answered `202` with the same body, `accepted` still counts every event in it, and it still extends the claim, so there is nothing to handle in the client.

## Notes

- Only the claim holder may report: a token of the user who claimed the task, with write access to the board, on a task in Doing or Review, naming the task's latest claim. The agent name is never part of the check.
- Only `POST` is routed. `GET`, `PUT` and `DELETE` on this path answer `404`.
- Step events, hook outcomes and waits for the user are write-only for agents: no endpoint returns them, or a stored `failed_command`, to an API token.
- Each accepted heartbeat extends the claim to 60 minutes after it was received, in Doing and in Review, except during a wait for the user, when the claim ends [four hours after the wait started](#how-long-the-claim-is-kept). A heartbeat after the claim has expired gets `409 claim_expired` and extends nothing, and so does one received in the claim's last second but written after it. A task a review sends back to Doing gets a fresh 60 minutes from the return, so a review longer than the claim's hour never leaves the holder's heartbeats refused.
- Only this endpoint answers `claim_expired`. [Completing the task](patch_tasks_id_complete.md#naming-your-claim) checks the claim, its expiry included, only when the completion names it with `claim_id`, and then answers `409 not_claim_holder` for every cause.
- Any token of the claim holder's user is accepted, not only the token that made the claim.

## See Also

- [POST /api/tasks/claim](post_tasks_claim.md) — returns the `claim_id`
- [POST /api/tasks/:id/unclaim](post_tasks_id_unclaim.md)
