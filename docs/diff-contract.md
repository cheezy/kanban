# Per-File Diff JSON Contract

This document is for contributors changing how Stride stores or shows per-file diffs, and for plugin maintainers across the six Stride plugin repos (`stride`, `stride-copilot`, `stride-gemini`, `stride-codex`, `stride-opencode`, `stride-pi`) whose hooks upload them. It defines the `changed_files` array a plugin uploads with `PUT /api/tasks/:id/changed_files` after a completion, including the optional per-file `diff` field. Plugin maintainers write against this contract; the Stride server validates against it and the review queue UI renders it.

The upload is **optional**. Legacy plugin versions that do not send it produce a working review with no diff panel (no crash, no error). New plugin versions emit it so reviewers can approve or reject without leaving Stride.

## Field location

The `PUT /api/tasks/:id/changed_files` body carries a `changed_files` array. Each entry is an object describing one file the agent touched. The completion endpoint does not store this field (see **See also**). The server stores the array only for a task whose `needs_review` is `true`; for any other task the upload is validated and then discarded, answered `200` with `discarded: true` (see [put_tasks_id_changed_files.md](api/put_tasks_id_changed_files.md)). The stored array lasts only as long as the review: approving the task or requesting changes clears it to `[]` in the transaction that records the decision (`Kanban.Reviews.ReviewCommit`, and `PATCH /api/tasks/:id/mark_reviewed` for a task decided before that), and an upload to an approved task is discarded the same way, so a Done task never gets a diff back. After a request for changes the plugin uploads a fresh diff from its next `after_doing` hook, and that upload is stored. It is also cleared without a review decision when `needs_review` is switched off, when the task moves into a Done column by any path, and when the task is archived; a move between columns that are not Done keeps it (`Kanban.Tasks.ChangedFilesRetention`). An Organization can also refuse all code diffs: while its security policy's `refuse_code_diffs` is on, an upload to any of its boards is discarded the same way even when the task needs review, and turning it on clears the diffs already stored on its boards, including those of tasks in Review (`Kanban.Organizations.CodeDiffPolicy`, see [organization-security-policies.md](organization-security-policies.md#refusing-code-diffs)). None of these clears reach database backups: a backup taken while a diff was stored keeps it until that backup expires. The public privacy page states this lifecycle for people deciding whether to use Stride, so a change to it changes that page too.

A stored diff is also handed out only while that review can still happen. The task API (`GET /api/tasks/:id`, `GET /api/tasks`, and every other response built on the full task view) renders `changed_files` as `[]` unless the task waits in Review for a decision: it needs review, is not archived or `completed`, has no verdict other than `pending`, and its column is named Review (`Kanban.Tasks.ChangedFilesRetention.servable?/1`). A task in Doing, one sent back for changes, and a Done task that still holds a diff from before these rules are all served `[]`, and a response that does not load the task's column, such as `GET /api/tasks`, serves `[]` too. `PUT /api/tasks/:id/changed_files` echoes the diff from its own request, never the stored one. The task view shows the Changed files panel only while the task waits in Review; a task that needed review and is past it shows a short note that diffs are removed after review instead. The workspace export never includes `changed_files`. The review queue and the Stride app's review endpoints list only pending reviews, so they are unchanged.

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `path` | string | Yes | File path from the top of the git repository (e.g., `lib/foo.ex`), also when the project is a folder below that top. Matches the path the plugin would put in `actual_files_changed`. |
| `diff` | string | No | Unified-patch text for this file, truncated to the rule below. Omit for binary files (see below) and for legacy emit paths that do not capture diffs. |

Example `PUT /api/tasks/:id/changed_files` body:

```json
{
  "changed_files": [
    {"path": "lib/foo.ex", "diff": "--- a/lib/foo.ex\n+++ b/lib/foo.ex\n@@ -1,3 +1,4 @@\n defmodule Foo do\n+  @moduledoc \"Foo\"\n end\n"},
    {"path": "lib/bar.ex", "diff": "--- a/lib/bar.ex\n+++ b/lib/bar.ex\n@@ -10,7 +10,7 @@\n   def call(x), do: x\n-  def old(x), do: x\n+  def new(x), do: x + 1\n"},
    {"path": "assets/logo.png", "diff": "[binary file — no diff captured]"}
  ]
}
```

`changed_files` sits beside `actual_files_changed`, the comma-separated string on the completion payload (for the example above, `"lib/foo.ex, lib/bar.ex, assets/logo.png"`). The server keeps `actual_files_changed` as the canonical file list for backward compatibility; `changed_files` adds structured per-file content alongside it.

## Encoding

