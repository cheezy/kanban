# POST /api/me/tasks/:id/attachments

Attaches one photo to a task from the Stride app: a screenshot of a bug, or a
photo of a whiteboard, on a task the person just captured. The photo is stored
as an upload on the web is, and shows on the task's web page at once. A goal
takes a photo too, and it shows on the goal's page.

The app fetches the bytes of any of the task's files with
[GET /api/me/tasks/:id/attachments/:attachment_id](#downloading-a-file).

This is not an agent endpoint. Agents download a task's files with
[GET /api/tasks/:id/attachments/:attachment_id](get_tasks_id_attachments_attachment_id.md),
and no agent route uploads one.

## Authentication

A device access token, sent as `Authorization: Bearer <token>`, exactly as for
[GET /api/me](get_me.md#authentication), with the same
[`X-Stride-App` header](get_me.md#the-version-header). An agent API token is
refused with `401`.

Every response here, success or error, is `cache-control: private, no-store`
([caching](README.md#caching-of-the-person-api)).

## Request

The body is `multipart/form-data` with exactly one file, in a part named
`file`:

```bash
curl -X POST "$STRIDE_API_URL/api/me/tasks/4830/attachments" \
  -H "Authorization: Bearer $DEVICE_ACCESS_TOKEN" \
  -H "Idempotency-Key: 4f8e2a6c-1b3d-4e5f-8a7b-9c0d1e2f3a4b" \
  -F "file=@sync-button.jpg"
```

- One file per call. To attach several photos, send one call for each.
- The part needs a file name. Any other field in the body is ignored, and a
  body can have at most 10 parts.
- There is no base64 or JSON form of this upload.

### Which photos

- PNG, JPEG, GIF and WebP. The type is read from the file's contents, never
  from its name or the type the app declares. The other types
  [the web accepts](../attachments.md#which-files-can-be-attached), such as
  PDF and text, are refused here.
- A name whose extension says another type than the contents, such as a JPEG
  named `photo.png`, is refused, as on the web. A name with no extension is
  kept.
- The photo is stored exactly as it was sent. Stride does not resize it or
  remove its metadata, so the app removes the location from a photo before it
  sends it.

### How large

This route takes a file of up to the attachment limit
([`ATTACHMENTS_MAX_FILE_MB`](../attachments.md#limits), 25 MiB or 26,214,400
bytes by default). The limit counts the file alone, so a file of exactly that
size fits. Everything else in the body, its headers and other fields, may be up
to 64,000 bytes.

No other route takes more than before: the
[8 MB limit](README.md#400-for-a-malformed-query-string-or-body) of the rest of
the API is unchanged.

## Response

`201 Created` with the attachment:

```json
{
  "data": {
    "id": 731,
    "filename": "sync-button.jpg",
    "content_type": "image/jpeg",
    "byte_size": 2481133,
    "sha256": "3f0a9b6c1d2e4f5a6b7c8d9e0f1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c",
    "comment_id": null,
    "uploaded_at": "2026-12-30T14:05:09Z",
    "uploaded_by_name": "Sam Rivera"
  }
}
```

- `content_type` is the type of the contents.
- `filename` is the name the file was sent with, without any directory part.
- `sha256` is the digest of the stored bytes, so the app can check that the
  photo arrived whole.
- `comment_id` is always `null` here: the photo belongs to the task itself.
- `uploaded_by_name` is the name of the person who added the file, or their
  email address when they have set no name. It is `null` when that account was
  deleted, and for a file a Jira import brought in with no person. Version 1.0
  of the apps does not know the key, so the contract leaves it optional.

## Who may upload

The rules are the web's
([who can do what](../attachments.md#using-attachments)). The person needs
`owner` or `modify` access to the task's board. A completed or an archived task
takes a photo. The rights are checked before the file is read, before it is
stored, and once more as the attachment is recorded, so a person who loses access
while the photo is on its way stores nothing. The same holds for a device signed
out, or an account disabled, in the meantime: the answer is `401`.

While paid plans are enforced, the route needs both the `mobile_app` feature
([the plan refusal](me_reviews.md#plans)) and, on the task's board, the
`attachments` feature.

## Retrying safely: Idempotency-Key

The upload takes an optional `Idempotency-Key` header, as
[a captured task](me_tasks.md#retrying-a-capture-safely-idempotency-key) does.
A phone that sends a photo and loses the answer cannot know whether it was
stored; without a key its retry stores a second one.

- Pick a new key, such as a UUID, for each photo, and send the same key again
  when retrying that upload.
- A retry with the same key and the same file, for the same task from the same
  device within **24 hours**, is answered with `201` and the attachment the
  first request stored. No other is stored. The file is told by its contents;
  its name is not compared.
- The same key sent with another file or for another task is refused with
  `409 idempotency_key_reused`.
- A retry after the photo was deleted answers `404` and does not store it
  again. A person who has lost access, or a plan that no longer includes the
  app, gets the `404` or `403` a first upload would.
- Two requests with one key sent at the same time store one file, and both
  answer with it.
- Only a stored photo is remembered. After a refusal the same key can be sent
  again, with the same or another file.
- The same key from another device is a different key.
- Without the header every request stores a file.

Stride stores only SHA-256 hashes of the key and of the request, with the
attachment's id. The key itself and the file's name are never stored with them
or logged.

## Rate limit

A device can send 20 uploads a minute, refused ones included. Past that the
answer is
`429 {"error": "rate_limited", "message": "Too many requests. Try again later."}`,
with the seconds to wait in `retry-after`.

## Check order

Before the file is read:

1. the device's rate limit (`429`);
2. the person's plan (`403 plan_required`, `feature` `mobile_app`);
3. the task: one on a board the person holds access to (`404`);
4. the board's plan for attachments (`403 plan_required`, `feature`
   `attachments`);
5. write access, `owner` or `modify` (`403 Forbidden`);
6. the board's plan for the app (`403 plan_required`, `feature` `mobile_app`);
7. the `Idempotency-Key` header, when it is sent (`400`).

Then:

8. the body (`400`, `413`, `415`, or `422` for no file, or more than one);
9. an earlier upload with the same key: its attachment (`201`), `404` when that
   is gone, or `409 idempotency_key_reused` for another file or task;
10. the person's rights again, then the file: its size, type, name, the files
    the task holds and the storage quota (`422`);
11. as the attachment is recorded, the device's sign-in (`401`) and the person's
    rights once more.

Because the answer to the first seven does not need the file, an app may send
`Expect: 100-continue` and skip sending a photo that is refused. After such a
refusal the server closes the connection.

## Errors

`message` is a sentence the app can show as it is, in the device's language: its
`locale`, as registered with [the device](me_devices.md). Match on `error`, never
on the message text. A refused upload stores nothing and uses no quota.

| Status | `error` | When |
|---|---|---|
| `400` | `upload_incomplete` | The body ended before the file was complete, arrived too slowly, is not well-formed multipart, or has more than 10 parts |
| `400` | `Bad Request` | The `Idempotency-Key` is empty, malformed or sent twice |
| `401` | | No token, or an unknown, expired or revoked one, or an agent API token; also a device revoked, or an account disabled, while the photo was on its way |
| `403` | `Forbidden` | The person can only read the board |
| `403` | `plan_required` | The plan does not include the app or, with `feature` `attachments`, attachments |
| `404` | `Not Found` | No such task on a board the person can access, also when it was deleted |
| `409` | `idempotency_key_reused` | The key was sent before with another file or for another task |
| `413` | `too_large` | The file is over the limit, or the rest of the body is over 64,000 bytes |
| `415` | `unsupported_media_type` | The body is not `multipart/form-data`, or names no boundary |
| `422` | `file_missing` | There is no file in a part named `file` |
| `422` | `one_file_only` | There is more than one file |
| `422` | `empty` | The file has no bytes |
| `422` | `type_not_allowed` | The contents are not a PNG, JPEG, GIF or WebP |
| `422` | `type_mismatch` | The name's extension says another type than the contents |
| `422` | `too_many_files` | The task holds as many files as it can, 20 by default |
| `422` | `quota_exceeded` | The Organization's storage has no room for the file |
| `422` | `invalid_file` | The file's name cannot be kept |
| `429` | `rate_limited` | The device sent more than 20 uploads in a minute |
| `503` | `unreadable`, `storage_unavailable` | The server could not read or store the file; try again |

For example, a photo that is too large:

```json
{
  "error": "too_large",
  "message": "This file is larger than the 25 MB limit."
}
```

The errors every `/api/me` route can return are in
[the person API](me.md#errors-every-route-can-return).

## Downloading a file

`GET /api/me/tasks/:id/attachments/:attachment_id` answers the bytes of one of
the task's files: a photo, any other type the web takes, or a file on one of the
task's comments. The ids, the size and the digest are in the `attachments` of
[the task](me_tasks.md#get-apimetasksid) and of
[the review](me_reviews.md#the-response).

```bash
curl "$STRIDE_API_URL/api/me/tasks/4830/attachments/731" \
  -H "Authorization: Bearer $DEVICE_ACCESS_TOKEN" \
  -o sync-button.jpg
```

`200 OK` with the bytes as the body, always the whole file, and the headers
[the agents' download](get_tasks_id_attachments_attachment_id.md) sends:

| Header | Value |
|---|---|
| `content-type` | The stored type when it is on the attachments allow-list (`application/json` as `application/json; charset=utf-8`), otherwise `application/octet-stream` |
| `content-length` | The file's recorded size in bytes |
| `content-disposition` | Always `attachment`, with the file's name: a plain ASCII `filename` and the full name, percent-encoded, in `filename*`. A quote or a line break in a name cannot end or split the header |
| `x-content-type-options` | `nosniff` |
| `content-security-policy` | `default-src 'none'; frame-ancestors 'none'; sandbox` |
| `cache-control` | `private, no-store` |
| `cross-origin-resource-policy` | `same-origin` |

- Any `Accept` header is served. A refusal is JSON whatever the header says.
- Check the size against `byte_size` and the SHA-256 digest against `sha256`,
  and discard a file that does not match. A transfer that fails on the way ends
  early, never as a complete response.
- A `HEAD` request gets the same status and headers with no body.
- The file's name and contents are written by a board member: treat both as
  untrusted.

### Who may download

Any member of the task's board, read-only included, as on the web. The file is
looked up by its own id, its task and the person's boards in one read. So a file
of another task, on a board the person cannot read, or deleted since the list
was read, answers the same `404` as an id that names no file.

While paid plans are enforced, the board needs the `mobile_app` and the
`attachments` features. On a board without `attachments` the lists are empty and
a download is refused with `"feature": "attachments"`; the files are kept.

A device can make 60 downloads a minute, refused ones and `HEAD` requests
included.

### Download check order

1. the device's rate limit (`429`);
2. the person's plan (`403 plan_required`, `feature` `mobile_app`);
3. the task: one on a board the person holds access to (`404`);
4. the board's plan for the app (`403 plan_required`, `feature` `mobile_app`);
5. the board's plan for attachments (`403 plan_required`, `feature`
   `attachments`);
6. the file: one of this task's (`404`);
7. the stored bytes (`404` when they are gone, `503` when storage fails);
8. the device's sign-in, once more before the first byte (`401`).

### Download errors

| Status | `error` | When |
|---|---|---|
| `401` | | No token, or an unknown, expired or revoked one, or an agent API token; also a device revoked, or an account disabled, while the file was opened |
| `403` | `plan_required` | The plan does not include the app or, with `feature` `attachments`, attachments |
| `404` | `Not Found` | No such task or file for this person, or its stored bytes are gone |
| `429` | `rate_limited` | The device made more than 60 downloads in a minute; `retry-after` holds the seconds to wait |
| `503` | `storage_unavailable` | The server could not read the file; try again. `message` is in the device's language |
