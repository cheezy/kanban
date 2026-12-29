# Workspace Export

An org-admin can download a workspace of their Organization as a zip archive,
as a backup or to move the workspace to another Stride instance. This page
covers what the archive holds, how to request and download it, and how a
self-hosted instance imports it.

## Who can export

- Only an org-admin of the workspace's Organization sees the Export section
  and can request or download an export. Members and guests cannot.
- Only Organization workspaces can be exported. A personal workspace has no
  export.

## Requesting an export

1. Open the workspace settings at `/workspace/settings` and choose the
   **Export** section.
2. Click **Request export**. Stride builds the archive in the background, so
   you can leave the page while it runs.
3. **Recent exports** lists the latest exports, newest first, with who
   requested each one and when it expires. When an export is ready, its
   **Download** link appears there.

Only one export of a workspace runs at a time. Requesting another while one is
pending or running is refused until it finishes.

## What the archive holds

The archive is a zip of JSON files: a `manifest.json` and one file for each
kind of record. It holds the workspace's boards and what is on them:

- boards, columns and labels
- tasks, comments and task history
- task attachments: their details in `attachments.json` and each file's bytes
  as its own `attachments/<id>` entry
- board and workspace memberships, including guests

Users appear only by id, email and name, and only when something in the
archive refers to them.

