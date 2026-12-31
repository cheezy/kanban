# GET /api/me/tasks/:id, POST /api/me/tasks/:id/comments, POST /api/me/tasks/:id/move_to_backlog and POST /api/me/tasks

The Stride mobile app's task actions
([design](../plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md), §6.1, §6.11, §7.10):
reading one task, replying on a released card, moving a released or expired
card back to Backlog, and capturing a new task into a board's Backlog.
[Attaching a photo to a task](me_task_attachments.md) has a page of its own.

This is not an agent endpoint. Agents keep using the routes in the
[API reference](README.md) with their API token.

## Authentication

A device access token, sent as `Authorization: Bearer <token>`, exactly as for
[GET /api/me](get_me.md#authentication), with the same
[`X-Stride-App` header](get_me.md#the-version-header). An agent API token is
refused with `401`.

Every response here, success or error, is `cache-control: private, no-store`
([caching](README.md#caching-of-the-person-api)).

## Plans

All four routes are plan-gated with the `mobile_app` feature. While paid
plans are enforced, a person whose plan does not include the Stride app gets
the [`plan_required` body](me_reviews.md#plans). The board's plan is checked
too, and only once the person is known to see the task or the board, so a
`403` never reveals either.

## Access

A task is found as the web finds its board: the person must hold access to
the task's board. A task on a board they hold no access to, or on a public
board they are not a member of, answers `404`, as an id that names no task
does. Both answers have the same body and run the same single lookup, scoped
to the person's boards, so neither the answer nor the time it takes tells
the two apart. This holds on every `/api/me/tasks/:id` route.

- Any member of the board, read-only included, may read a task and comment on
  it, as on the web.
- A move to Backlog and a capture need `owner` or `modify` access
  (`403 Forbidden` otherwise).

## Validation messages

A `422` with an `errors` object is answered in the device's language: its
`locale`, as registered with [the device](me_devices.md), resolved to one of
the locales Stride is translated into, else English. Match on the field and
on `error` codes, never on the message text.

## GET /api/me/tasks/:id

`200 OK` with the task, read-only, its last 20 comments and its attachments,
both oldest first:

```json
{
  "data": {
    "id": 4812,
    "identifier": "W2701",
    "title": "Add the member table",
    "type": "work",
    "priority": "high",
    "status": "open",
    "needs_review": false,
    "board_id": 55,
    "column": {"id": 127, "name": "Ready"},
    "description": "List the organization's members with their roles.",
    "acceptance_criteria": "The table lists every member\nEach row shows the role",
    "key_files": [
      {"file_path": "lib/kanban_web/live/org_live/members.ex", "note": "New table", "position": 0}
    ],
    "security_considerations": ["Only organization admins see email addresses"],
    "created_via": null,
    "archived_at": null,
    "comments": [
      {
        "id": 9120,
        "task_id": 4812,
        "content": "Released because the migration needs a decision: keep the old column?",
        "author_name": "Sam Rivera",
        "author_agent_name": null,
        "mentioned_user_ids": [],
        "edited_at": null,
        "inserted_at": "2026-11-20T09:14:02Z",
        "updated_at": "2026-11-20T09:14:02Z"
      }
    ],
    "has_more_comments": false,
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
  }
}
```

- `acceptance_criteria` holds one criterion per line.
- A comment has the shape the agent API's
  [comments](get_tasks_id_comments.md) give it.
- `has_more_comments` is `true` when the task has comments older than the 20
  returned.
- `created_via` is `"mobile"` for a task captured in the app, `"import"` for
  a task a Jira import wrote, else `null`.
- An archived task is returned with `archived_at` set.
- `attachments` lists every file on the task and on its comments, `[]` when
  there are none. `comment_id` names the comment a file is on.
  `uploaded_by_name` is who added it, `null` once their account is deleted
  ([the keys](me_task_attachments.md#response)). The list never holds a file's
  bytes: [download them](me_task_attachments.md#downloading-a-file) by `id`.
- `attachments` is also `[]` while paid plans are enforced and the board's plan
  has no attachments, as in the agents' task answer.

## POST /api/me/tasks/:id/comments

Adds a comment through the web's comment path, so it is stored, mentioned and
notified exactly as a comment written on the web.

```json
{"content": "Keep the old column for now; drop it next release."}
```

- `content` is required: 1 to 10,000 characters. Any other key is ignored.
- The text is never put in a push notification: a mention's push names the
  task, not the comment.

`201 Created` with the comment, in the shape `GET /api/me/tasks/:id` gives
it, under `data`.

A reply on a released task or a failed goal is the person's first action on
that decision, unless someone already acted on it, and emits
`[:kanban, :decision, :acted_on]` with `action: :reply`, as does a move to
Backlog of a released task or an expired claim, with `action: :move`; `via`
is the device's platform
([telemetry guide](../telemetry.md#decision-events)).

### Check order

1. the person's plan (`403 plan_required`);
2. the task: one on a board the person holds access to (`404`, also for a
   task deleted in the meantime);
3. the board's plan (`403 plan_required`);
4. the content (`422` with `errors.content`).

## POST /api/me/tasks/:id/move_to_backlog

The **Move to Backlog** of a released or expired card. An agent's release
leaves the task open in Ready. Nothing releases an expired claim: the task
stays `in_progress` in Doing with its `claim_expires_at` in the past. This
moves either to the end of the board's Backlog. The body is not read.

`200 OK`, with the task's card as the [Boards tab](me_boards.md) shows it:

```json
{
  "data": {
    "moved": true,
    "task": {
      "id": 4812,
      "identifier": "W2701",
      "title": "Add the member table",
      "type": "work",
      "priority": "high",
      "status": "open",
      "needs_review": false,
      "position": 4,
      "parent_id": null,
      "label": null,
      "criteria_count": 2,
      "key_files_count": 1,
      "security_considerations_count": 1
    }
  }
}
```

### Move rules

The move goes through the move path a drag on the web uses, so the position,
the status, the move history and the parent goal's placement are written as
the web writes them.

- Only a work or defect task moves, from a column named Ready, or from a
  column named Doing when it is `in_progress` and its claim has expired. A
  goal, a task in any other column, or a task in Doing whose claim is still
  live is refused with `not_movable`, so a task an agent claimed, or renewed
  its claim on, in the meantime stays in Doing.
- Moving an expired claim also clears it, as a release does:
  `claimed_at`, `claim_expires_at` and `assigned_to_id` become `null`, so
  once the task is back in Ready any agent may claim it.
- A task already in Backlog is left where it is and answered with
  `moved: false`, so a retry never moves a task twice.
- Backlog's WIP limit must hold the task.
- It runs with every column of the board locked and the task read
  `FOR UPDATE`, so a task archived, moved or deleted since the app read it is
  seen as it is now.

Once the move commits, it is broadcast to the board as a move on the web is,
and emits the same `[:kanban, :task, :moved]` event. Nothing is broadcast for
a refusal or for a task already in Backlog.

### Check order

1. the person's plan (`403 plan_required`);
2. the task: one on a board the person holds access to (`404`);
3. write access, `owner` or `modify` (`403 Forbidden`);
4. the board's plan (`403 plan_required`);
5. the board's Backlog column (`422 no_backlog_column`);
6. the task is still live on this board (`404`, so an archived task is
   refused);
7. it is a work or defect task in Ready or Backlog, or one in Doing whose
   claim has expired (`422 not_movable`);
8. Backlog's WIP limit (`422 wip_limit_reached`).

## POST /api/me/tasks

Captures a task into a board's Backlog: the app's **New task** form.

```json
{
  "board_id": 55,
  "type": "defect",
  "title": "Sync button does nothing offline",
  "description": "Tapping Sync with no connection shows no message."
}
```

- `board_id`, `type` and `title` are required; `description` is optional.
- `type` is `work` or `defect`. A goal is refused with
  `{"errors": {"type": ["is invalid"]}}`.
- `title` is at most 255 characters.
- Any other key is ignored: a `parent_id`, `identifier`, `status`,
  `column_id`, `assigned_to_id` or `created_via` never reaches the task.

The task is created through the web's create path, at the end of Backlog,
with its own identifier, a history row and a board broadcast, and is stored
with `created_via: "mobile"` and the person as its creator. There is no draft
flag: it is an ordinary Backlog task, and whoever moves it to Ready decides
when it is ready.

`201 Created` with the task in the shape `GET /api/me/tasks/:id` gives it,
with no comments. A photo is sent afterwards, to the new task's
[attachments](me_task_attachments.md).

### Retrying a capture safely: Idempotency-Key

The capture takes an optional `Idempotency-Key` header. A phone that sends a
task and loses the answer cannot know whether the task was made; without a key
its retry makes a second one.

```http
Idempotency-Key: 4f8e2a6c-1b3d-4e5f-8a7b-9c0d1e2f3a4b
```

- Pick a new key, such as a UUID, for each task, and send the same key again,
  with the same body, when retrying that request.
- A retry with the same key and the same `board_id`, `type`, `title` and
  `description` from the same device within **24 hours** is answered with
  `201` and the task the first request made. No other task is made. Keys of
  the body that are ignored are not compared.
- The task is read again for that answer, so it comes as it is now, with its
  last 20 comments. A task that was deleted, or that the person can no longer
  read, answers `404`, and a plan that no longer includes the app `403`.
- The same key sent with another board, type, title or description is refused
  with `409 idempotency_key_reused` and makes no task. This differs from
  [the review decisions](me_review_request_changes.md#retrying-safely-idempotency-key),
  where a changed request runs anew and the review itself, decided already,
  refuses it.
- Two requests with one key sent at the same time make one task, and both
  answer with it.
- Only a created task is stored. A refused capture stores nothing, so the
  corrected task can be sent with the same key.
- The same key from another device is a different key, also when both devices
  belong to one person.
- After 24 hours the key makes a new task. The window is at least 24 hours: it
  is rounded up to the next whole second.
- Without the header every request makes a task, as it always did.
- An empty, malformed or repeated header is refused with
  `400 {"error": "Bad Request", "message": "Idempotency-Key must be sent at most once, as 1 to 255 visible ASCII characters, such as a UUID."}`.

Stride stores only SHA-256 hashes of the key and of the request, with the
task's id. The key itself, and the task's title and text, are never stored
with them or logged.

### Check order

1. the person's plan (`403 plan_required`);
2. the body (`422` with `errors.board_id`, `errors.type` or `errors.title`);
3. the `Idempotency-Key` header, when it is sent (`400`);
4. an earlier capture with the same key: its task (`201`), `404` or `403` when
   the person can no longer read that task, or `409 idempotency_key_reused`
   for another body;
5. the board: one the person holds access to (`404`);
6. write access, `owner` or `modify` (`403 Forbidden`);
7. the board's plan (`403 plan_required`);
8. the board's Backlog column (`422 no_backlog_column`);
9. Backlog's WIP limit (`422 wip_limit_reached`);
10. the task's own fields (`422`, for example a title over 255 characters).

## Errors

- `400 {"error": "Bad Request", "message": "..."}` for a capture with an
  unacceptable `Idempotency-Key`.
- `401 {"error": "Missing or invalid Authorization header"}` when no
  `Authorization: Bearer` header is sent.
- `401 {"error": "Invalid access token"}` for an unknown, expired or revoked
  device token, for an agent API token, and for a device revoked while the
  request was in flight.
- `403` with the [`plan_required` body](me_reviews.md#plans).
- `403 {"error": "Forbidden", "message": "This needs write access to the board."}`
  for a move or a capture by a person who can only read the board.
- `404 {"error": "Not Found"}` for a task or board the person holds no access
  to, an id that is not a positive integer, or a task deleted, or for a move
  archived, in the meantime.
- `409 {"error": "conflict", "message": "A task was moved by someone else at the same time. Try again."}`
  when a concurrent move kept changing the task in the middle of a move.
- `409 {"error": "idempotency_key_reused", "message": "This Idempotency-Key was already used for another task. Send a new key."}`
  for a capture whose key was first sent with another task.
- `422 {"errors": {field: [message]}}` for an invalid body, in the device's
  language: for example `{"errors": {"content": ["can't be blank"]}}`.
- `422 {"error": "not_movable", "message": "..."}`,
  `422 {"error": "no_backlog_column", "message": "..."}`,
  `422 {"error": "wip_limit_reached", "message": "..."}` and
  `422 {"error": "move_failed", "message": "..."}`.