`diff` is **unified-patch text** — the same format `git diff` produces when no user setting changes it. The `diff` value represents whatever change exists between `<base>` and the agent's working tree at completion time, regardless of commit state — committed-since-base, staged-but-uncommitted, and modified-but-unstaged changes all surface in the same patch.

Plugins SHOULD generate the per-file diff for tracked changes with the working-tree-relative form:

```bash
git diff --no-ext-diff --no-textconv --no-color --src-prefix=a/ --dst-prefix=b/ -M <base> -- <path>
```

The options keep the user's own git settings (`diff.external`, `color.ui`, `diff.noprefix`, `diff.mnemonicPrefix`) out of the patch, and keep git from running an external diff or text conversion program.

For a renamed file, plugins SHOULD pass the old path as well as the new one. Git shows a rename only when it may read both; asked for the new path alone, it shows a new file with every line added. The entry's `path` is the new path, and the patch names the old one:

```diff
diff --git a/lib/old.ex b/lib/new.ex
similarity index 97%
rename from lib/old.ex
rename to lib/new.ex
```

The hunks follow, and a file that was only renamed has none. The old path gets no entry of its own. A plugin that leaves a file out of the snapshot because it holds credentials MUST leave it out under its new name as well.

For untracked new files that the agent created but never committed, plugins SHOULD enumerate them with `git ls-files --others --exclude-standard` and synthesize a unified-patch entry per file. The standard idiom is `git diff --no-index --no-color /dev/null <path>`, which emits a normal new-file unified patch (with `--- /dev/null` / `+++ b/<path>` headers) for text files and the `Binary files /dev/null and b/<path> differ` sentinel for binary files (use the binary placeholder string for the latter — see the **Binary files** section below).

Git names tracked files from the top of the repository, but lists untracked files and reads a plain path from the folder it runs in. So plugins SHOULD run all of these commands from the top (`git rev-parse --show-toplevel`). Run from a project folder below it, the per-file commands find nothing for a tracked file, so its entry gets an empty diff, and an untracked file is listed under a path that does not start at the top. The snapshot covers the whole repository, so changes outside the project folder are part of it. It does not cover another git worktree or a nested repository: `git ls-files --others` lists one as a path that ends in `/`, which plugins SHOULD leave out.

> **Why the working-tree form, not `<base>..HEAD`?** The earlier contract specified `git diff <base>..HEAD -- <path>`, which captures committed history only. Agents that complete a task without committing first (a common Claude Code pattern when work fits in a single conversation) produced empty snapshots under that form. The working-tree-relative form captures the agent's full working state at completion time and matches what the reviewer would see if they `git diff`'d the agent's branch locally.

Rules:

- UTF-8 encoded.
- Includes the standard `--- a/<path>` (or `--- /dev/null` for new files) / `+++ b/<path>` headers and one or more `@@ ... @@` hunks. A file that was only renamed has the rename header instead.
- Line endings are preserved as the plugin captured them; the server does not normalize.
- No syntax highlighting, no HTML, no ANSI color codes — plain text only.
- A single path that's both committed-since-base AND further modified in the working tree appears exactly once in the snapshot, with a diff that reflects the final working-tree state.
- **A path appears exactly once, but its `diff` value MAY be a concatenation of more than one unified patch (D236).** When a plugin attributes a task's changes to the commits that task actually made — excluding commits from nested tasks that claimed and completed inside its window — the task's own commits can form two or more non-contiguous runs. A file touched in more than one run then yields one complete unified patch per run, in chronological order, each with its own `diff --git` / `---` / `+++` headers, followed by any uncommitted working-tree change to that file.

  Consumers MUST therefore treat the value as *patch text* rather than assume a single patch: parse it line-by-line, or split on `diff --git` boundaries. Two consequences are worth stating because they surprise a naive parser — the blob hashes in successive `index` lines do **not** chain (each patch is relative to its own run's start), and the same `+++ b/<path>` header can appear more than once in one value.

  The same holds for commits that came from upstream after the claim. A plugin SHOULD leave them out, whether a pull, a merge or a rebase brought them, and SHOULD NOT tell them apart by author name, because agents and people often share one git identity. A merge commit's difference from its first parent is everything the merge brought in, so a plugin SHOULD compare the task's commits with the upstream commit they were merged with or rebased onto instead. When it cannot tell whose a commit is, it SHOULD keep it: a diff that shows too much is safer than one that hides the task's work.

  The alternative, squashing the runs into one patch, would mean diffing across a range that includes the nested task's commits — which reintroduces exactly the cross-attribution D236 removed. Multiple patches is the honest encoding of "these, and only these, are the changes this task made".

  **This interacts with truncation, and not in the reviewer's favour.** The 500-line cap below applies to the **whole concatenated value**, and the uncommitted working-tree patch is appended **last** — so on a large multi-run file it is the first content lost. That is the change most likely to be what a reviewer actually wants to see. Plugins that can afford to be smarter should prefer truncating an earlier run over the trailing working-tree patch.

## Truncation

The `diff` value for any single file MUST NOT exceed **500 lines** (counting newlines in the captured patch text; a single trailing newline is not counted). Plugins are responsible for truncating before sending; the server applies a defensive backstop and rejects payloads where any per-file `diff` exceeds the cap.

The truncation marker below counts toward the cap: keep at most 499 lines of patch and append the marker as line 500. A plugin that keeps 500 lines and then appends the marker sends 501 and is rejected.

When a plugin truncates, it appends this exact marker on its own line at the end of the truncated content:

```
[diff truncated at 500 lines]
```

The truncation marker is the source of truth across all plugins and the UI. The review queue panel renders a "view full diff in repo" affordance when it sees this marker; do not vary the string.

Example truncated diff:

```diff
--- a/lib/big_module.ex
+++ b/lib/big_module.ex
@@ -1,500 +1,500 @@
... 496 lines of patch content ...
[diff truncated at 500 lines]
```

### Size in bytes

One long line can make a diff of a few lines very large: a minified bundle is often a single line of several megabytes. The server refuses an upload whose array is over 5,000,000 bytes (see **Transport encoding** below), and then every file's diff is lost, not only the large one. So a plugin SHOULD also:

- cut the `diff` of one file at 200,000 bytes, at a line end. Cut inside a line, half a token could be left that no longer looks like one.
- measure the whole array before it sends it. When it is too large, the plugin SHOULD drop the largest diffs until it fits, and keep an entry for every path.
- not send the same body again after a `413` or a `422`. The server refuses it again.

A shortened or dropped diff MUST say so in its entry. The marker above stays the last line, because the review panel and the phone approval rules know a cut diff by it, and a line above it gives the reason:

```
[this diff is over 200 KB: only its start is shown]
[diff truncated at 500 lines]
```

```
[no diff shown: all diffs together were too large to upload]
[diff truncated at 500 lines]
```

The server reads the text of these reason lines nowhere, so another plugin can word them differently.

## Files that can hold secrets

The server stores a `diff` as it gets it and removes no secrets from it. So a plugin SHOULD list a file whose name says that it can hold secrets, but never send its content: `.env` files, private keys, and the credential files of common tools, in any folder and letter case, tracked or not, and also when such a file was renamed. The path stays in the array, so the reviewer sees that the file changed:

```json
{"path": ".env", "diff": "[no diff shown: a file with this name can hold secrets]"}
```

An example file such as `.env.example` and a public key keep their diff. A file whose patch holds the Stride API token itself is listed the same way, whatever its name. `.stride_auth.md`, which holds that token, is not listed at all.

The phone apps cannot show such an entry as a change, so they do not offer approval there and send the reviewer to the website.

## Binary files

Plugins MUST NOT attempt to produce a unified-patch diff for binary files (images, compiled artifacts, fonts, etc.). For each binary file the agent touched, emit a `changed_files` entry with `path` set and `diff` set to this exact placeholder:

```
[binary file — no diff captured]
```

A renamed binary MAY carry git's header lines up to `rename to`, followed by the placeholder on a line of its own when the content changed too.

The UI renders a `diff` that is this placeholder and nothing else as a "binary file changed" notice with no preview; header lines and the placeholder together are shown as text. Detection of "binary" is the plugin's responsibility — `git diff --numstat` reports tracked binary files with `-\t-` as the line counts. For untracked new files, plugins can detect binary content by sniffing the `Binary files ... differ` line that `git diff --no-index --no-color /dev/null <path>` emits in place of a unified patch. `file --mime-encoding` can disambiguate edge cases.

Untracked new files that the plugin captures via the synthesized new-file patch (see the **Encoding** section above) appear in the snapshot with a `--- /dev/null` / `+++ b/<path>` header; untracked binaries use the placeholder string above just like tracked binaries.

## Backward compatibility

- The upload is **optional**: completion does not need it, and a completion payload that omits `changed_files` continues to validate. The PUT endpoint itself does require the field: a body without `changed_files` is refused with `must be present (send [] to clear)`, and `[]` clears the stored list.
- Per-file `diff` is optional within each `changed_files` entry. A plugin MAY emit `{"path": "lib/foo.ex"}` with no `diff` if it could not capture one (e.g., the file was deleted, the base ref was unavailable, the diff exceeded a sanity cap). The UI renders "no diff available" for such entries.
- Server-side validation accepts entries with or without `diff`; only malformed values are rejected: an entry that is not an object, a missing or empty `path`, an absolute `path`, a `path` containing `..` traversal or a null byte, a non-string `diff`, or a `diff` over the line cap. Each error names the entry by its index.
- Older plugin versions that emit only `actual_files_changed` continue to work; the review queue shows the file list with no inline diff panel content.

## Transport encoding (optional, edge-filter safe)

Some deployments sit behind an edge request filter (a CDN/WAF layer in front of the app) that inspects request bodies and rejects any body whose text resembles attack syntax. A raw unified diff of ordinary source code can trip such a filter, so the upload is dropped before it reaches the app and `changed_files` silently stays empty (D61).

To avoid that, `PUT /api/tasks/:id/changed_files` **also** accepts a transport-encoded envelope in place of the raw array. The envelope wraps the **same JSON array** (the `[{"path", "diff"}]` shape above), encoded so the body carries no recognizable source text:

```json
{ "changed_files": { "encoding": "base64", "data": "<base64 of the JSON array>" } }
```

- `encoding` MUST be `"base64"` or `"gzip+base64"` (gzip the JSON array, then base64 the gzipped bytes).
- `data` MUST be the encoded JSON array; once decoded it is validated and stored **identically** to the raw shape — all rules above (per-file 500-line cap, binary placeholder, `path` required) apply to the decoded entries.
- This is **purely additive**. The raw array (`{"changed_files": [...]}`) and the bare top-level array body continue to work unchanged; plugins only need the envelope when an edge filter would otherwise reject the raw diff.
- The server bounds the encoded `data` at 10,000,000 bytes and the decoded array at 5,000,000 bytes, and returns the standard `completion validation failed` (422) envelope for invalid base64, an unsupported `encoding`, a decompression failure, or a payload that does not decode to a JSON array.

Plugin maintainers SHOULD prefer the encoded form for the diff upload when targeting an edge-filtered deployment, and SHOULD surface a failed upload (a non-2xx response) rather than discarding it silently.

## What plugin maintainers MUST emit vs MAY emit

**MUST**, when emitting `changed_files`:

- An array (possibly empty) of objects, each with a string `path`.
- Truncation applied per-file at 500 lines, with the exact marker string above.
- The exact binary-file placeholder string for binary entries.

**MAY** (per-plugin discretion):

- Omit `changed_files` entirely on legacy code paths.
- Omit `diff` on individual entries where capture failed or was skipped.
- Skip `changed_files` for tasks the plugin classifies as "no diff worth showing" (docs-only edits, generated-file-only changes).

## Purging stored diffs (one-time)

The clearing rules above only stop new diffs from outliving a review. Diffs stored before them (on Done tasks, decided reviews and tasks that never needed review) are removed by a one-time, idempotent purge (W2990). It clears `changed_files` on every task that holds a diff and is not waiting in Review for a decision; a task waiting in Review keeps its diff.

1. Check how long database backups are kept. **Backups taken before the run still contain the diffs** until they expire; the purge cannot reach them.
2. Dry run first, and note the count it prints. It changes nothing:
   - with Mix: `mix kanban.purge_reviewed_diffs --dry-run`
   - in a release: `bin/kanban eval 'Kanban.Release.purge_reviewed_diffs(dry_run: true) |> IO.inspect()'`
3. Run it for real: `mix kanban.purge_reviewed_diffs`, or `bin/kanban eval 'Kanban.Release.purge_reviewed_diffs() |> IO.inspect()'`. The Mix task prints the count before it clears and how many it cleared after; the release function returns `{:ok, %{matched: n, cleared: m}}` and logs one line of counts.
4. Run the dry run again. It should report nothing to clear.

The purge clears in batches (`--batch-size`, default 500, at most 10,000), one short `UPDATE` each, and re-checks the rule in every `UPDATE`, so a task that enters Review while it runs keeps its diff. It prints and logs counts only, never a diff, a path or a task title. Clearing cannot be undone.

## See also

- [`PUT /api/tasks/:id/changed_files`](api/put_tasks_id_changed_files.md) — the dedicated upload endpoint and the only endpoint that **stores** this field (as of W777/W778); a review decision, switching `needs_review` off, a move to Done or archiving clears it.
- [`PATCH /api/tasks/:id/complete`](api/patch_tasks_id_complete.md) — the completion endpoint; **no longer writes `changed_files`**. A value still sent in the completion body is never stored, but it is checked against the rules above: a malformed one is refused with a 422 when strict completion validation is on and logged as a warning otherwise.
- `lib/kanban_web/components/review_diff_panel.ex` — the review queue component that consumes this field.
- `lib/kanban/tasks/completion_validation/changed_files.ex` — server-side validator (`changed_files` validation added in W720; extracted from `completion_validation.ex` in W1953 and still reached through `CompletionValidation.validate_changed_files/1`).