A task's row holds its `created_via`: `"mobile"` for a task captured in the
Stride app (see [the app's task actions](api/me_tasks.md)), `"import"` for a
task a Jira import wrote, and `null` for any other task. An import keeps it.
An archive written before `created_via` was exported has no such key, and its
tasks import with none. Adding the field did not change the archive's
`format_version`, so an older Stride instance still imports a new archive
and leaves the field out.

A task's row never holds its diff (`changed_files`), even for a task still
waiting in Review: a diff exists only for that review, and an archive leaves
the company. Archives written before this change may still carry it; an
import drops it, so every imported task starts with no diff. Dropping the
field did not change the archive's `format_version`, since a row without it
imports exactly as a task with no diff.

A goal's row holds the results of its `after_goal` hook without the hook's
output. Each attempt keeps its exit code, its duration and the time of the
report, or who closed the goal and when. The output is left out because a hook
can print anything, a secret or an internal path included, no page of Stride
shows it, and an archive leaves the company. Archives written before this
change may still carry it; an import drops it. The `format_version` did not
change.

An attachment's row in `attachments.json` holds its id, task, comment,
uploader, file name, content type, size, sha256 and upload time. It never
holds where the file is stored: an import stores every file again under a
key of its own. See [attachments](attachments.md) for the files themselves.

Attachments make an archive about as large as the files attached to the
workspace's tasks, because most attachments (images, PDFs) are compressed
already and barely shrink in the zip. A workspace with gigabytes of
attachments gives a download of gigabytes.

One lost file does not stop the rest of the workspace from being exported.
A file that is missing from storage when the export runs (deleted after the
export started, or lost), or that no longer matches its size and sha256, is
left out together with its `attachments.json` row. The manifest counts only
the attachments the archive holds, and lists each one left out under
`skipped_attachments`, by id, with the reason `missing` or `changed`:

```json
"skipped_attachments": [{"id": 412, "reason": "missing"}]
```

An export that left nothing out has no `skipped_attachments` key. A storage
outage while the files are copied still fails the export, as
`storage_unavailable`, so a retry can get every file.

The archive never contains anything that signs anyone in: no password or token
hashes, no session or invitation tokens, no API tokens and no webhook secrets.
It also leaves out the Organization itself, webhook endpoints, notifications,
workspace invitations, metrics, audit events and earlier exports.

## A legal hold's export

An org-admin can export the data a legal hold covers with **Export held data**
on the hold's page under `/org/legal-holds`. It starts one export per
workspace the hold covers: every board of the workspace for an Organization
or workspace hold, and only the held board for a board hold. A released hold
can still be exported. Each runs in its own slot beside the workspace's
ordinary export, so neither blocks the other, but a second request for the
same hold is refused while any of its exports is still pending or running.
The hold's exports are listed and downloaded on the hold's page, not on the
workspace's settings page, and each request records one
`legal_hold_export_requested` audit event.

A hold's archive is `format_version` 3. It holds the same files as an
ordinary archive, limited to those boards, and two more:

- `legal_hold.json` — this hold alone: its matter name, scope, whether it
  pauses audit retention, who placed it and when, its release time, and its
  release requests with their notes. The hold's reason is never included.
- `legal_hold_revisions.json` — the earlier versions of edited rows on those
  boards that were kept for this hold. Which other holds kept a revision is
  not included. A goal's earlier `after_goal` attempts are among them, without
  the hook's output, as in `tasks.json`.

Importing a version 3 archive creates the workspace as usual and ignores both
files: an import never creates a hold or a revision.

### The signed manifest of a hold's archive

A held-data archive is evidence, so whoever receives it can check that nobody
changed it after Stride built it. Its `manifest.json` keeps every field the
importer reads and adds, in this fixed key order:

`format`, `format_version`, `schema` (`stride.legal-hold-export.v1`),
`instance`, `exported_at`, `notes`, `app_version`, `workspace` (its id and
name), `legal_hold_id`, `board_ids`, `requested_by` (the org-admin's user id
and email), `requested_at`, `counts`, `files`, `skipped_attachments` (always
present, empty when none), `entries` and `key_id`.

`entries` lists every other file in the archive, the `attachments/<id>` files
included, with its `name`, `bytes` and `sha256`. `notes` says in words that
`exported_at` is the start of the database snapshot, that every JSON file is as
of that moment, and that attachment files are copied after it: one changed or
deleted by then is left out and listed in `skipped_attachments`. The manifest
names no matter and carries no reason.

When the instance has an audit signing key, the archive also holds
`manifest.json.sig`, the Ed25519 signature over the exact bytes of
`manifest.json` made with the same key that signs audit exports, and
`README.txt`, which gives the OpenSSL 3 commands that check the signature and
then each file's SHA-256. Neither is listed in `entries`.
[Signed Audit Log Exports](audit-log-signed-exports.md) explains the
published keys, and keys that were replaced or revoked. If the key changes
while an archive is being built, the export fails as `signing_key_changed`;
request it again. With no signing key the archive is built unsigned: no
signature, no README and a null `key_id`, and every hash is still listed. The
hold's page marks each export signed or unsigned from its own record, so an
export built unsigned stays unsigned after a key is added.

An import accepts a version 3 archive with or without the signature and
README and never checks them, so an archive from another instance, or signed
with a key since removed, still imports.

### Verifying a signed archive

Verify a signed archive in two steps: the signature on `manifest.json`, then
each file's SHA-256 against the manifest. The archive's `README.txt` gives the
same commands with its key id filled in, but `README.txt` is not signed, so
take the host from what you expect, never from the README.

The commands need **OpenSSL 3.0 or later**; check with `openssl version`. The
`openssl` that ships with macOS is LibreSSL, which cannot check Ed25519
signatures: install OpenSSL 3 and run it by its full path, as
[Verifying with OpenSSL 3](audit-log-signed-exports.md#verifying-with-openssl-3)
describes. Unzip the archive and run the commands in its folder:

1. **Get the public key** named by `key_id` in `manifest.json`, or use the
   one you recorded earlier. Replace `<stride host>` with the host you expect
   the Organization's Stride to be on, and keep the quotes:

   ```bash
   curl -fsS "https://<stride host>/.well-known/stride-audit-signing-keys?format=pem&kid=<key_id>" -o stride-audit.pem
   ```

   Then compare its fingerprint with one recorded outside Stride, as
   [Checking the key itself](audit-log-signed-exports.md#checking-the-key-itself)
   describes.

2. **Check the signature on the manifest.** It prints
   `Signature Verified Successfully`. Do not go on if it prints anything else:

   ```bash
   openssl pkeyutl -verify -pubin -inkey stride-audit.pem -rawin -in manifest.json -sigfile manifest.json.sig
   ```

3. **Check every file against the manifest.** Each file the command prints,
   apart from `manifest.json`, which step 2 checked, must be listed under
   `entries` with exactly the `sha256` printed beside it, and every file
   listed there must be printed. Leave out `attachments/*` when the archive
   has no `attachments` folder:

   ```bash
   openssl dgst -sha256 -r *.json attachments/*
   ```

   `shasum -a 256 *.json attachments/*` gives the same values.

[Signed Audit Log Exports](audit-log-signed-exports.md) explains the published
keys. A replaced key stays published, so an archive it signed still verifies
([Rotating the key](audit-log-signed-exports.md#rotating-the-key)); a revoked
key is no longer published, and an archive it signed proves nothing, so
export the hold's data again
([Revoking a leaked key](audit-log-signed-exports.md#revoking-a-leaked-key)).

## How long an archive is kept

A finished archive stays downloadable for 7 days. An hourly cleanup job then
deletes the archive and marks the export expired. The same job marks an export
that has been pending or running for more than 6 hours as failed.

## Importing an archive into a self-hosted instance

On your own Stride instance, an operator restores an archive as a **new**
workspace of an existing Organization:

```bash
mix kanban.import_workspace --file PATH --org-admin-email admin@example.com --dry-run
mix kanban.import_workspace --file PATH --org-admin-email admin@example.com
```

- `--org-admin-email` must belong to an enabled org-admin of the target
  Organization. The workspace is created in that Organization; the archive
  never creates or chooses one.
- `--dry-run` checks the archive and counts what would be imported, then rolls
  everything back.
- The import runs in one transaction, so it either lands whole or not at all.
- Users are matched by email and never created. Anyone with no account on the
  instance, a disabled account, or an account outside the Organization is
  left unattributed and listed in the report, so you can invite them.
- The report and any error print names from the archive (workspace, board,
  column, label and file names, task identifiers and emails) as given,
  except that a control character is shown as a visible escape: ESC as `\e`,
  newline as `\n`, other control bytes as `\x07` and the like, and
  bidirectional controls as `\u{202E}` and the like. A crafted archive
  cannot send control sequences to your terminal this way. The imported
  names themselves are not changed.
- Created and updated times are stored in UTC. Stride's own archives write
  them in UTC with no offset, and those are stored as written. A time that
  carries a UTC offset, such as `2026-10-07T15:40:52+02:00` from an archive
  another tool wrote or edited, is converted to UTC on import and stored as
  `2026-10-07 13:40:52`. A time that is not a valid ISO 8601 value still
  fails its row, and the import is refused.

### Attachments in an import

The archive is treated as untrusted, so its attachments are checked before
anything is kept:

- Each file must be an entry named `attachments/<id>`, with one entry for
  every `attachments.json` row and one row for every entry. Directory
  entries, other names under `attachments/`, duplicates, a row with no file
  and a file with no row are all refused as an invalid archive.
- Each file may be at most the per-file limit (`ATTACHMENTS_MAX_FILE_MB`,
  25 MiB by default), and all the files together at most 10 GiB. That budget
  is separate from the 1 GiB limit on the JSON files. An archive whose zip
  headers declare sizes past a limit is refused before anything is
  decompressed. The headers are not trusted, though: each file is also
  measured as it is decompressed, so a file that grows past a limit despite
  smaller declared sizes is refused as too large without being decompressed
  in full.
- Each file's size and sha256 are recomputed and must match its row, or the
  archive is refused.
- Each file's name and content type are checked like an upload's: the same
  file-name rules, the same allowed types, and the file's contents must match
  its type. A file that fails these checks, such as one uploaded before a
  check existed, is skipped and named in the report, and the rest of the
  archive imports.
- The files must fit in the Organization's storage quota
  (`ATTACHMENTS_ORG_QUOTA_GB`). This is checked before any file is written,
  and again just before the import commits, counting files uploaded to the
  Organization meanwhile. Uploads are not held up while the import runs. The
  first check counts every file in the archive, including any later skipped.
- A task keeps no more files than `ATTACHMENTS_MAX_FILES_PER_TASK`: the
  first ones, in id order. Each file beyond the limit is skipped and named
  in the report.
- Each file the export left out (its manifest's `skipped_attachments`) is
  named in the report too, so the report lists every file the new workspace
  does not have.
- `--dry-run` checks every file the same way and stores none.
- If the import is refused or fails after some files were stored, every file
  it stored is deleted again.

An archive from before attachments were exported (`format_version` 1) still
imports, with no attachments. An archive this version writes
(`format_version` 2) cannot be imported by an older Stride instance, which
refuses the unknown version; upgrade the instance first. The same holds for
a legal hold's archive (`format_version` 3).

In a production release, where Mix is not available, call
`Kanban.Release.import_workspace/3` with `bin/kanban eval` instead.

## Where archives are stored (self-hosting)

Archives are written under the directory named by the `EXPORT_DIR` environment
variable, or a `stride_exports` directory in the system temp directory when it
is unset. With more than one app machine, point `EXPORT_DIR` at storage they
all share. Give each deployment its own `EXPORT_DIR`: the cleanup deletes any
archive directory whose workspace its database does not know, and any archive
whose export has failed, been removed, or was timed out because its job was
killed before it could record the archive. An export is
built in a temporary `.tmp-` directory inside `EXPORT_DIR`, which is removed
when the export ends, also when its job is killed. One left behind by a
machine that stopped mid-export is removed by the hourly cleanup once it is
an hour older than the stale-export limit (seven hours with the default
six-hour limit), but only when
`EXPORT_DIR` is a directory of the app's operating-system user that no other
user can write to (otherwise each run logs a warning and removes nothing), and
only if that same user created it. Machines that share `EXPORT_DIR` should
therefore run the app as the same operating-system user, and keep their
clocks and the storage's within an hour of each other.
