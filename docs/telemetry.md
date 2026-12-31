# Telemetry Events

This document describes the [`:telemetry`](https://hexdocs.pm/telemetry/)
events the kanban app emits, for operators running Stride who want to feed
them into their own monitoring and for developers who add new ones.
Introduced by W2336, it covers the foundation every later telemetry task
builds on: one catalog of events, one emit path that enforces it, and one
test helper.

If you are setting up monitoring for the first time, read these first:

1. [Event reference](#event-reference) lists every event with its
   measurements, metadata and meaning.
2. [Privacy rule](#privacy-rule) says what event data never contains, and
   what your handler must not add.
3. [Attaching a handler](#attaching-a-handler) shows how to receive events.
4. [Metrics retention](#metrics-retention) says how long the app keeps the
   metrics it stores itself.

The sections in between explain individual event families in more detail.
The event reference is rendered from the catalog, and a test fails when the
two disagree (see [Adding an event](#adding-an-event)).

Every event the app emits goes through `Kanban.Telemetry`. Since W2337 no
code outside `lib/kanban/telemetry.ex` calls `:telemetry.execute/3` or
`:telemetry.span/3` directly, and a test fails if one does (see
[Checking the call sites](#checking-the-call-sites)).

## The catalog

`Kanban.Telemetry.Catalog` (`lib/kanban/telemetry/catalog.ex`) is the single
list of events. It is plain data, so metrics definitions, documentation and
tests can be generated from it. It holds a few events of its own and joins
the lists of the family modules in `lib/kanban/telemetry/catalog/`, each
holding one area's events; nothing but the catalog calls a family module:

- `Kanban.Telemetry.Catalog.events/0` returns every entry.
- `Kanban.Telemetry.Catalog.fetch/1` looks one up by name.

Each entry is a map with these fields:

| Field | Meaning |
|---|---|
| `name` | The full event name, such as `[:kanban, :task, :archived]` |
| `kind` | `:event` for a single event, or `:span` for a span prefix |
| `domain` | The area of the app; always the second segment of `name` |
| `measurements` | The measurement keys the event carries |
| `metadata` | The metadata keys the event may carry; anything else is dropped |
| `description` | One sentence saying what happened |
| `legacy` | `true` for an event whose name predates the catalog |
| `metrics` | The metrics generated for the event, as `{type, measurement}` pairs; see [Metrics](#metrics) |
| `persist` | Whether the event's first metric is stored in `metrics_events` |
| `tags` | Optional. The low-cardinality metadata keys its metrics are broken down by |

### Naming rule

A new event is named `[:kanban, domain, past_tense_action]`, for example
`[:kanban, :task, :archived]`. The domain is a singular noun (`:task`,
`:board`, `:user`, `:api`), and the action is a past-tense verb or verb phrase.
An irregular past tense counts, as in `[:kanban, :notification, :read]`,
`[:kanban, :digest, :sent]` and `[:kanban, :goal, :reassignment_undone]`, and
so does a past-tense verb followed by `to` and a destination, as in
`[:kanban, :goal, :promoted_to_ready]`.
A span prefix names the operation being timed, `[:kanban, domain, operation]`,
or `[:kanban, domain]` when the domain is itself the operation, as in
`[:kanban, :export]`. `:telemetry` appends `:start`, `:stop` and `:exception`
to it, so `[:kanban, :export]` emits `[:kanban, :export, :stop]` and
`[:kanban, :mcp, :request]` emits `[:kanban, :mcp, :request, :stop]`.

Legacy entries keep their existing names, such as `[:kanban, :board, :creation]`,
even where they break the naming rule, because metrics, dashboards and the
stored `metrics_events` history depend on them. Never rename one.

### Runtime-named families

Two families build their event name from an action atom at runtime. Each
action has its own catalog entry, generated from a list of
`{action, metadata keys, description}` tuples in
`Kanban.Telemetry.Catalog.Families` (`lib/kanban/telemetry/catalog/families.ex`),
which the catalog appends to its own list:

- `[:kanban, :api, action]`, from `KanbanWeb.API.TaskActions.emit_telemetry/3`
  (the `@api_actions` list). Every entry also declares `board_id`, `user_id`,
  `path` and `method`, which `emit_telemetry/3` adds.
  `Kanban.Metrics.UserActivity` counts the stored `kanban.api.task_*` events
  per `user_id` for the admin users page, so `user_id` must stay.
- `[:kanban, :audit, action]`, from `Kanban.AuditLog.event/2` (the
  `@audit_actions` list). See [Audit events](#audit-events).

## Privacy rule

Event metadata never carries personal data, and carries free text only in the
two bounded cases listed below. An event carries row ids (`task_id`,
`user_id`, `board_id`), fixed labels (`reason`, `outcome`, `source`, `kind`),
field names and counts. It never carries an email address, an IP address, a
person's name, a title, a description, a comment, review notes, hook output or
a token.

Two kinds of metadata do carry text that the caller chose, so treat them as
untrusted input in your handler:

- **Request paths.** `path` on the `[:kanban, :api, ...]` task action events
  and on `[:kanban, :api, :auth_failed]` is the request path. `auth_failed`
  also fires for a request with no valid token, so a caller who is not signed
  in can choose part of that path, such as the task identifier in
  `/api/tasks/:id`.
- **`agent_name`** on `[:kanban, :audit, :completion_notes_credential_suspected]`
  and `[:kanban, :audit, :security_considerations_credential_suspected]` is the
  name the agent reported for itself, cut to 2,000 characters.

`endpoint` on `[:kanban, :api, :request]` and `[:kanban, :api, :error]` is not
caller-chosen, although both events also fire for a request with no valid
token. It is the template of the route the router matched, such as
`/api/tasks/:id/complete`, or the fixed string `unmatched` when the route
cannot be resolved. It is never built from the path the caller sent, so
`/api/mcp/`, `/api///mcp`, `/api/openapi%2Ejson` and a task identifier all
give one value. A request to a path with no route is rejected by the router
before either event fires, so it is not counted at all. `endpoint` is a
[tag](#tag-rule), so its set of values has to stay small. Rows stored before
this rule can still carry a raw path until
[retention](#metrics-retention) removes them.

The app enforces this in three places:

- **The catalog declares only safe keys.** A test fails if an entry declares a
  forbidden key (see [Metadata filtering](#metadata-filtering)).
- **The emit path drops anything else.** A forbidden key is removed before
  the event is sent, in every environment, and so is an undeclared key, except
  in [strict mode](#strict-mode), which is on only in tests and raises instead.
  Each removal is reported as `[:kanban, :telemetry, :metadata_dropped]` with
  the key names only.
- **Free text is replaced by a summary.** For example
  `[:kanban, :task, :unclaimed]` says whether a reason was given
  (`has_reason`), never the reason itself, and an email failure carries a
  bounded failure kind, never the mailer's reply.

The rule binds your handlers too. Do not add personal data or free text to
what you forward: do not look up a user's email or name from `user_id` and
attach it, do not forward the exception event's `reason` or `stacktrace`
verbatim (they are not filtered and can quote data from the failed operation),
and do not tag a metric by an id. Forward ids as ids, and resolve them inside
the app only when a person with access asks.

The fun_with_flags library behind `Kanban.FeatureFlags` emits its own
`[:fun_with_flags, :persistence, ...]` events. Their metadata is the library's
gate struct, which names a user gate as the text `"user:<id>"`, and the
emit path above never filters them. So nothing attaches a handler to them,
they are never added to the catalog, and `Kanban.FeatureFlags` silences the
library's `:debug` line that logs each one. `test/kanban/feature_flags_test.exs`
fails if a handler is attached.

## Attaching a handler

Every event is a standard `:telemetry` event, so any handler attached with
`:telemetry.attach/4` or `:telemetry.attach_many/4` receives it. Pick the
events you need from the [Event reference](#event-reference), or read them at
runtime from `Kanban.Telemetry.Catalog.events/0`.

```elixir
defmodule MyMonitoring.StrideEvents do
  require Logger

  @events [
    [:kanban, :task, :claimed],
    [:kanban, :task, :completed],
    [:kanban, :rate_limit, :denied],
    [:kanban, :export, :stop]
  ]

  def attach do
    :telemetry.attach_many("my-monitoring-stride-events", @events, &__MODULE__.handle_event/4, nil)
  end

  def handle_event(event, measurements, metadata, _config) do
    Logger.info("stride event",
      event: Enum.join(event, "."),
      count: measurements[:count],
      board_id: metadata[:board_id]
    )
  end
end
```

Call `MyMonitoring.StrideEvents.attach/0` once at boot, for example from
`Kanban.Application.start/2` after the supervision tree has started.

- **Handlers run in the emitting process**, synchronously, inside the request,
  job or LiveView that emitted the event. Keep them fast: hand slow work, such
  as a network call to a monitoring service, to a separate process.
- **A handler that raises is detached** by `:telemetry` and receives nothing
  more until it is attached again. Rescue inside the handler if it can fail.
- **Use a handler id of your own**, unique across the app, so it never
  replaces one of the app's handlers.
- **For a span, attach to its `:stop` and `:exception` events.** Their
  `duration` measurement is in native time units; convert it with
  `System.convert_time_unit/3`. `[:kanban, :api, :request]` measures
  `duration` the same way.
- **Legacy names are stable.** An event marked legacy in the reference keeps
  its name, so a handler attached to it keeps working.
- **Watch `[:kanban, :telemetry, :metadata_dropped]`** to see when the app
  dropped a key from an event, for example after a code change.

The app's own consumers attach the same way: `KanbanWeb.Telemetry` builds its
metrics from the catalog (see [Metrics](#metrics)), and
`KanbanWeb.Telemetry.MetricsStorage` stores some of them.

## Event data rules

These rules were applied to the existing events in W2337:

- **Ids are metadata, never measurements.** A measurement is a number to add
  up or average; a task id is a label. The task events `archived`,
  `unarchived`, `completed`, `moved_to_review` and `returned_to_doing` measure
  `count: 1` and carry `task_id` in their metadata.
- **Measurements are numbers or absent.** `[:kanban, :task, :moved_to_review]`
  measures `time_spent_minutes` as the integer saved on the task, and leaves
  it out when there is none, never a string or `nil`.
- **`[:kanban, :user, :login]` counts real sign-ins only.** It is emitted from
  `KanbanWeb.UserAuth.log_in_user/3`, so renewing an old session token does not
  count as a login.
- **No free text from agents.** `[:kanban, :api, :task_unclaimed]` does not
  carry the unclaim `reason`; the unclaim notification and the application
  log still do.

The task lifecycle events are emitted through `Kanban.Tasks.TaskTelemetry`.

### Audit events

`Kanban.AuditLog.event/2` records each security event three ways. The stored
`audit_events` row and the `security_audit` log line are the compliance record
and keep the actor's `email` and `ip`. The telemetry copy can leave the app,
so it never carries `email`, `ip` or the export `filters` (which can contain
an email). Nor does it carry an audit log streaming destination's
`destination_name` or `url_host`: they are stored in the row but would name
the destination on a dashboard, nor `legal_hold_custodian_removed`'s
`removed_user_name`, a deleted person's name, nor an import rewrite's
`left_in_jira_reason`, the free text a reviewer gives for leaving an epic in
Jira, which can name issues, titles or people, nor the `dropped_issues` of
`import_rewrite_sent_back` and `import_rewrite_signed_off`, the Jira keys a
reviewer marked dropped. These eight keys are listed in
`@telemetry_omitted_keys` in `Kanban.AuditLog` and in `@audit_omitted_keys`
in `test/kanban/telemetry_test.exs`, and are not declared in the catalog.
For that one action, `Kanban.AuditLog.Redaction.log_pairs/2` also keeps
`removed_user_name` and `email` out of the `security_audit` log line, so only
the stored row has them. An audit log streaming payload leaves out the two
import keys (`Kanban.AuditLog.Redaction.import_text_keys/0`), so a customer's
SIEM never gets them.

Before anything is emitted, logged or stored, `Kanban.AuditLog.Redaction`
drops every credential-shaped key: a name containing `password`, `token`,
`secret`, `authorization`, `key` or `otp`, unless it ends in `_id`. One pair
is exempt: `approval_key` holding a boolean, which the `:review_approved`
event uses to record whether the device's approval signature was verified.
Under any other value it is dropped like the rest.

The audit emit passes `strict: false`, because `event/2` must never crash its
caller: an action or key missing from the catalog is logged and dropped there,
not raised. The call-site test below covers the audit actions instead.

Open question: `[:kanban, :audit, :sudo_mode_entered]` fires on every mount of
a LiveView that requires sudo mode, not only when sudo mode starts, so its
volume is high. W2337 leaves it unchanged.

### Board, membership and column events

W2339 added these events, and W2400 added `member_cap_reached`. Each one is
emitted only after its change has been saved, so a refused, invalid or
rolled-back change emits nothing, and neither does an update that changes no
field. The exception is `member_cap_reached`, which reports a refused
addition. Every event measures `count: 1`, except `token_bulk_revoked` and
`column.reordered`, described in the notes below the table.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :board, :updated]` | `board_id`, `actor_user_id`, `fields` | `Kanban.Boards.update_board/3` |
| `[:kanban, :board, :deleted]` | `board_id`, `actor_user_id` | `Kanban.Boards.delete_board/2` |
| `[:kanban, :board, :field_visibility_changed]` | `board_id`, `actor_user_id`, `fields` | `Kanban.Boards.update_field_visibility/3` |
| `[:kanban, :board, :member_added]` | `board_id`, `user_id`, `access`, `actor_user_id` | `Kanban.Boards.add_user_to_board/4` and `add_invited_user/4` |
| `[:kanban, :board, :member_removed]` | `board_id`, `user_id`, `access`, `actor_user_id` | `Kanban.Boards.remove_user_from_board/3` |
| `[:kanban, :board, :member_access_changed]` | `board_id`, `user_id`, `from_access`, `to_access`, `actor_user_id` | `Kanban.Boards.update_user_access/4` |
| `[:kanban, :board, :member_cap_reached]` | `board_id`, `actor_user_id`, `via` | `Kanban.Boards.add_user_to_board/4` and `add_invited_user/4`, only when they refuse |
| `[:kanban, :api, :token_bulk_revoked]` | `board_id`, `user_id`, `actor_user_id`, `reason` | `Kanban.ApiTokens.report_bulk_revocation/5` |
| `[:kanban, :column, :created]` | `board_id`, `column_id`, `actor_user_id` | `Kanban.Columns.create_column/3` |
| `[:kanban, :column, :updated]` | `board_id`, `column_id`, `actor_user_id`, `fields` | `Kanban.Columns.update_column/3` |
| `[:kanban, :column, :deleted]` | `board_id`, `column_id`, `actor_user_id` | `Kanban.Columns.delete_column/2` |
| `[:kanban, :column, :reordered]` | `board_id`, `actor_user_id` | `Kanban.Columns.reorder_columns/3` |

- **`fields` holds names only.** `board.updated` and `column.updated` list the
  changed field names as atoms, and `board.field_visibility_changed` lists the
  shown or hidden field names as strings. A board or column name, a
  description or any other value never appears.
- **Membership events** come from `Kanban.Boards.BoardTelemetry`, called by
  `Kanban.Boards.MembershipChanges` once the membership change has committed.
  They fire even when an owner changes their own membership, which sends no
  notification. A member added by accepting an invitation
  (`add_invited_user/4`) is reported only once the acceptance has committed,
  with the inviter as `actor_user_id`. `user_id` is the member, `actor_user_id` the owner who made the
  change, and `access`, `from_access` and `to_access` are `:owner`, `:modify`
  or `:read_only`. For `member_removed`, `access` is the level the member held.
- **`member_cap_reached` reports a full free board.** It fires once for each
  addition refused with `{:error, :member_cap_reached}`: plans are enforced,
  the board's workspace has no Organization, and the board already has 3 or
  more `board_users` rows (see `Kanban.Plans.member_cap_reached?/2`). Nothing
  is emitted while `:plans_enforced` is off, for a board in an Organization
  workspace, or when a caller who does not own the board is refused first.
  The would-be member is never sent. `via` is a tag naming the path that
  tried, and it has two values. `:direct_add` is an owner adding the member
  with `add_user_to_board/4`, and `actor_user_id` is that owner. `:invitation`
  is `add_invited_user/4`, which runs when the invitee accepts a board
  invitation: by selecting Accept on the invitation page, or by confirming the
  email of an account registered from the invitation link. It fires on every
  such attempt while the board stays full, and `actor_user_id` is the
  inviter, or the invitee when the inviter's account has since been deleted.
  Moving a board never asks the member cap, so no `via` names it. The event is stored in `metrics_events`.
- **`token_bulk_revoked` counts revoked tokens.** Its `count` is the number of
  tokens revoked, and it is 0 when the member had none. `reason` is
  `:member_removed`, or `:read_only_access` when an access save leaves the
  member at `:read_only`. `Kanban.ApiTokens.revoke_user_tokens_for_board/2`
  runs inside the membership transaction, so it emits nothing itself; the event
  is sent after the commit. Saving `:read_only` again for a member who still
  had tokens emits only this event, with no `member_access_changed`.
- **`column.reordered`** measures `count: 1` and `column_count`, the number of
  column ids given. It is emitted for every reorder that commits, even one that
  keeps the current order.
- **Cascades emit nothing extra.** Deleting a board emits only `board.deleted`,
  not a `member_removed` per member, and deleting a column emits only
  `column.deleted`, not an event per task. A column delete refused because
  tasks in other columns depend on its tasks emits nothing. Creating an
  AI-optimized board emits `[:kanban, :board, :creation]` and one
  `column.created` per default column.

### Export, rate-limit, MCP, GitHub and API auth events

W2343 added these. Two of them are spans: their `:start`, `:stop` and
`:exception` events measure how long the work took.

| Event | Kind | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :export]` | span | `kind`, `format` | `Kanban.Archives.export_csv_for_board/1` and the metrics, workspace metrics, audit log, Organization audit log and workspace export download controllers |
| `[:kanban, :rate_limit, :denied]` | event | `surface` | `Kanban.RateLimit.check/2` and `peek/2` |
| `[:kanban, :mcp, :request]` | span | `method`, `outcome` | `KanbanWeb.MCP.Server` |
| `[:kanban, :github, :issue_created]` | event | `outcome`, `reason` | `Kanban.GitHub.create_issue/3` |
| `[:kanban, :api, :auth_failed]` | event | `reason`, `path`, `method` | `KanbanWeb.Plugs.AuthenticateApiToken`, and `KanbanWeb.Plugs.AuthenticateDeviceToken` on `/api/me/*` |

- **Exports.** `kind` is `:archive_csv` (board archive CSV), `:metrics_pdf`
  (board metrics report), `:workspace_metrics` (workspace metrics report),
  `:audit_log` (site-admin audit log), `:org_audit_log` (an org-admin's
  Organization audit log) or `:workspace_export` (an org-admin downloading a
  workspace export archive). `format` is `:csv`, `:pdf`, `:xlsx`, `:json` or
  `:zip`. A signed Organization audit log export is `:org_audit_log` with
  `format: :zip`, whichever file the zip holds, and its span covers building
  the zip as well as sending it. The export id, the workspace and the archive's path never appear. The stop event
  also measures `row_count` for `:archive_csv`, the number of archived tasks
  exported; the other exports have no row count to report. A board, its
  name, the metric filters and the audit-log filters never appear, nor the
  admin's or org-admin's IP address. The stop event counts export
  attempts that built or tried to build a file, not files received. A
  request its route refuses before building anything, such as an unknown
  format, a board the user cannot see or a rate-limited Organization audit
  log export, emits no span. A metrics or workspace metrics report whose
  build fails, including a PDF print that Chrome fails by raising, redirects
  with an error and still ends with a stop event. So does a signed
  Organization audit log export whose build fails, or whose requester stops
  being an org-admin during the build, and one whose download the client
  cancels. Only an exception that escapes the export produces the exception
  event, such as any other raise during a report's build. A `HEAD` on any
  export route (the metrics, workspace metrics, board archive, audit log,
  Organization audit log or workspace export download route) gets the
  headers only and emits no span, so on all six routes the span never
  counts a `HEAD`; a `HEAD` on the
  metrics and workspace metrics exports also builds no report, and a `HEAD`
  on the board archive export never calls
  `Kanban.Archives.export_csv_for_board/1`, so it builds no CSV. A `HEAD` on
  the audit log export also writes no `audit_log_exported` row.
- **On an exception**, `:telemetry` replaces `kind` with the error class
  (`:error`, `:exit` or `:throw`) and adds `reason` and `stacktrace`; `format`
  is kept. Match the exception to its start with `telemetry_span_context`.
- **Rate-limit denials** carry only `surface`, such as `:login`, `:reset` or
  `:api_token`. The rate-limit key, IP address and identity are never sent,
  not even hashed, because a key is often an email or an IP address. Every
  denied `check/2` or `peek/2` emits one event; `record_failure/2` discards its
  verdict and never emits.
- **MCP requests.** Every JSON-RPC message is one span, so a batch emits one
  per message. `method` is `:initialize`, `:ping`, `:tools_list`,
  `:tools_call`, `:notification`, `:response` or `:unknown`; the method or
  tool name the client sent is never emitted. The stop event adds `outcome`:
  `:ok`, `:parse_error`, `:invalid_request`, `:invalid_params`,
  `:unknown_method`, `:unknown_tool`, `:tool_error` (a tool that ran and
  returned `isError`) or `:plan_required` (the token's board needs an
  Organization while paid plans are enforced; see [MCP](MCP.md)). A body
  rejected before any message is read, including
  malformed JSON, is one span with `method: :unknown`. Requests stopped by the
  transport checks before the server sees them (a missing token, a foreign
  `Origin`, a wrong content type or protocol version) emit no MCP span; a
  missing or bad token emits `[:kanban, :api, :auth_failed]` instead.
  `[:kanban, :api, :mcp_tool_called]` is unchanged.
- **GitHub issues.** `outcome` is `:ok` or `:error`. An issue report made while
  the GitHub integration is not configured counts as `:error`. `reason` says
  why: `:none` on success, `:not_configured` when the token or repo is
  missing, `:http_error` when GitHub answers with anything but a 201 carrying
  an issue URL, and `:transport_error` when the request never got an answer.
  It is a fixed atom chosen in `Kanban.GitHub`, never the response body or
  the HTTP client's error, and it is a metric tag alongside `outcome`. The
  title, body, labels, issue URL and error text are never emitted.
- **`missing_token`** is a new `reason` for `[:kanban, :api, :auth_failed]`,
  sent when an API request has no `Authorization` header or one that is not a
  `Bearer` header. The other reasons are `rate_limited`, `token_not_found`,
  `token_revoked`, `token_expired`, `user_disabled` and
  `board_not_ai_optimized` (D451: a board token whose board is not AI
  optimized). The person API's device plug (`/api/me/*`, W2747) sends
  `missing_token`, `rate_limited` and `device_token_invalid`, one reason for
  an unknown, expired or refresh token, a revoked device, a disabled user and
  an agent API token. Unlike most reasons
  in the catalog, these are strings, not atoms. The audit copy,
  `[:kanban, :audit, :api_token_auth_failed]`, carries the token lookup's own
  atoms instead (`:missing_token`, `:not_found`, `:revoked`, `:expired`,
  `:user_disabled`, `:board_not_ai_optimized` and, from the device plug,
  `:device_token_invalid`), and a rate-limited request writes no audit row.
- **Board selection reasons** (W2220). A workspace token's request that names
  no board emits `board_selector_missing`, one whose `X-Stride-Board` header
  and `board_id` parameter disagree emits `board_selector_conflict`, and one
  naming a board the token may not use emits `board_not_found`. The token was
  valid, so none of the three writes an `api_token_auth_failed` audit row or
  counts toward the failed-authentication rate limit; `board_not_found` writes
  a `permission_denied` audit row with `gate: :api_board_selector` instead.
  A selector that names the board twice in the query string, or names
  different boards in the query string and the body, is a
  `board_selector_conflict` too. A board token's request whose selector names
  a board other than the token's own emits `board_selector_mismatch` (an
  ambiguous one emits `board_selector_conflict`); like the others it writes no
  audit row and is not counted by the rate limit.
- **Board-token reads.** A read made with a board token whose user no longer
  has any access to the token's board (`KanbanWeb.API.BoardReadAccess`, on the
  REST reads and the MCP read tools) is refused with `403` and writes a
  `permission_denied` audit row with `gate: :api_board_read`. It emits no
  `[:kanban, :api, :auth_failed]` event, because the token itself is valid.
- **Refused-gate audit rows** (`Kanban.ApiTokens.DeniedAudit`). The
  `:api_board_selector` and `:api_board_read` rows carry the token's
  `organization_id` when its workspace, or its board's workspace, belongs to an
  Organization, so they appear in that Organization's audit log and export.
  At most one such row is written per token and gate in each 5-minute window;
  every suppressed row emits `[:kanban, :rate_limit, :denied]` with
  `surface: :api_denied_audit`, and the request is refused either way.

### Task activity events

W2340 added these. They are declared in
`Kanban.Telemetry.Catalog.TaskEvents` (`lib/kanban/telemetry/catalog/task_events.ex`)
and emitted by `Kanban.Tasks.TaskTelemetry` in the task context, so the board
UI, the REST API and the MCP server each produce one event per change. Each is
emitted only after its change has been saved, so a refused, invalid or
rolled-back change emits nothing. Every event measures `count: 1`;
`reordered` also measures `task_count` for a whole-column reorder.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :task, :updated]` | `task_id`, `board_id`, `fields`, `source`, `actor_user_id` | `Kanban.Tasks.update_task/3` (`source: :ui`) and `api_update_task/2` (`:api`) |
| `[:kanban, :task, :moved]` | `task_id`, `board_id`, `from_column_id`, `to_column_id` | `Kanban.Tasks.move_task/3`, to another column |
| `[:kanban, :task, :reordered]` | `task_id`, `column_id`, `board_id` | `Kanban.Tasks.move_task/3` within one column, and `reorder_tasks/2` (no `task_id`) |
| `[:kanban, :task, :deleted]` | `task_id`, `board_id` | `Kanban.Tasks.delete_task/2` (`Kanban.Tasks.Deletion`) |
| `[:kanban, :task, :claimed]` | `task_id`, `board_id`, `user_id` | `Kanban.Tasks.AgentWorkflow.Claiming.claim_next_task/5` |
| `[:kanban, :task, :unclaimed]` | `task_id`, `board_id`, `user_id`, `has_reason` | `Kanban.Tasks.AgentWorkflow.Claiming.unclaim_task/3` |
| `[:kanban, :task, :claim_expired]` | `task_id`, `board_id`, `user_id` | `Kanban.Notifications.ClaimExpiryWorker` |
| `[:kanban, :task, :review_approved]` | `task_id`, `board_id`, `reviewer_user_id`, `via`, `device_class` | `Kanban.Reviews.approve_review/3` |
| `[:kanban, :task, :review_changes_requested]` | `task_id`, `board_id`, `reviewer_user_id`, `via`, `device_class` | `Kanban.Reviews.request_changes_review/3` |
| `[:kanban, :task, :comment_created]` | `task_id`, `board_id`, `comment_id`, `user_id`, `by_agent` | `Kanban.Tasks.create_comment/4` |

- **`fields` holds names only.** `updated` lists the changed field names as
  atoms, sorted, and is not emitted for an update that changes nothing.
  `actor_user_id` is the editing user when the caller passes one, otherwise
  `nil`. A goal whose assignment cascades to its children emits one `updated`,
  for the goal.
- **Claims are counted once per path.** REST and MCP claims both go through
  `claim_next_task/5`, which emits `task.claimed` once. A REST or MCP claim
  also emits `[:kanban, :api, :task_claimed]`, as before: `api.*` events count
  requests and `task.*` events count state changes, so both firing is
  intended. The same holds for `unclaimed` and `[:kanban, :api, :task_unclaimed]`.
  A failed claim, or one with no task available, emits nothing.
- **`has_reason` replaces the reason.** `unclaimed` says whether a non-blank
  reason was given; the reason itself is never sent.
- **`claim_expired` is emitted once per claim.** The sweeper sees an expired
  claim on every run in its two-hour window, so it records each claim (task id
  and `claim_expires_at`) in the `claim_expiry_reports` table against a unique
  index and emits only when the row is new. A re-run, a restart or a second
  node therefore never emits twice, and a new claim on the same task is counted
  again. It is emitted even when the assignee left the board and gets no
  notification. Rows older than the window plus a day are pruned on each run.
- **Review events never carry the notes.** `reviewer_user_id` is the reviewer.
  An approval still emits `[:kanban, :task, :completed]` once, through
  `mark_reviewed`; no second completion event is added.
- **Review events say where the review was made.** `via` is `web`, `ios` or
  `android` and `device_class` is `phone` or `tablet`, `nil` on the web. They
  extend the one event each review already emits; there is no second event
  per approval. The same review also writes a `:review_approved` or
  `:review_changes_requested` audit event (`Kanban.Reviews.Audit`). The
  task edit form cannot set a verdict: its Review Status field is read-only
  and its save drops `review_status`, so every verdict comes through
  `Kanban.Reviews`.
- **An approval's events report only a committed approval.** The approval
  completes the task inside `Kanban.Reviews`' transaction, so
  `task.completed` is held back with the goal events by
  `Kanban.Telemetry.AfterCommit.after_commit/1`, emitted only once the review
  has committed, and dropped if it rolls back or is refused. Its handler never
  runs inside that transaction. After the commit the events arrive in a fixed
  order: `task.completed` first, then the events the completion caused in the
  order it caused them (`goal.grace_window_scheduled` when the task was its
  goal's last child, `task.unblocked` for each dependent it unblocked, then
  `goal.completed`), and last `review_approved`. A rolled-back or refused
  approval emits none of them.
  An API completion, `mark_done` and an API `mark_reviewed` run no
  transaction of their own around it, so they still emit `task.completed`
  straight away, once. Only that review transaction is waited for: were
  `approve_review/3` itself called inside an outer transaction, the events
  would be emitted when the review's own transaction returned, before the
  outer one committed. Nothing calls it that way today.
- **`comment_created` never carries the comment text.** `user_id` is the
  author and `by_agent` is `true` when an agent wrote it.
- **Not covered.** Bulk moves, assignments and labels from
  `Kanban.Tasks.BulkActions`, automatic goal repositioning, the automatic
  deletion of an empty parent goal, the sibling position shifts after a
  delete, cascaded children, and comment edits and deletions emit none of
  these events.

### User, session and administrator events

W2338 added these. They are declared in
`Kanban.Telemetry.Catalog.UserEvents` (`lib/kanban/telemetry/catalog/user_events.ex`).
The account and administrator events are emitted by
`Kanban.Accounts.UserTelemetry`, and the two session events by
`KanbanWeb.UserAuth`, next to the legacy `[:kanban, :user, :login]`. Each is
emitted only after its change has been saved, so a refused, invalid or
rolled-back change emits nothing. Every event measures `count: 1`, except
`sessions_revoked`, whose `count` is the number of tokens revoked.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :user, :logged_out]` | `user_id` | `KanbanWeb.UserAuth.log_out_user/1` |
| `[:kanban, :user, :sessions_revoked]` | `user_id` | `KanbanWeb.UserAuth.disconnect_sessions/1` |
| `[:kanban, :user, :password_changed]` | `user_id` | `Kanban.Accounts.update_user_password/2` |
| `[:kanban, :user, :password_reset_completed]` | `user_id` | `Kanban.Accounts.reset_user_password/2` |
| `[:kanban, :user, :email_change_requested]` | `user_id` | `Kanban.Accounts.deliver_user_update_email_instructions/3` |
| `[:kanban, :user, :email_changed]` | `user_id` | `Kanban.Accounts.update_user_email/2` |
| `[:kanban, :user, :confirmed]` | `user_id` | `Kanban.Accounts.confirm_user/1` |
| `[:kanban, :user, :name_changed]` | `user_id` | `Kanban.Accounts.update_user_name/2` |
| `[:kanban, :user, :type_changed]` | `user_id`, `from_type`, `to_type` | `Kanban.Accounts.update_user_type/2` |
| `[:kanban, :user, :disabled]` | `user_id`, `actor_user_id` | `Kanban.Accounts.disable_user/2` |
| `[:kanban, :user, :enabled]` | `user_id`, `actor_user_id` | `Kanban.Accounts.enable_user/2` |
| `[:kanban, :user, :deleted]` | `user_id`, `actor_user_id` | `Kanban.Accounts.delete_user/2` |

- **Ids and user types only.** No event carries an email address (old or
  new), a name, a password or a token value. The two email events carry only
  `user_id`.
- **A save that changes nothing emits nothing.** `name_changed` needs a new
  name and `type_changed` a new type. `disabled` fires only for an enabled
  user and `enabled` only for a disabled one, so disabling a disabled user
  again emits nothing.
- **Administrator actions carry `actor_user_id`.** `disabled`, `enabled` and
  `deleted` name the administrator. `type_changed` carries no
  `actor_user_id`, because `update_user_type/2` is not given one. Outside the
  tests, the only caller under `lib/` is a mix task.
- **`logged_out` without a session.** Signing out when nobody is signed in
  still emits `logged_out`, without a `user_id`.
- **`sessions_revoked` counts every token.** A password change or reset
  deletes all of the user's tokens (sessions and outstanding email links) and
  then disconnects them; `count` is that number and may be 0. `user_id` is
  left out when no token names a user.
- **Account deletions are audited.** `delete_user/2` also records the
  `:user_deleted` audit event on success and `:user_delete_refused` on every
  refusal, whose `reason` is `unauthorized`, `cannot_delete_self`,
  `user_has_boards`, `last_admin`, `last_org_admin`, `owns_shared_board`,
  `personal_workspace_has_boards` or `not_found`. `owns_shared_board` refuses
  a disabled account an Organization manages while it still owns a board
  that other people are members of. `not_found` means such an account was
  deleted, or was no longer disabled and managed, by the time the deletion
  locked it. Each
  carries the acting user as `user_id` and the target account as
  `member_user_id`, ids only. Both are written after the deletion's
  transaction returns, so a rollback cannot erase a refusal.
  `[:kanban, :user, :deleted]` itself still fires only on success.
- **Not covered.** Login failures are already recorded by the audit log, and
  no audit row is added for disabling or enabling a user.

### Notification, email delivery, digest, delivery target and message events

W2342 added these, and W2416 the two service announcement events. They are
declared in three catalog modules:
`Kanban.Telemetry.Catalog.NotificationEvents`
(`lib/kanban/telemetry/catalog/notification_events.ex`) for notifications,
email delivery, the weekly digest and service announcements, `Kanban.Telemetry.Catalog.TargetEvents`
(`lib/kanban/telemetry/catalog/target_events.ex`) for delivery targets and
programs, and
`Kanban.Telemetry.Catalog.MessageEvents`
(`lib/kanban/telemetry/catalog/message_events.ex`) for admin broadcast
messages. They are emitted by `Kanban.Notifications.NotificationTelemetry`,
`Kanban.Targets.TargetTelemetry`, `Kanban.Programs.ProgramTelemetry` and
`Kanban.Messages.MessageTelemetry`, each
only after its change has been saved, or after the mailer has answered, so a
refused or invalid change emits nothing. Every event measures `count: 1`,
except `all_read` and the two `fanout_completed` events, whose `count` is the
number of notifications marked read, digest recipients or announcement jobs
added, and may be 0.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :notification, :created]` | `notification_id`, `user_id`, `event_type`, `board_id`, `in_app` | `Kanban.Notifications.notify/3`, once per saved row |
| `[:kanban, :notification, :read]` | `notification_id`, `user_id`, `event_type` | `Kanban.Notifications.mark_read/2` |
| `[:kanban, :notification, :all_read]` | `user_id` | `Kanban.Notifications.mark_all_read/1` |
| `[:kanban, :notification, :preference_updated]` | `user_id`, `event_type`, `in_app`, `mail` | `Kanban.Notifications.update_preference/3` |
| `[:kanban, :notification, :unsubscribed]` | `user_id`, `event_type` | `Kanban.Notifications.unsubscribe/2` |
| `[:kanban, :notification, :email_sent]` | `notification_id`, `user_id`, `event_type` | `Kanban.Notifications.EmailWorker` |
| `[:kanban, :notification, :email_skipped]` | `notification_id`, `reason` | `Kanban.Notifications.EmailWorker` |
| `[:kanban, :notification, :email_failed]` | `notification_id`, `user_id`, `event_type`, `error` | `Kanban.Notifications.EmailWorker` |
| `[:kanban, :digest, :sent]` | `user_id`, `week` | `Kanban.Notifications.DigestWorker` |
| `[:kanban, :digest, :fanout_completed]` | `week` | `Kanban.Notifications.DigestFanoutWorker` |
| `[:kanban, :announcement, :email_sent]` | `user_id`, `announcement` | `Kanban.Notifications.AnnouncementWorker` |
| `[:kanban, :announcement, :fanout_completed]` | `announcement` | `Kanban.Notifications.Announcement.fan_out/2` |
| `[:kanban, :target, :created]` | `target_id`, `actor_user_id` | `Kanban.Targets.create_target/2` |
| `[:kanban, :target, :updated]` | `target_id`, `actor_user_id`, `fields` | `Kanban.Targets.update_target/3` |
| `[:kanban, :target, :archived]` | `target_id`, `actor_user_id` | `Kanban.Targets.archive_target/2` |
| `[:kanban, :target, :unarchived]` | `target_id`, `actor_user_id` | `Kanban.Targets.unarchive_target/2` |
| `[:kanban, :target, :goal_assigned]` | `target_id`, `goal_id`, `board_id`, `actor_user_id` | `Kanban.Targets.assign_goal/3` |
| `[:kanban, :target, :goal_unassigned]` | `target_id`, `goal_id`, `board_id`, `actor_user_id` | `Kanban.Targets.unassign_goal/2` |
| `[:kanban, :target, :status_changed]` | `target_id`, `from_status`, `to_status` | `Kanban.Targets.record_observed_status/3` |
| `[:kanban, :target, :dependency_added]` | `target_id`, `predecessor_id`, `actor_user_id` | `Kanban.Targets.add_dependency/3` |
| `[:kanban, :target, :dependency_removed]` | `target_id`, `predecessor_id`, `actor_user_id` | `Kanban.Targets.remove_dependency/3` |
| `[:kanban, :program, :created]` | `program_id`, `actor_user_id` | `Kanban.Programs.create_program/2` |
| `[:kanban, :program, :updated]` | `program_id`, `actor_user_id`, `fields` | `Kanban.Programs.update_program/3` |
| `[:kanban, :program, :target_assigned]` | `program_id`, `target_id`, `actor_user_id` | `Kanban.Programs.assign_target/3` |
| `[:kanban, :program, :target_unassigned]` | `program_id`, `target_id`, `actor_user_id` | `Kanban.Programs.unassign_target/2`, `Kanban.Programs.leave_program/2` |
| `[:kanban, :message, :created]` | `message_id`, `sender_user_id` | `Kanban.Messages.create_message/2` |
| `[:kanban, :message, :deleted]` | `message_id`, `sender_user_id` | `Kanban.Messages.delete_message/1` |
| `[:kanban, :message, :dismissed]` | `message_id`, `user_id` | `Kanban.Messages.dismiss_message/2` |

- **Ids, event types and counts only.** No event carries an email address, a
  notification's title or body, a message's title or body, a target's or program's name or
  description, or a raw mailer error. `mail` is the saved email flag of a
  preference, a boolean.
- **Email delivery has three outcomes.** `email_sent` fires once the mailer
  has accepted the email. `email_skipped` fires when the job sends nothing,
  with `reason` `:not_found`, `:already_emailed`, `:user_disabled`,
  `:user_unconfirmed`, `:not_a_member`, `:unsubscribed` or `:plan_locked`. The
  job reads the recipient's email preference again before sending, so turning
  email off after a job was queued skips it with `:unsubscribed`. While paid
  plans are enforced it also checks the plan again: a notification on a free
  board, or a board-less one whose user has no paid access, is skipped with
  `:plan_locked`, which covers jobs queued before enforcement was switched on.
  `email_failed` fires once per failed attempt, so a job Oban retries can emit
  it more than once;
  `error` is the bounded failure kind from `EmailWorker.failure_kind/1`,
  because SMTP replies often echo the recipient address.
- **A save that changes nothing emits nothing.** `read` needs an unread
  notification, `preference_updated` a changed flag, `updated` a changed field
  (`fields` lists the names, never the values), `archived` an active target,
  `unarchived` an archived one, `goal_assigned` a new target for the goal,
  `goal_unassigned` a goal that had one, and `dismissed` a first dismissal.
- **`status_changed` fires only on a change.** The hourly sweep records a
  target's status only when it differs from the stored watermark, and the
  event fires only when that write lands, including a silent move back to
  `:on_track` or `:complete`. `from_status` is `nil` on the first
  observation. A stale write from an overlapping sweep emits nothing.
- **An unsubscribe link emits two events.** It saves the preference through
  `update_preference/3`, so `preference_updated` fires when email was on, and
  `unsubscribed` fires every time the link is used. `user_id` comes from the
  verified link.
- **Delivery targets have no board.** A target spans boards, so only
  `goal_assigned` and `goal_unassigned` carry a `board_id`, the goal's.
  Creating, editing and archiving are owner-only, so `actor_user_id` is the
  owner.
- **Dependency events name both ends by id.** `dependency_added` and
  `dependency_removed` carry the dependent as `target_id` and the target it
  waits for as `predecessor_id`. Only the dependent's owner may change its
  dependencies, so `actor_user_id` is that owner. A refused add (a cycle, a
  duplicate, an archived target or the 20-predecessor cap) and removing a
  missing edge emit nothing.
- **Programs have no board either.** A program is visible through its member
  targets, so no program event carries a `board_id`. Creating, editing and
  changing membership are owner-only, so `actor_user_id` is the program's
  owner, except when a target's own owner takes it out of a program
  (`leave_program/2`), where `actor_user_id` is the target's owner. `target_assigned` needs a target that was not already in the
  program, and `target_unassigned` a target that was in one; a refused
  assign (the target is in another program) emits nothing.
- **`created` follows `notify/3`'s own transaction.** `notify/3` is meant to
  be called after the change that triggers it has committed; a caller that
  runs it inside an outer transaction that later rolls back will already have
  emitted `created`.
- **Announcements are service notices.** `Kanban.Release.send_launch_announcement/1`
  enqueues one job per confirmed, enabled user, whatever their notification
  preferences or plan. `announcement` is the announcement key, such as
  `"organizations-launch"`, never the email's text. `fanout_completed` counts
  the jobs a run added, so running it again reports 0; a dry run emits
  nothing. It is only stored when the send runs inside the app, for example
  under `bin/kanban rpc`: under `bin/kanban eval` no telemetry handler is
  attached, so the counts the release function returns are the record.
  Announcement skips and delivery failures emit no event.
- **Not covered.** A recipient whose email preference is already off when
  the notification is created gets no email job, so no email event fires for
  them. Digest skips and digest delivery failures emit no event. The status
  sweep emits no event of its own for the owner notification it sends beyond
  `target.status_changed`; that notification reports through
  `notification.created` and the email events like any other.

### Goal, dependency and after_goal events

W2341 added these. They are declared in
`Kanban.Telemetry.Catalog.GoalEvents` (`lib/kanban/telemetry/catalog/goal_events.ex`)
and emitted by `Kanban.Tasks.GoalTelemetry`. Each is emitted only after its
change has committed, so a refused, invalid or rolled-back change emits
nothing. Every event measures `count: 1`.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :task, :unblocked]` | `task_id`, `board_id` | `Kanban.Tasks.Dependencies.unblock_dependent_tasks/2`, once per dependent that is no longer blocked |
| `[:kanban, :goal, :completed]` | `goal_id`, `board_id` | `Kanban.Tasks.AgentWorkflow.Completion` (API completion) and `Kanban.Tasks.AgentWorkflow.Review` (`mark_reviewed` and approvals in the review queue), from the id `Kanban.Tasks.GoalCompletion.finalize_child/2` returns |
| `[:kanban, :goal, :promoted_to_ready]` | `goal_id`, `board_id` | `Kanban.Tasks.Goals.promote_goal_to_ready/2`; also measures `task_count` |
| `[:kanban, :goal, :after_goal_succeeded]` | `goal_id`, `board_id`, `source` | `Kanban.Tasks.Goals.mark_after_goal_succeeded_and_promote/2` and `Kanban.Tasks.Goals.promote_after_grace_window/2`; also measures `duration_ms` for an agent report |
| `[:kanban, :goal, :after_goal_failed]` | `goal_id`, `board_id`, `exit_code` | `Kanban.Tasks.Goals.record_after_goal_failure/2`; also measures `duration_ms` |
| `[:kanban, :goal, :grace_window_scheduled]` | `goal_id`, `board_id` | `Kanban.AfterGoal.schedule_grace_window/1`; also measures `grace_window_ms` |
| `[:kanban, :goal, :grace_window_expired]` | `goal_id`, `board_id` | `Kanban.Tasks.Goals.promote_after_grace_window/2`, when `Kanban.AfterGoal.GraceWorker` moves a pending goal no agent has reported on to Done |
| `[:kanban, :goal, :manually_closed]` | `goal_id`, `board_id`, `actor_user_id` | `Kanban.Tasks.FailedGoalFinish.finish/3`, when a person marks a goal as finished after its `after_goal` hook failed |
| `[:kanban, :goal, :reassigned]` | `goal_id`, `board_id`, `actor_user_id`, `assigned_to_id` | `Kanban.Tasks.Interventions.reassign_goal_unstarted/3` |
| `[:kanban, :goal, :reprioritized]` | `goal_id`, `board_id`, `actor_user_id`, `priority` | `Kanban.Tasks.Interventions.reprioritize_goal_unstarted/3` |
| `[:kanban, :goal, :reassignment_undone]` | `goal_id`, `board_id`, `actor_user_id` | `Kanban.Tasks.Interventions.undo_reassignment/3` |
| `[:kanban, :goal, :reprioritization_undone]` | `goal_id`, `board_id`, `actor_user_id` | `Kanban.Tasks.Interventions.undo_reprioritization/3` |

- **`goal.completed` fires once per goal, after the commit.** It fires when a
  completion of the goal's last child first moves the goal's
  `after_goal_status` from `nil` to `:pending`, a change that happens at most
  once per goal, so a re-opened and re-completed child does not fire it again.
  The agent workflow emits it after its own transaction commits. An approval
  in the review queue runs that workflow inside `Kanban.Reviews`' transaction,
  which wraps it in `Kanban.Telemetry.AfterCommit.after_commit/1` (also
  reachable as `GoalTelemetry.after_commit/1`): `goal.completed`,
  `task.unblocked`, `grace_window_scheduled` and the child's `task.completed`
  are held back and emitted only once the review has committed, and dropped
  if it rolls back. Outside
  that wrapper, `goal.completed` is never emitted while a transaction is
  open. An API completion of the last child therefore emits both
  `task.completed` and `goal.completed`. The goal itself reaches Done later,
  which `after_goal_succeeded` reports.
- **after_goal output is never sent.** A project's after_goal hook can print
  anything, including secrets. `after_goal_failed` carries only the exit code
  (`nil` when it is not an integer) and the reported `duration_ms`.
  `after_goal_succeeded` has `source` `:agent` for an agent report, measuring
  its `duration_ms` when it is an integer, or `:grace_worker` when the grace
  window expired. A duplicate report for a goal already in Done emits nothing.
- **A dependent that is still blocked emits nothing.** `task.unblocked` fires
  only for a dependent whose last incomplete dependency was just completed.
- **`promoted_to_ready` needs a move.** It fires only when at least one task
  moved to Ready, and `task_count` counts them, the goal included.
- **`grace_window_expired` fires only when the worker promotes the goal.** It
  is emitted beside the worker's `after_goal_succeeded`, so a goal the agent
  already reported on, or one that is missing, emits nothing, and neither
  does a worker run that loses the race to an agent report.
- **A goal a person closed is not a hook success.** `manually_closed` is
  emitted instead of `after_goal_succeeded`. It has no duration, because no
  hook ran, and `actor_user_id` is the person who closed the goal.
- **Intervention counts leave out the goal.** `moved_count` counts the
  children changed or restored and `skipped_count` the claimed children (or,
  for an undo, the children that could no longer be restored).
  `actor_user_id` is the user who intervened.
- **Not covered.** A goal whose last child is dragged into Done on the board,
  or completed through the deprecated `mark_done/2`, emits no
  `goal.completed`. Recomputing a task's blocking status after its
  dependencies are edited emits no `task.unblocked`.

### Organization events

W2390 added `created` and `updated`, W2391 added `member_added` and
`member_removed`, W2392 added `account_created` to `member_added`, W2396
added the three workspace events, and W2218 lets an org-admin cause
`member_removed`. They are declared in
`Kanban.Telemetry.Catalog.OrganizationEvents` (`lib/kanban/telemetry/catalog/organization_events.ex`)
and emitted by `Kanban.Organizations.OrganizationTelemetry`. Each is emitted
only after its change has committed, so a refused, invalid or rolled-back
change emits nothing. Every event measures `count: 1`.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :organization, :created]` | `organization_id`, `actor_user_id` | `Kanban.Organizations.create_organization/2` |
| `[:kanban, :organization, :updated]` | `organization_id`, `actor_user_id`, `fields` | `Kanban.Organizations.update_organization/3`, only when at least one field changed |
| `[:kanban, :organization, :member_added]` | `organization_id`, `user_id`, `role`, `actor_user_id`, `account_created` | `Kanban.Organizations.add_member/3`, `appoint_org_admin/3` and `appoint_org_admin_by_email/4`, only when a membership was created |
| `[:kanban, :organization, :member_removed]` | `organization_id`, `user_id`, `role`, `actor_user_id` | `Kanban.Organizations.remove_org_admin/3` and `Kanban.Organizations.MemberRemoval.remove_member/3` |
| `[:kanban, :organization, :workspace_created]` | `organization_id`, `workspace_id` | `Kanban.Organizations.OrgWorkspaces.create_workspace/3` |
| `[:kanban, :organization, :workspace_renamed]` | `organization_id`, `workspace_id` | `Kanban.Organizations.OrgWorkspaces.rename_workspace/3`, only when the name changed |
| `[:kanban, :organization, :workspace_archived]` | `organization_id`, `workspace_id` | `Kanban.Organizations.OrgWorkspaces.archive_workspace/2`, once the archive has committed |

- **Who causes them.** Only an enabled site admin creates or edits an
  Organization, or appoints or removes an org-admin, and `actor_user_id` is
  that site admin. `add_member/3` is the internal function invitation
  acceptance calls; its `actor_user_id` is the joining user. An enabled
  org-admin removing an ordinary member from their own Organization in the
  org console (`MemberRemoval.remove_member/3`) emits `member_removed` with
  `role: :member` and the org-admin as `actor_user_id`; it never removes an
  org-admin.
- **`member_added` reports new memberships only.** Promoting a member to
  org-admin, or adding someone who is already in the Organization, emits no
  `member_added`; a promotion is recorded by the `:org_admin_appointed` audit
  event below. `user_id` is the member and `role` is `:member` or
  `:org_admin`; on `member_removed` it is the role the member held.
- **They can wait for an outer commit.** The membership events go through
  `Kanban.Telemetry.AfterCommit.defer/2`, so a caller that wraps its own
  transaction in `Kanban.Telemetry.AfterCommit.after_commit/1` holds them,
  and their audit rows, until that transaction commits.
- **No personal data.** An Organization's name, address and contact name,
  phone and email never appear in the metadata. `fields` lists the changed
  field names, never their values.
- **Audit events.** `:organization_created` and `:organization_updated` go
  through `Kanban.AuditLog.event/2` with `organization_id`, and the site admin
  as `user_id`. Appointing a new or promoted org-admin records
  `:org_admin_appointed`, and removing one records `:org_admin_removed`, each
  with `organization_id`, the site admin as `user_id` and the org-admin as
  `member_user_id`. `:org_admin_appointed` also carries `account_created`.
  An org-admin removing an ordinary member records `:org_member_removed`
  with `organization_id`, the org-admin as `user_id` and the removed user as
  `member_user_id`. A refused removal (not an org-admin, an org-admin as the
  target, or a user outside the Organization) emits and records nothing.
  Accepting a workspace invitation (`Kanban.Workspaces.Invitations.accept/2`)
  that creates the invitee's Organization membership records
  `:org_member_added` with `organization_id`, the joining user as both
  `user_id` and `member_user_id`, and `invitation_id`; it never carries the
  invited email address or the token. It is recorded only once the acceptance
  has committed, and not at all when the invitee already belonged to the
  Organization or the acceptance was refused.
  An org-admin downloading their Organization's audit log records
  `:org_audit_log_exported` with `organization_id`, the org-admin as
  `user_id`, `truncated`, a boolean that is `true` when the export's row
  cap cut the file, and `signed`, a boolean that is `true` for a signed zip
  (`?signed=true`) and `false` for a plain CSV or JSON file. A signed export
  also carries `key_id`, the id of the key that signed it, and `sha256`, the
  SHA-256 of the CSV or JSON file inside the zip, which equals `file.sha256`
  in the zip's manifest; an unsigned export carries neither. `format` is the
  file's format, `csv` or `json`, for both. The unsigned export records the
  event before it reads any row, with `truncated` from a count taken then.
  The signed export records it after the zip is built and before the first
  byte is sent, with `truncated` as the build saw it, so a signed file never
  holds its own event. A signed request made while the instance has no
  signing key, and a signed export whose build fails, record nothing. A
  download refused by the per-org-admin export limit, which signed and
  unsigned exports share,
  records nothing here; it emits `[:kanban, :rate_limit, :denied]` with
  `surface: :org_audit_export`. An audit event whose `organization_id` is a
  positive integer naming an existing Organization also stores it in the
  `audit_events.organization_id` column, which scopes the org-admin audit log
  at `/org/audit`; an out-of-range or stale id stays in the metadata only.
- **`account_created` marks a provisioned account.** It is `true` on
  `member_added` and `:org_admin_appointed` only when
  `appoint_org_admin_by_email/4` created the appointee's account in the same
  transaction, and `false` otherwise, including every `add_member/3` join.
  The registration event, `member_added` and the audit row for a provisioned
  account wait for that transaction to commit; neither the event nor the
  audit row carries the password or a token.
- **Workspace events.** An org-admin creating, renaming or archiving one of
  their Organization's workspaces in the org console emits the matching
  `workspace_*` event and records `:org_workspace_created`,
  `:org_workspace_renamed` or `:org_workspace_archived` with
  `organization_id`, `workspace_id` and the org-admin as `user_id`. The
  telemetry events carry the two ids only; the workspace name is never in
  either. A refused change (not an org-admin, a workspace outside the
  Organization, a personal or archived workspace, or an archive refused while
  the workspace holds boards) and an invalid name emit and record nothing.

### Plan events

W2399 added the paid-plan refusal event and W2404 added the locked-feature
click. Both are declared in `Kanban.Telemetry.Catalog.PlanEvents`
(`lib/kanban/telemetry/catalog/plan_events.ex`) and measure `count: 1`.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :plan, :feature_refused]` | `feature`, `surface` | `Kanban.Plans.check_board/3`, `check_user/3` and `check_workspace/3`, only when they refuse |
| `[:kanban, :plan, :locked_feature_clicked]` | `feature` | `KanbanWeb.LockedFeatureController`, when a signed-in user follows a locked feature's prompt |

- **When it fires.** Only when plans are enforced and the board, user or
  workspace is on the free plan, so nothing is emitted while
  `:plans_enforced` is off. An allowed check emits nothing.
- **What it carries.** `feature` is one of `Kanban.Plans.features/0`
  (`:notifications`, `:audit`, `:sso`, `:workspaces`, `:bulk_actions`,
  `:integrations`, `:telemetry`, `:mcp`, `:attachments`, `:mobile_app` or
  `:imports`) and `surface` is the entry point that refused it:
  `:live_view`, `:controller`, `:rest`, `:mcp`, `:oban`, `:context` or
  `:channel` (a join of the app's `me:inbox` or `me:agents` channel, or a rebuild of one after the person's plan stopped
  including the app). Both are tags. The board, the user and the
  request are never sent.
- **A bad label raises instead.** A feature or surface outside those sets
  raises `ArgumentError` in `Kanban.Plans` before anything is emitted, with
  enforcement on or off, so an unknown value never reaches a handler.
- **`feature_refused` is not persisted.** A free user can trigger a refusal
  at will, so the event is charted but never stored in `metrics_events`.
- **`locked_feature_clicked` counts demand.** `KanbanWeb.LockedFeature` links
  every Available to organizations prompt to `GET /locked/:feature`. The
  controller matches the name against `Kanban.Plans.parse_feature/1`, emits
  the event with only `feature` (a tag), and redirects to `/pricing#contact`.
  An unknown feature redirects to `/pricing` and emits nothing, and a
  signed-out visitor is sent to log in first. The user is never sent.
- **`locked_feature_clicked` is persisted, so it counts demand, not
  requests.** Only signed-in users reach it. `Kanban.Plans.LockedFeatureClicks`
  counts each user at most once per feature in any 7 days, and a request the
  browser marks as cross-site (`Sec-Fetch-Site` of `cross-site` or
  `same-site`) is not counted, so a third-party page cannot record clicks
  through a visitor's session. Nothing is counted while paid-plan enforcement
  is off, since no prompt is shown then and a visit can only be a typed URL.
  In every case the redirect still happens. A row
  is therefore one user wanting one feature in a week, so a weekly count is
  close to the number of distinct users who asked for it. The last counted
  click per user and feature is kept in the `locked_feature_clicks` table, so
  the limit holds across restarts, deploys and machines. Read weekly clicks
  per feature from the stored rows:

  ```sql
  SELECT date_trunc('week', recorded_at) AS week,
         metadata->>'feature' AS feature,
         count(*) AS clicks
  FROM metrics_events
  WHERE metric_name = 'kanban.plan.locked_feature_clicked.count'
  GROUP BY 1, 2
  ORDER BY 1, 2;
  ```

### Attachment events

W2508 added these. They are declared in
`Kanban.Telemetry.Catalog.AttachmentEvents`
(`lib/kanban/telemetry/catalog/attachment_events.ex`) and emitted by the
attachments context, `Kanban.Attachments`, except `blob_cleanup_completed`,
which `Kanban.Attachments.BlobCleanupWorker` emits. The board UI (uploads, deletes,
and the `/attachments/:id/download` and `/preview` routes) calls it, so it
produces these events; the REST API and MCP are not wired to it yet. A file
removed with its comment, task or board goes through the database cascade
and emits no `deleted` event. The first four measure `count: 1`;
`uploaded`, `downloaded` and `deleted` also measure the file's `byte_size`.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :attachment, :uploaded]` | `attachment_id`, `task_id`, `board_id`, `comment_id`, `user_id`, `rewrite_id`, `source` | `Kanban.Attachments.create_attachment/4`, `store_rewrite_file/3`, `copy_rewrite_file/2` and `import_attachment/4`, after the row is inserted |
| `[:kanban, :attachment, :upload_refused]` | `reason`, `source`, `task_id`, `board_id`, `user_id`, `rewrite_id` | `Kanban.Attachments.create_attachment/4`, `store_rewrite_file/3`, `copy_rewrite_file/2` and `import_attachment/4`, when a limit, the file or storage refuses the upload |
| `[:kanban, :attachment, :downloaded]` | `attachment_id`, `task_id`, `board_id`, `user_id`, `via` | `Kanban.Attachments.fetch_for_download/3`, once the download, preview or `HEAD` is authorized |
| `[:kanban, :attachment, :deleted]` | `attachment_id`, `task_id`, `board_id`, `user_id` | `Kanban.Attachments.delete_attachment/2`, after the row is deleted |
| `[:kanban, :attachment, :blob_cleanup_completed]` | none | `Kanban.Attachments.BlobCleanupWorker`, once per run |

- **Ids, sizes and reason codes only.** The filename, the file's contents and
  its sha256 are never sent, in telemetry or in the audit event below.
- **`reason` is a closed set.** `upload_refused` carries one of `:too_large`,
  `:type_not_allowed`, `:type_mismatch`, `:empty`, `:too_many_files`,
  `:quota_exceeded` or `:storage_unavailable`, or `:invalid_file` for a file
  refused for anything else, such as a name that is blank or only dots and
  slashes (the caller gets the changeset). It is a tag. An upload refused
  because the caller is not a member or lacks the right, or because the temp
  file cannot be read, emits nothing. So does an import job's copy of a file
  that another attempt has put on the same task by then, whatever stopped this
  one: a full task, a used-up quota or a failing store, for example.
- **A refusal is counted per try, not per file.** The job that copies a
  rewrite's files onto their tasks tries a refused file again on every later
  attempt, and again within one attempt after another copy may have made room.
  Each try emits its own `upload_refused`, or its own
  `[:kanban, :plan, :feature_refused]` when the plan refuses it, even if a
  later try succeeds.
- **Plan refusals are not upload refusals.** While plans are enforced, every
  `Kanban.Attachments` function refuses a free board through
  `Kanban.Plans.check_board/3`, which emits `[:kanban, :plan, :feature_refused]`
  with `feature: :attachments` and `surface: :context`; `upload_refused` is not
  emitted for it.
- **`source` says where the file came from.** It is `:upload` for a person's
  upload, and `:rewrite` for a source file that a Jira import's rewrite holds,
  whose events carry `rewrite_id` and `board_id` and no task, comment, user or
  attachment id. It is `:import` for a source file copied onto a task after its
  rewrite is signed off (`copy_rewrite_file/2`) and for a file copied from Jira
  onto an imported task (`import_attachment/4`), whose events carry no
  `user_id`: the file's uploader is the matched Jira author, who did not act in
  Stride. It is a tag on `uploaded` and `upload_refused`.
- **`via` separates downloads from previews.** The download route
  sends `:download` and the preview route `:preview`, so every thumbnail and
  lightbox image a task shows is a `:preview`, not a download. A `HEAD` on
  either route sends `:head`: it gets the headers only and reads at most one
  chunk of the file. It is a tag on `downloaded`. `byte_size` is the file's
  recorded size, not the bytes delivered, and a preview is the full original
  file.
- **`user_id` is the actor.** On `uploaded` and `upload_refused` it is the
  uploader, on `downloaded` the member who downloads, and on `deleted` the
  person who deleted the file. A `:rewrite` event has none: the file's Jira
  author did not act here. `comment_id` is `nil` for a task-level file.
- **`blob_cleanup_completed` counts a cleanup run.** It carries no metadata;
  its measurements are the run's tombstone counts: `deleted`, `in_use`,
  `invalid`, `failed`, `skipped`, `deferred` and `left`, the tombstones still
  due when the run ended. A `left` that grows from run to run means blobs
  are not being removed, for example because the store keeps refusing
  deletes. Its first metric, `kanban.attachment.blob_cleanup_completed.left`,
  is stored, one row per run (every 15 minutes), so the backlog can be read
  back over time; its `deleted`, `failed` and `invalid` sums are live only.
- **The other four are not persisted.** They are charted live only.
- **Other side effects.** A create or delete also broadcasts
  `{Kanban.Attachments, :attachment_changed, %{task_id: _, board_id: _}}` on
  `"board:<board_id>"`, counted by `[:kanban, :pubsub, :broadcast]` with
  `event: :attachment_changed`. A board owner deleting someone else's file
  records the `:attachment_deleted_by_owner` [audit event](#audit-events), with
  ids only. On a board in an Organization it carries that `organization_id`,
  so the row is listed in the Organization's audit log.

### Audit log streaming events

These are declared in `Kanban.Telemetry.Catalog.AuditStreamEvents`
(`lib/kanban/telemetry/catalog/audit_stream_events.ex`) and emitted while
audit log streaming sends an Organization's audit events to its
destinations. [Audit Log Streaming](audit-log-streaming.md) describes the
feature. A test event, sent when the destination form is saved or from the
destination list, emits none of them.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :audit_stream, :batch_delivered]` | `kind` | `Kanban.AuditStream.Send`, when a destination accepts a batch |
| `[:kanban, :audit_stream, :batch_failed]` | `kind`, `outcome` | `Kanban.AuditStream.Send`, when a destination does not accept a batch |
| `[:kanban, :audit_stream, :lag_measured]` | `kind` | `Kanban.AuditStream.Scheduler`, the minute sweep |
| `[:kanban, :audit_stream, :gap_recorded]` | `kind`, `reason` | `Kanban.AuditStream.Gaps.emit_recorded/1`, once the gap is committed |

- **No identity in metadata.** None of them carries an Organization id, a
  destination id, a URL, a host, the destination's name or an email:
  telemetry can leave the app, and which Organization streams where must not
  reach a dashboard. `kind` is the destination's type, `:splunk_hec`,
  `:datadog` or `:https`. All three keys come from fixed sets and are tags.
- **`batch_delivered` measures the batch.** `count` is 1, `events` the number
  of events in the batch, `bytes` their size as JSON before compression, one
  separator each (the events alone, not the adapter's entry or envelope around
  them, so it does not follow a tag, service or format change) and `duration_ms` how long the request
  took.
- **`outcome` is a closed set.** `batch_failed` carries `:retry` (a failure
  that will be retried), `:rejected` (a rejected batch, or one refused as too
  large and halved), `:unauthorized` (credentials refused), `:config_error`
  (a Splunk setting problem) or `:blocked` (a URL whose address Stride may
  not send to). It is the class of the attempt, never the destination's
  answer. `duration_ms` is how long the attempt took.
- **`lag_measured` is what "Behind by" shows, over time.** The sweep measures
  each enabled destination at most once every 15 minutes, including one that
  needs attention but not a paused one. That holds however many sweeps run,
  on however many nodes: each claims the destination's 15-minute slot on its
  cursor before it measures, and a slot already claimed is not measured
  again. Its three measurements are:
  `lag_seconds`, the age in seconds of the destination's oldest event not yet
  delivered, or 0 when nothing is waiting; `events_waiting`, how many events
  are waiting, held ones included; and `events_above_horizon`, how many of
  them were committed too recently to send safely, because a transaction that
  started before them is still running on the database server. A held
  horizon therefore shows as a growing `events_above_horizon` and
  `lag_seconds` rather than as 0.
- **`gap_recorded` counts a loss.** `count` is 1 and `events` the number of
  events the destination will never receive. `reason` is `:retention`,
  `:too_old` (Datadog's 17-hour limit) or `:database_move`. A gap is also
  recorded as the `audit_stream_gap` [audit event](#audit-events), which the
  Organization's destinations receive.
- **Only `lag_measured` is stored.** Its first metric,
  `kanban.audit_stream.lag_measured.lag_seconds`, gets one row per
  measurement (see [Which metrics are stored](#which-metrics-are-stored)).
  The other three are charted live only.

### Mobile app events

W2747 added the event for an outdated mobile app, and W2748 the device
sign-in and revocation events. They are declared in
`Kanban.Telemetry.Catalog.DeviceEvents`
(`lib/kanban/telemetry/catalog/device_events.ex`) and measure `count: 1`.

| Event | Metadata | Emitted by |
|---|---|---|
| `[:kanban, :api, :outdated_app_refused]` | `platform` | `KanbanWeb.Plugs.AppVersion`, when it answers `426 app_update_required` |
| `[:kanban, :device, :signed_in]` | `platform`, `device_class`, `redirect_kind` | `Kanban.Devices.CodeExchange`, once a code exchange has created a device and its tokens |
| `[:kanban, :device, :revoked]` | `platform`, `reason` | `Kanban.Devices.Revocation`, once a revocation commits |

- **When it fires.** Only when a request's `X-Stride-App` header parses and
  its version is below its platform's minimum
  (`config :kanban, :mobile_min_versions`, see
  [GET /api/me](api/get_me.md#the-version-header)). A missing or unparseable
  header emits nothing.
- **What it carries.** `platform` is the string `"ios"` or `"android"`,
  chosen from the parsed header, never the raw header, the version, a user
  or a device. It is not a tag.
- **It is not persisted.** The check runs before authentication, so anyone
  can trigger it; the event is charted but never stored in `metrics_events`.
- **Sign-in and revocation.** `signed_in` carries the platform, the device
  class and the redirect kind as strings. `redirect_kind` is `"https"` when
  the code was issued for the claimed HTTPS redirect URI and `"scheme"` for
  the legacy private-use scheme (W2963), never the URI, the code or the
  state; it is the event's only tag, so the scheme's retirement can see when
  no sign-in uses it any more. `revoked` carries the platform and the fixed
  `reason` atom: `:sign_out` (the app signed itself out, through
  `DELETE /api/me/devices/current` or `POST /oauth/revoke`), `:user` (the
  person revoked it through `DELETE /api/me/devices/:id` or on
  `/users/settings`), `:org_admin` (an Organization admin revoked it from the
  org console's Members section), `:reuse_detected` (an old refresh token,
  or an authorization code that was already redeemed, was presented again)
  `:password_changed` (the person reset or changed their password, which
  signs every device out) or `:account_disabled` (a site admin disabled the
  account, or SCIM deprovisioning did, which signs every device out for good).
  `reason` is its only tag. Neither carries the
  device's name, a token, a user or an id: the `:device_signed_in` and
  `:device_revoked` audit rows record who and which device, so neither event
  is persisted. A device that is already revoked emits nothing.

### App approval events

W2754 added the two events of the app's signed approval
([approve a review in the app](api/me_review_approval.md)). They are
declared in `Kanban.Telemetry.Catalog.ReviewEvents`
(`lib/kanban/telemetry/catalog/review_events.ex`), both emitted by
`Kanban.Reviews.Approval`, and measure `count: 1`.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :review, :phone_approval_refused]` | `count`, `files`, `changed_lines` | `task_id`, `board_id`, `device_class` | the approval challenge or the approval, when the large-change guard refuses a phone or a tablet |
| `[:kanban, :review, :approval_signature_rejected]` | `count` | `task_id`, `board_id`, `device_class`, `reason` | the approval, when its signature check refuses it |

- **What they carry.** `files` and `changed_lines` are the change size as
  `Kanban.Reviews.MobileGuard` counts it. The event keeps its name from when
  only a phone had a limit; `device_class` says which kind of device was
  refused. `reason` is `:missing`,
  `:invalid`, `:expired` or `:reused`, and is the only tag. Neither event
  carries the nonce, the signature or a key; the
  `:approval_limit_refused` and `:approval_signature_rejected` audit rows
  record the same refusals with the user and the device, and the first of them
  with the limits, who set each one and whether the device was checked.
- **Neither is persisted.** A signed-in device can cause either one at will,
  so both are charted live only.
- **The approval itself** is the existing `[:kanban, :task, :review_approved]`,
  emitted by `Kanban.Reviews.approve_review/3` once the approval commits.

### Decisions events

W2758 added the event the app's Now screen and review queue emit
([the decisions routes](api/me_decisions.md)). It is declared in
`Kanban.Telemetry.Catalog.DecisionEvents`
(`lib/kanban/telemetry/catalog/decision_events.ex`) and emitted by
`Kanban.Decisions` on every build.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :decisions, :built]` | `count`, `duration` | `source` | `Kanban.Decisions.build/2`, `build_with_summary/2` and `review_queue/2` |

- **What it carries.** `count` is the number of items waiting on the person
  before the 100-item cap, so it is summed rather than counted; `duration` is
  the whole build in native time units, the summary's roster read included.
  `source` is `:api` for `GET /api/me/decisions` and `GET /api/me/reviews`,
  `:channel` for the inbox channel, and `:push` for `Kanban.Push.PushWorker`'s
  open-decision check and badge, and is the only tag. It never carries
  a user, a board, a task or an item.
- **The domain is plural.** The event is named after the `Kanban.Decisions`
  context, as the design names it, rather than the singular noun the naming
  rule prefers. [`[:kanban, :decision, :acted_on]`](#decision-events) uses the
  singular.
- **It is not persisted.** A signed-in device can cause it at will, so it is
  charted live only.

### Decision events

W2773 added the event that measures how long a decision waits before a person
acts on it, the measure the native apps are judged by
(`docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md` §16, §23). It is declared in
`Kanban.Telemetry.Catalog.DecisionEvents`
(`lib/kanban/telemetry/catalog/decision_events.ex`) and emitted by
`Kanban.Decisions.ActedOn`.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :decision, :acted_on]` | `count`, `wait_seconds` | `kind`, `action`, `via`, `task_id`, `board_id` | `Kanban.Decisions.acted_on/3` and the review path, once the action commits |

- **What it carries.** `count` is `1`. `wait_seconds` is the whole seconds
  from the decision's `since`, as `Kanban.Decisions` lists it, to the action,
  never below 0. `kind` is the decision kind; `action` is `:approve` or
  `:request_changes` for a review, `:move` for a released task or an expired
  claim taken off the list, `:promote` for a move into Ready that fills an
  empty Ready column (`:ready_empty`), and `:reply` for a comment on a
  released task or a failed goal. `via` is `:web`, `:ios` or `:android`.
  `task_id` is left out for `:ready_empty`, which has no task.
- **First action only.** The first counted action records the decision's id
  and `since` in `decision_actions`, whose unique index lets exactly one
  action in. A later action on the same decision, by anyone, emits nothing,
  and of two first actions at once one emits. A decision that comes back
  starts waiting at a new `since` and counts again.
- **People only.** Only the web's LiveViews, the app's `/api/me` controllers
  and the review path pass a `via`. An agent's action never emits, and
  neither does a person's action on a decision an agent already resolved.
- **Not counted.** Moving a task in Review or a failed goal, which is not one
  of their decision's actions, and a reorder that leaves a decision in place.
  When the database refuses the `decision_actions` row after the action has
  committed, the count is dropped and a warning naming only the error's
  module is logged; the action itself still succeeds.
- **The domain is singular.** Unlike `[:kanban, :decisions, :built]`, it
  follows the naming rule's singular noun.
- **Its tags are `kind` and `via`.** `action` is not an allowed tag, and an id
  never is.
- **It is persisted.** It fires at most once per decision, only for a signed-in
  person, so its first metric, `wait_seconds`, is stored in `metrics_events`.

### Push events

W2767 added the event the push settings emit
([the notification settings routes](api/me_notification_settings.md)). It is
declared in `Kanban.Telemetry.Catalog.PushEvents`
(`lib/kanban/telemetry/catalog/push_events.ex`) and emitted by
`Kanban.Notifications.PushSettingsStore` once a change commits.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :push, :settings_changed]` | `count` | `mode`, `fields`, `via` | `Kanban.Notifications.update_push_settings/3`, when a change stores something |

- **What it carries.** `mode` is `:decisions` or `:every`, the mode after the
  change. `fields` is the sorted names of what changed: `"mode"`,
  `"quiet_hours_enabled"`, `"quiet_start"`, `"quiet_end"`, `"time_zone"`, and
  the event type of each push switch, including the switches a mode's preset
  changed. `via` is `:ios` or `:android` for the app, from the device's
  platform, and `:web` for the web preferences page, `/users/notifications`
  (W2768). It never carries a value
  such as the time zone or a quiet-hours time, a user or a device. `via` is
  its only tag; `mode` is not one.
- **When it fires.** Only when a change stores something: a request that
  sends what is already stored, or is refused, emits nothing.
- **It is not persisted.** A signed-in device can cause it at will, so it is
  charted live only.

W2771 added the three delivery events, emitted by `Kanban.Push.PushWorker`
when it sends a notification's push
([push notifications](push-notifications.md)).

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :push, :sent]` | `count` | `platform`, `event_type` | `Kanban.Push.PushWorker`, once per device a push service accepted |
| `[:kanban, :push, :failed]` | `count` | `platform`, `event_type`, `reason` | `Kanban.Push.PushWorker`, once per device a push service did not accept |
| `[:kanban, :push, :held]` | `count` | `event_type`, `reason` | `Kanban.Push.PushWorker`, once per job held at send time |

- **What they carry.** `platform` is `:ios` or `:android`, and `event_type`
  is the notification's event type. `failed`'s `reason` is a bounded atom:
  `:unregistered` (the token was dead and has been cleared), `:rate_limited`,
  `:unavailable` (the push service was down or erroring), `:not_configured`,
  `:no_push_token`, `:no_push_environment`, `:unsupported_platform`, or
  `:rejected` for any other answer. `held`'s `reason` is `:mode` (the push
  switch was turned off after the enqueue), `:quiet_hours` (the recipient's
  quiet hours held a decision push, W2772; an update push waits until they
  end and emits nothing until it is sent) or `:resolved` (the decision was no longer
  open, or the wait, silence or hook failure was over). They never carry a push token, a title, a body, a target
  name, a user or a device. `reason` is the only tag; `platform` and
  `event_type` are not tags.
- **When they fire.** Only when the worker gets as far as a send or a hold.
  A job that finds the notification gone, the recipient disabled, no longer
  on the board, without paid access or with no device left sends nothing and
  emits nothing; it logs the notification id and the reason.
- **They are not persisted.** They are counted live.

W2772 added the quiet-hours summary. `Kanban.Push.SummaryWorker` sends one
push when a person's quiet hours end with decisions still waiting, and emits
`sent` and `failed` for it with `event_type: :quiet_hours_summary`, plus one
event of its own ([push notifications](push-notifications.md)).

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :push, :summarized]` | `count` | `outcome` | `Kanban.Push.SummaryWorker`, once for each ended quiet period whose summary it took |

- **What it carries.** `outcome` only: `:sent` (one device or more accepted
  it), `:failed` (none did), `:nothing_waiting`, `:no_device`,
  `:switched_off` (every decision event's push switch is off),
  `:plan_locked` or `:user_inactive`. It never carries a user, a device, a
  count of decisions or the text. `outcome` is its tag.
- **When it fires.** Once per period taken, so two runs at once emit it
  once. A period still inside quiet hours, one that ended more than two hours
  before the run, or one already taken emits nothing.
- **It is not persisted,** like the delivery events.

W3446 added the event of a device that starts to follow a goal's progress on
its lock screen or in its notifications
([the goals API](api/me_goals.md#follow-a-goals-progress)).

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :push, :goal_followed]` | `count` | `via` | `Kanban.Push.GoalProgress.follow/5`, once for each follow it stored |

- **What it carries.** `via` only, the device's platform, `:ios` or
  `:android`. It never carries the goal, its title, the activity token, a user
  or a device.
- **When it fires.** After the follow is stored, also when the device already
  followed the goal. A refused follow, a new token and a stop emit nothing.
- **It is not persisted.** A signed-in device can cause it at will, so it is
  charted live only.

W3448 added the event of the messages those devices are sent
([When progress is sent](push-notifications.md#when-progress-is-sent)).

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :push, :goal_progress_attempted]` | `count` | `platform`, `result` | `Kanban.Push.GoalProgressSender`, once for each try to send a message, also one that never reached Apple or Google |

- **What it carries.** `platform`, `:ios` or `:android`, and `result`: `:sent`,
  `:unregistered` for a dead token, or the bounded reason of any other refusal,
  as for `[:kanban, :push, :failed]`. It never carries the goal, its title, a count,
  a token, a user or a device.
- **When it fires.** For updates and last messages alike, and once for each try
  of a message that is slowed down. Counts that did not change send nothing and
  emit nothing.
- **It is not persisted,** like the delivery events.

### Status events

W2762 added the event the app's status screens emit
([the goals routes](api/me_goals.md)), and W2763 added the targets routes
([the targets routes](api/me_targets.md)), and W2941 added the programs
routes
([the programs routes](api/me_programs.md)). It is declared in
`Kanban.Telemetry.Catalog.StatusEvents`
(`lib/kanban/telemetry/catalog/status_events.ex`) and emitted by
`KanbanWeb.API.Me.ProgramController`, `KanbanWeb.API.Me.TargetController`
and `KanbanWeb.API.Me.GoalController` once a read answers 200.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :status, :viewed]` | `count` | `surface`, `via` | `GET /api/me/programs` (`surface: :programs`), `GET /api/me/programs/:id` (`surface: :program`), `GET /api/me/targets` (`surface: :targets`), `GET /api/me/targets/:id` (`surface: :target`), `GET /api/me/goals` (`surface: :goals`) and `GET /api/me/goals/:id` (`surface: :goal`) |

- **What it carries.** `surface` names the screen: `:programs` for the
  programs list, `:program` for one program's target status, `:targets` for
  the targets list, `:target` for one target's goal status, `:goals` for the
  goals list and `:goal` for one goal's task status. `via` is `:ios` or
  `:android`, from the device's platform. It never carries a program, a
  target, a goal, a board, a filter, a user or a device. Both keys are tags.
- **When it fires.** Only when the read answers 200: a refused read (no
  plan, an unknown filter, a bad page, a goal the person cannot see, a target
  or a program the person does not own) emits nothing.
- **It is not persisted.** A signed-in device can cause it at will, so it is
  charted live only.

### Legal hold events

W2875 added the legal hold events, declared in
`Kanban.Telemetry.Catalog.LegalHoldEvents`
(`lib/kanban/telemetry/catalog/legal_hold_events.ex`), and the four audit
actions of a hold's lifecycle, declared in
`Kanban.Telemetry.Catalog.Families`
([the design](plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md), §12.1 and §12.2).

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :legal_hold, :placed]` | `count` | `scope_type` | `Kanban.LegalHolds.place_hold/2`, once the hold's transaction commits |
| `[:kanban, :legal_hold, :released]` | `count`, `duration_days` | `scope_type` | The nightly retention job, when it releases a hold whose release request is due (`Kanban.LegalHolds.Releases`), after the release commits |
| `[:kanban, :legal_hold, :deletion_refused]` | `count` | `entity_type` | `Kanban.LegalHolds.Enforcement`, when a delete on a held board is refused (W2877) |

- **What they carry.** `scope_type` is `:organization`, `:workspace` or
  `:board`. Neither event carries the Organization id, the matter name or the
  reason. `scope_type` is not a tag, so `placed` and `released` each have one
  plain counter. `deletion_refused` carries `entity_type`, one of `:task`,
  `:comment`, `:attachment`, `:label`, `:column` or `:board`, and is tagged by
  it, so its counter splits by the kind of row someone tried to delete.
- **They are persisted.** Only an org-admin can place a hold, at most 100
  active ones per Organization, and a release waits 7 days, so both are rare.
- **The audit actions.** `legal_hold_placed`, `legal_hold_release_requested`
  and `legal_hold_release_cancelled` are recorded by `Kanban.LegalHolds` in
  the same transaction as the change; `legal_hold_released` by the nightly
  job, in the release's own transaction. They name a hold by its `hold_id`, `scope_type` and `scope_id`
  only: the matter name, the reason and a release request's note are never
  in an audit row, its telemetry copy or a log line. `effective_at` is ISO
  8601, UTC. None of their keys is kept out of telemetry.
- **A refused delete leaves a trace.** Since W2877 every delete the
  application offers on a held board returns `{:error, :legal_hold}` through
  `Kanban.LegalHolds.Enforcement`, which also maps the database guard's
  `KLH01` to the same answer, and records `legal_hold_deletion_refused` with
  the actor's `user_id`, the `organization_id`, the `entity_type` and
  `entity_id` of the row, its `board_id` and the covering `hold_ids`; never
  the matter name or reason. It is written after the rollback: directly with
  no outer transaction, otherwise from a `Kanban.TaskSupervisor` task on its
  own connection, so it survives the caller's rollback too.
- **A deleted custodian is recorded.** Since W2881 each of the three account
  deletion paths records `legal_hold_custodian_removed` inside its deleting
  transaction, before the user row goes: one event per Organization with an
  active hold that the person belonged to, by membership or as a managed
  account's managing Organization. It has no `user_id`; `removed_user_id`
  keeps the id. `removed_user_name` and `email` are stored in the audit row
  only: both are kept out of telemetry, and out of the `security_audit` log
  line for this action alone.
- **A hold's data export is recorded once.** Since W2883 an org-admin's
  Export held data request records `legal_hold_export_requested` once,
  however many workspaces it covers, with the org-admin's `user_id`, the
  `organization_id`, the `hold_id`, the `workspace_ids` exported and the
  `board_ids` the hold covered; never the matter name or reason.

### Import events

The Jira import events are declared in
`Kanban.Telemetry.Catalog.ImportEvents`
(`lib/kanban/telemetry/catalog/import_events.ex`), and its audit actions in
`Kanban.Telemetry.Catalog.Families`
([the design](plans/IMPORT-FROM-JIRA-DESIGN.md), §21.1 and §21.2). W3093
added the two rewrite events, emitted by `Kanban.Imports.RewriteEvents`,
W3095 the undo event, emitted by `Kanban.Imports.Undo`, W3096 the write
span and the `import_run_imported` audit action, and W3192 the attachments
span, which W3196 emits for the files of imported boards too.
`test/kanban/imports/security_test.exs` checks every MVP event and action
together, and that the Jira API token never reaches a log, an Oban job, an
inspected struct or the report.

| Event | Measurements | Metadata | Emitted by |
|---|---|---|---|
| `[:kanban, :import, :fetch]` | `items`, `comments`, `api_calls`, `rate_limited` | `source`, `run_id`, `outcome` | A span, for each attempt of `Kanban.Imports.Workers.FetchWorker`. Not persisted; its tags are `source` and `outcome` |
| `[:kanban, :import, :write]` | `tasks`, `comments`, `warnings` | `source`, `run_id`, `board_id`, `outcome` | A span, for each attempt of `Kanban.Imports.Workers.ImportWorker` for one board: `:written`, `:already_written`, `:failed` or `:skipped`. Not persisted; its tags are `source` and `outcome`. The run reaching `imported` is the audit action `import_run_imported`, written by `Kanban.Imports.Importing` in the transaction that settles the run |
| `[:kanban, :import, :attachments]` | `copied`, `linked`, `failed`, `restricted`, `bytes` | `source`, `run_id`, `rewrite_id`, `board_id`, `outcome` | A span, for each attempt of `Kanban.Imports.Workers.RewriteFileWorker` at the files of one rewrite (`:frozen`, `:retry`, `:snoozed`, `:failed` or `:skipped`) and of `Kanban.Imports.Workers.AttachmentWorker` at the files of one imported board's issues (`:settled`, `:retry`, `:snoozed` or `:skipped`, with no `rewrite_id`). `copied` and `bytes` count what this attempt stored; `linked` includes the files an import was set to leave in Jira, but for the restricted ones; for a rewrite the other three are counted when it froze the bundle, and for a board `linked` and `failed` count what this attempt recorded and `restricted` the files left out once the board's files are settled. Not persisted; its tags are `source` and `outcome` |
| `[:kanban, :import, :run_undone]` | `count`, `boards`, `tasks` | `source`, `run_id` | **Undo import** on the run page (`Kanban.Imports.Undo.undo/3`), once the undo commits: `boards` and `tasks` are the boards it deleted and the tasks on them. Its tag is `source`, and its audit action is `import_run_undone` |
| `[:kanban, :import, :rewrite_drafted]` | `count`, `tasks`, `issues`, `uncovered`, `warnings` | `source`, `run_id`, `rewrite_id`, `outcome` | `Kanban.Imports.RewriteDrafts.submit/3`, for every draft an agent submits: `:accepted` once the move to drafted commits, `:refused` straight away |
| `[:kanban, :import, :rewrite_decided]` | `count`, `tasks`, `dropped`, `left_out`, `hours_since_draft` | `source`, `run_id`, `rewrite_id`, `outcome` | Sign off (`Kanban.Imports.Rewrite.Writer`), Send back (`Kanban.Imports.Review`) and Leave in Jira on a rewrite (`Kanban.Imports.Rewrites`), once the decision commits |

- **What they carry.** Ids, the `source` (`:jira_cloud`) and the `outcome`,
  and counts as measurements: never a Jira key, a title, a note, a reason or
  draft text. The two decision events are tagged by `outcome` only.
- **The decisions are persisted, the spans are not.** Only an org-admin's
  token can submit a draft and only an org-admin can decide, so both are
  rare; the spans are counted live.
- **Not built yet.** The design's `resync`, `run_finished`,
  `import_run_resynced` and `import_run_finished` wait for Phase 3.
- **Two measurements differ from the design.** A draft carries no `attempt`:
  nothing stored counts a rewrite's drafts, because a redraft replaces the
  draft and its coverage. A decision carries `hours_since_draft` only when
  the rewrite had a draft; an epic left in Jira before any draft has none.
- **The audit actions are separate.** `import_draft_submitted`,
  `import_rewrite_sent_back`, `import_rewrite_draft_discarded`,
  `import_rewrite_rebuilt`, `import_rewrite_signed_off` and
  `import_rewrite_left_in_jira` are recorded in the same transactions; the
  Jira keys marked dropped (`dropped_issues`) and the reason for leaving an
  epic in Jira stay in the audit row and never reach telemetry.
  `import_restricted_opted_in` is written by `Kanban.Imports.RestrictedOptIn`
  for each of the two choices about restricted issues, with a count and no
  key.

## Emitting an event

```elixir
Kanban.Telemetry.emit([:kanban, :task, :changed_files_missing], %{count: 1},
  task_id: task.id, identifier: task.identifier, board_id: board_id)

Kanban.Telemetry.span([:kanban, :export], %{kind: :archive_csv, format: :csv}, fn ->
  rows = list_archived_for_board(board_id)
  {build_csv(rows), %{row_count: length(rows)}, %{kind: :archive_csv, format: :csv}}
end)
```

`emit/3` wraps `:telemetry.execute/3`, and `span/3` wraps `:telemetry.span/3`
with the same semantics, so `Telemetry.Metrics` duration summaries work
unchanged. Measurements and metadata may be maps or keyword lists. The span's
function returns `{result, stop_metadata}`, or
`{result, extra_stop_measurements, stop_metadata}` as above, and `span/3`
returns `result`. The stop event carries only the metadata the function
returns, so repeat any start key the stop event needs.

### Metadata filtering

Before an event is emitted, its metadata is filtered:

- **Forbidden keys are always dropped**, in every environment, even when a
  catalog entry declares them. `Kanban.Telemetry.forbidden_key?/1` matches
  personal data (`email`, `ip`, `ip_address`, `remote_ip`, `title`,
  `description`, `body`, `token`) and any key containing `email`, `password`,
  `secret`, `token`, `authorization` or `api_key`. A key ending in `_id`, such
  as `token_id`, is a row id and is allowed.
- **Undeclared keys**, ones the entry does not list, are dropped.
- Each drop is logged as a warning and reported as a
  `[:kanban, :telemetry, :metadata_dropped]` event. Both carry the key names
  only, never the values.

On an exception inside `span/3`, `:telemetry` adds its standard `kind`,
`reason` and `stacktrace` keys to the exception event. Those are not filtered,
and `reason` can quote data from the failed operation, so anything that exports
events out of the app must not send `reason` or `stacktrace` verbatim.

### Strict mode

Strict mode is on only in `config/test.exs`:

```elixir
config :kanban, Kanban.Telemetry, strict: true
```

In strict mode an undeclared event or an undeclared metadata key raises
`ArgumentError`, so the test that made the mistake fails. Forbidden keys are
still dropped rather than raised.

Outside strict mode `emit/3` never raises: an undeclared event is logged and
skipped, an undeclared key is dropped, and metadata that is neither a map nor a
keyword list is treated as empty. Passing `strict: false` turns strict mode off
for one call. No option turns it on, so production code cannot be made to
raise.

## Adding an event

1. Add an entry to the family module its area belongs to, with every field,
   following the naming rule and declaring no forbidden key; an event no
   family fits goes in the list in `Kanban.Telemetry.Catalog` itself. Choose
   its `metrics` and `persist` as described in [Metrics](#metrics). The legacy
   API token and request, task lifecycle and web review screen events are in
   `Kanban.Telemetry.Catalog.ApiEvents`,
   `Kanban.Telemetry.Catalog.TaskLifecycleEvents` and
   `Kanban.Telemetry.Catalog.ReviewPanelEvents`; those names are never changed
   and those modules take no new events. A
   board, membership or column event is an entry in
   `Kanban.Telemetry.Catalog.BoardEvents`. A new API or
   audit action is a new tuple in `@api_actions` or `@audit_actions` in
   `Kanban.Telemetry.Catalog.Families`, a new task activity event is an
   entry in `Kanban.Telemetry.Catalog.TaskEvents`, a new account, session or
   user administration event is an entry in
   `Kanban.Telemetry.Catalog.UserEvents`, a new notification, email delivery,
   digest or service announcement event is an entry in
   `Kanban.Telemetry.Catalog.NotificationEvents`, a new delivery target or
   program event is an entry in `Kanban.Telemetry.Catalog.TargetEvents`, a new broadcast
   message event is an entry in `Kanban.Telemetry.Catalog.MessageEvents`, a
   new goal, dependency or after_goal event is an entry in
   `Kanban.Telemetry.Catalog.GoalEvents`, a new Organization event is an
   entry in `Kanban.Telemetry.Catalog.OrganizationEvents`, a new paid
   plan event is an entry in `Kanban.Telemetry.Catalog.PlanEvents`, a new
   attachment event is an entry in `Kanban.Telemetry.Catalog.AttachmentEvents`,
   a new audit log streaming event is an entry in
   `Kanban.Telemetry.Catalog.AuditStreamEvents`, a new mobile app event is
   an entry in `Kanban.Telemetry.Catalog.DeviceEvents`, a new app
   approval event is an entry in `Kanban.Telemetry.Catalog.ReviewEvents`, a
   new decisions event is an entry in `Kanban.Telemetry.Catalog.DecisionEvents`,
   a new push event is an entry in `Kanban.Telemetry.Catalog.PushEvents`,
   a new app status screen event is an entry in
   `Kanban.Telemetry.Catalog.StatusEvents`, and a new Jira import event is
   an entry in `Kanban.Telemetry.Catalog.ImportEvents`.
2. Emit it with `Kanban.Telemetry.emit/3` or `Kanban.Telemetry.span/3`.
3. Test it with the helper below. `test/kanban/telemetry_test.exs` fails if an
   entry is missing a field, repeats a name, declares a forbidden key, or has
   invalid metrics or tags, and `test/kanban_web/telemetry_test.exs` fails if
   an event has no metric.
4. Refresh the [Event reference](#event-reference). Render it from the
   catalog and paste the output between its two marker comments:

   ```bash
   MIX_ENV=test mix run --no-start -e 'IO.write(Kanban.TelemetryDoc.reference())'
   ```

   `test/kanban/telemetry_docs_test.exs` fails until you do. It also fails
   when this doc names an event the catalog lacks, anywhere in the file, or
   when a table here lists metadata keys that differ from the catalog entry's.
   `Kanban.TelemetryDoc` (`test/support/telemetry_doc.ex`) holds the renderer
   and the parsers the test uses.

## Checking the call sites

`Kanban.TelemetrySourceScan` (`test/support/telemetry_source_scan.ex`) parses
every `.ex` file under `lib/` and finds each `Kanban.Telemetry.emit/3` and `span/3`
call, each `emit_telemetry(conn, action, metadata)` API call and each
`AuditLog.event(action, metadata)` call. Two tests use it:

- `test/kanban/telemetry_test.exs`, "every emitted event is in the catalog",
  fails when a call site emits an event that is not catalogued, or sends a
  literal metadata key its entry does not declare.
- `test/kanban/telemetry/emit_sites_test.exs` fails when code outside
  `lib/kanban/telemetry.ex` calls `:telemetry.execute` or `:telemetry.span`,
  when an event name is built at runtime anywhere but the API and audit
  emitters, when a catalog entry has no call site, or when a
  `kanban.api.task_*` entry stops declaring `user_id`.

Pass API and audit action names as literal atoms, so the scan can see them.

## Metrics

Since W2344 `KanbanWeb.Telemetry.metrics/0`, which LiveDashboard charts at
`/admin/dashboard` and `KanbanWeb.Telemetry.MetricsStorage` stores from, builds
its application metrics from the catalog. `KanbanWeb.Telemetry.CatalogMetrics`
(`lib/kanban_web/telemetry/catalog_metrics.ex`) turns each `{type, measurement}`
pair in an entry's `metrics` into one metric, so a new event cannot be left
without one:

| Entry | Metric name | Example |
|---|---|---|
| An event, `[counter: :count]` | The event name plus the measurement | `kanban.api.task_claimed.count` |
| An event, `[sum: :count]` | The event name plus the measurement | `kanban.board.creation.count` |
| An event, `[summary: :duration]` | The event name plus the measurement, in milliseconds | `kanban.api.request.duration` |
| A span, `[summary: :duration]` | The `:stop` event name plus the measurement, in milliseconds | `kanban.export.stop.duration` |
| An event, `[summary: :lag_seconds]` | The event name plus the measurement, in the unit the measurement already has | `kanban.audit_stream.lag_measured.lag_seconds` |

Most events take `[counter: :count]`. Use `:sum` when `count` is a number of
things rather than 1, as for `token_bulk_revoked`, `sessions_revoked`,
`notification.all_read`, `digest.fanout_completed` and
`announcement.fanout_completed`, and give every span
`[summary: :duration]` first. An event may summarise any other measurement
it carries, such as `duration_ms` or `lag_seconds`, but never `count`, which
is counted or summed instead. Only a `:duration` summary is converted to
milliseconds. The entry's description becomes the metric's description, and
its `tags` become the metric's tags.

Every metric name that existed before W2344 kept its name, type and tags,
because the stored history and the admin users page read them. A test in
`test/kanban_web/telemetry_test.exs` lists them.

### Which metrics are stored

`MetricsStorage` stores one row per event in `metrics_events` for an entry
whose `persist` is `true`, and only its first metric: it attaches one handler
per event. A new event should be stored only when it is rare enough not to
flood the table and unauthenticated traffic cannot trigger it at will.

Stored today:

- everything that was stored before W2344 except
  `phoenix.socket_connected.duration` (see below), which keeps its history:
  sign-ups, sign-ins, board creation, the API task actions below, after_goal
  delivery in a `/complete` or `/mark_reviewed` response, the review panel
  counters, the API request and error counts, and the Phoenix socket and
  channel metrics (`phoenix.socket_drain.count`,
  `phoenix.channel_joined.duration` and `phoenix.channel_handled_in.duration`),
  which carry no `persist: false`;
- since W2344, export, the GitHub issue report, the metrics retention run,
  `after_goal` success and failure, failed notification email and the digest
  fan-out;
- since W2400, `board.member_cap_reached`, a refused addition to a full free
  board;
- since W2404, `plan.locked_feature_clicked`, a signed-in, same-origin click
  on a locked feature's prompt, at most once per user and feature a week;
- since W2416, `announcement.fanout_completed`, one row per real service
  announcement run, whose `count` is the number of jobs that run added. A dry
  run emits nothing, and the per-recipient `announcement.email_sent` is not
  stored;
- since 2026-11-02, `attachment.blob_cleanup_completed.left`, one row per
  attachment blob cleanup run, whose value is the number of tombstones still
  due when the run ended;
- since W2705, `audit_stream.lag_measured.lag_seconds`, the age of a
  streaming destination's oldest undelivered audit event. The streaming sweep
  (`Kanban.AuditStream.Scheduler`, since W2711) emits it at most once every
  15 minutes per enabled destination, so a growing lag shows in the metrics
  history;
- since W2773, `decision.acted_on.wait_seconds`, how long a decision waited
  before a person first acted on it, at most once per decision (see
  [Decision events](#decision-events));
- since W2875, `legal_hold.placed.count` and `legal_hold.released.count`, one
  row per hold placed and per hold released, and since W2877
  `legal_hold.deletion_refused.count`, one row per refused delete (see
  [Legal hold events](#legal-hold-events));
- since W3093, `import.rewrite_drafted.count` and
  `import.rewrite_decided.count`, one row per draft an agent submits and per
  decision on a Jira import rewrite (see [Import events](#import-events));
- since W3095, `import.run_undone.count`, one row per Jira import an
  org-admin undoes (see [Import events](#import-events)).

The API request and error counts are the exception to the rule for new
events. `KanbanWeb.Plugs.ApiTelemetry` runs before the API token is checked,
and on the public API routes with no token at all, so any request to an `/api`
route, signed in or not, stores a `kanban.api.request.count` row and, for a
status of 400 or above, a `kanban.api.error.count` row. They stay stored
because their history predates W2344; the daily retention job bounds them.

Only the API task actions that were stored before W2344 are stored:
`task_claimed`, `task_completed`, `task_created`, `task_unclaimed`,
`task_marked_done` and `task_returned_to_doing`, plus `next_task_fetched`.
`Kanban.Metrics.UserActivity` counts every stored `kanban.api.task_*` row as
admin activity, so storing another one, such as `task_listed`, would change
those counts.

These are never stored, whatever their options say:

- VM metrics, and `kanban.repo.query`, `phoenix.endpoint` and
  `phoenix.router_dispatch`, which fire on every query or request;
- LiveView mount and `handle_event`, Oban job, and `kanban.pubsub` metrics,
  which fire on every page load, click, job or change;
- `phoenix.socket_connected.duration`, which fires on every WebSocket
  connect, so on every LiveView page load and reconnect, and whose metadata
  carries the connection's `connect_info`. It stays registered for
  LiveDashboard under the same name, but it is not stored, and the rows stored
  before it was excluded are left to the retention job;
- Swoosh metrics, whose metadata carries the email and the mailer config.

`MetricsStorage.metrics_history/1` returns no history for a metric it never
stores, without querying.

### Framework metrics

`KanbanWeb.Telemetry` also defines these, all shown live only:

| Metric | Tags |
|---|---|
| `phoenix.live_view.mount.stop.duration` | `view` |
| `phoenix.live_view.handle_event.stop.duration` | `view` |
| `oban.job.stop.duration` | `worker`, `queue` |
| `oban.job.exception.duration` | `worker`, `queue` |
| `swoosh.deliver.stop.duration` | `mailer` |
| `swoosh.deliver.exception.duration` | `mailer` |

The LiveView event name is not a tag, because the browser sends it. A Swoosh
delivery that returns an error still ends in `:stop`; `:exception` is a raise.

### Tag rule

A tag becomes a LiveDashboard label, so it must be a metadata key with a small,
fixed set of values that says nothing about a person: `endpoint`, `method`,
`status`, `kind`, `format`, `outcome`, `surface`, `reason`, `feature`, `via`,
`source`, `redirect_kind` or `entity_type`. Never tag by `user_id`, `board_id`, `task_id`
or any other id. `test/kanban/telemetry_test.exs` fails if an entry tags any
other key.

## Metrics retention

`KanbanWeb.Telemetry.MetricsStorage` stores persisted metrics in the
`metrics_events` table. Since W2345 they are not kept forever:
`Kanban.Metrics.RetentionWorker` (`lib/kanban/metrics/retention_worker.ex`), a
daily Oban cron job at 03:23 UTC on the `:maintenance` queue, removes rows
whose `recorded_at` is older than the retention period. A row recorded exactly
at the cutoff is kept.

```elixir
config :kanban, Kanban.Metrics.RetentionWorker, retention_days: 90, batch_size: 1_000
```

- `retention_days` defaults to 90 in `config/config.exs` and is read each time
  the job runs. A missing value, or one that is not a positive whole number,
  removes nothing and logs a `metrics retention skipped` warning.
- Rows are removed `batch_size` at a time, one `DELETE` per batch, so a large
  backlog never holds one long lock. An invalid `batch_size` falls back to
  1,000.
- The job never touches `audit_events`, which has its own retention rules and
  database roles (see [Audit log hardening](audit-log-hardening.md)).
- `retention_days` and `batch_size` are application config, not environment
  variables: `config/runtime.exs` does not read them, so changing one takes a
  change to `config/config.exs` and a deploy.
- `Kanban.Metrics.UserActivity`, behind the admin users page, reads
  `metrics_events`, so its counts cover the retention period only.

When it finishes, the job emits `[:kanban, :metrics, :retention_completed]`:

| Field | Value |
|---|---|
| `count` (measurement) | Rows removed |
| `batches` (measurement) | `DELETE` batches run; an empty table runs one |
| `retention_days` (metadata) | The retention period used |

A run skipped for an invalid setting emits nothing.

The other retention settings belong to a second daily job,
`Kanban.Retention.PurgeWorker`, which runs at 03:47 UTC on the same
`:maintenance` queue, one attempt per run. It removes Organization audit events
older than each Organization's own retention period
([Organization Security Policies](organization-security-policies.md#audit-retention)),
site-level audit events older than `site_audit_retention_days`, archived tasks
older than each Organization's archived task retention period (the boards
outside an Organization, and Organizations that follow the site setting, use
`archived_task_retention_days`), and expired SAML sign-in state. Before any
other step it applies every legal hold release whose request is due,
recording `legal_hold_released` and emitting
`[:kanban, :legal_hold, :released]`. Before it deletes any archived task it
applies every waiting retention change whose 7 days are up, recording
`archived_task_retention_change_applied`. It never deletes an archived task
on a board under a legal hold: `archived_tasks_purged` carries `held`, the
archived tasks past the cutoff kept that way, summed by its `held` metric,
and each `archived_task_counts` entry of `retention_purge` carries the
Organization's `held_count`. While an Organization-wide hold pauses audit
retention it removes none of that Organization's audit events. It also
deletes the legal hold revisions whose holds were all released more than 30
days ago. It reads these settings, also from `config/config.exs`:

```elixir
config :kanban, Kanban.Retention.PurgeWorker,
  site_audit_retention_days: 90,
  archived_task_retention_days: nil,
  batch_size: 1_000
```

`nil` keeps everything for that step. An audit retention below the 90-day
floor, or a value that is not a positive whole number of days, removes nothing
for that step and logs a warning. The audit rows go through the database
function described in
[Organization retention purge](audit-log-hardening.md#organization-retention-purge).

## Testing events

`Kanban.TelemetryHelpers` (`test/support/telemetry_helpers.ex`) attaches a
handler for a test:

```elixir
import Kanban.TelemetryHelpers

test "reports a missing diff" do
  attach_telemetry([:kanban, :task, :changed_files_missing])

  ChangedFilesAudit.audit_review_bound_task(task, 55)

  assert_receive {:telemetry_event, [:kanban, :task, :changed_files_missing],
                  %{count: 1}, %{task_id: 7}}
end
```

`attach_telemetry/2` takes one event or a list of events. It uses a unique
handler id and detaches the handler in `on_exit`, so async tests never collide
on an id. Telemetry dispatch is global, so it also forwards an event only when
the test process emitted it, or a process the test started (one that lists the
test in `$callers`, such as a `Task`). For events from unrelated processes,
such as an Oban job or a GenServer, pass `any_process: true` and tell events
apart by their metadata. Pass `pid:` to deliver to a process other than the
caller.

## Event reference

Every event in `Kanban.Telemetry.Catalog`, grouped by domain, the second
segment of its name. This list is rendered from the catalog, so it is complete;
the sections above explain which code emits each family and when.

- **Kind** is `event` for a single event or `span` for a span prefix. A span
  emits three events, named by the prefix plus `:start`, `:stop` and
  `:exception`, as listed below its table. `event, legacy` marks an event
  whose name predates the catalog and may break the
  [naming rule](#naming-rule); it keeps its name, so it is safe to rely on.
- **Measurements** are the numbers the event carries. `count` is 1 unless the
  description says otherwise.
- **Metadata** are the keys the event may carry; a key can be absent from a
  single event, for example when its value is unknown. The
  [privacy rule](#privacy-rule) applies to every one of them.

<!-- event-reference:start -->
### Domain `agent_activity`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :agent_activity, :retention_swept]` | event | `events`, `sessions` | none | The agent activity retention job finished a run. events is the number of agent_activity_events rows deleted (0 when retention_days is invalid); sessions is the number of agent_sessions rows past the Silent threshold deleted. No board id, agent name or task id is sent. |
| `[:kanban, :agent_activity, :redacted]` | event | `count` | `kind` | Kanban.AgentActivity.Redactor redacted a credential from an agent's activity reason or failing command. Emitted once per redacted kind per call; count is 1 and kind is one of Kanban.AgentActivity.Redactor.kinds/0. No text, command, task id or agent name is sent. |

### Domain `agents_live`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :agents_live, :panel_opened]` | event | `count` | `view` | A viewer opened the live agent panel. count is 1; view is :page for the full page or :replay for an earlier task, each emitted once per connected mount that found it, or :inline for the panel on /agents, emitted once per selection that opens one. No agent name, owner, task id, title or command is sent. |
| `[:kanban, :agents_live, :action_taken]` | event | `count` | `action`, `result` | A viewer took an action from the live agent panel, or marked a goal as finished on its tile on /agents. count is 1; action is :release, :comment, :follow, :unfollow or :finish_goal, and result is :ok or :refused. No agent name, owner, task id or title is sent. |

### Domain `announcement`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :announcement, :email_sent]` | event | `count` | `user_id`, `announcement` | The mailer accepted one user's service announcement email. announcement is the announcement key, such as "organizations-launch". |
| `[:kanban, :announcement, :fanout_completed]` | event | `count` | `announcement` | A service announcement fan-out finished enqueuing. count is the number of jobs this run added and may be 0; a dry run emits nothing. |

### Domain `api`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :api, :token_created]` | event, legacy | `count` | `user_id`, `board_id`, `workspace_id`, `token_id` | An API token was created. |
| `[:kanban, :api, :token_revoked]` | event, legacy | `count` | `user_id`, `token_id` | An API token was revoked. |
| `[:kanban, :api, :token_deleted]` | event, legacy | `count` | `user_id`, `token_id` | An API token was deleted. |
| `[:kanban, :api, :token_used]` | event, legacy | `count` | `user_id`, `token_id` | An API token authenticated a request. |
| `[:kanban, :api, :request]` | event, legacy | `count`, `duration` | `endpoint`, `method`, `status` | An API request finished. Duration is in native time units. |
| `[:kanban, :api, :error]` | event, legacy | `count` | `endpoint`, `status`, `method` | An API request finished with a status of 400 or above. |
| `[:kanban, :api, :auth_failed]` | event, legacy | `count` | `reason`, `path`, `method` | An API request failed bearer-token authentication or board selection. |
| `[:kanban, :api, :after_goal_delivered]` | event, legacy | `count` | `goal_id`, `board_id`, `project_id` | An after_goal hook was included in a /complete or /mark_reviewed response. |
| `[:kanban, :api, :token_bulk_revoked]` | event | `count` | `board_id`, `user_id`, `actor_user_id`, `reason` | A member's API tokens for a board were revoked because they were removed (reason :member_removed) or set to read_only (:read_only_access). count is the number revoked and may be 0. |
| `[:kanban, :api, :next_task_fetched]` | event, legacy | `count` | `task_id`, `priority`, `board_id`, `user_id`, `path`, `method` | An agent fetched its next task. |
| `[:kanban, :api, :task_claimed]` | event, legacy | `count` | `task_id`, `priority`, `api_token_id`, `specific_task`, `board_id`, `user_id`, `path`, `method` | An agent claimed a task. |
| `[:kanban, :api, :task_completed]` | event, legacy | `count` | `task_id`, `time_spent_minutes`, `board_id`, `user_id`, `path`, `method` | An agent completed a task. |
| `[:kanban, :api, :task_listed]` | event, legacy | `count` | `count`, `board_id`, `user_id`, `path`, `method` | An agent listed tasks. |
| `[:kanban, :api, :comments_listed]` | event, legacy | `count` | `task_id`, `count`, `board_id`, `user_id`, `path`, `method` | An agent listed a task's comments. |
| `[:kanban, :api, :comment_created]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent added a comment to a task. |
| `[:kanban, :api, :attachment_downloaded]` | event, legacy | `count` | `task_id`, `attachment_id`, `board_id`, `user_id`, `path`, `method` | An agent downloaded a task attachment's bytes through the REST API. Emitted once the stored file is open, before the first byte; a HEAD is not counted. |
| `[:kanban, :api, :import_bundle_fetched]` | event, legacy | `count` | `rewrite_id`, `api_token_id`, `board_id`, `user_id`, `path`, `method` | An agent downloaded a Jira import rewrite's frozen bundle through GET /api/import_rewrites/:id/bundle. board_id is the rewrite's destination board; api_token_id is the API token's row id, never the token. A HEAD and a refused request are not counted. |
| `[:kanban, :api, :import_rewrite_file_downloaded]` | event, legacy | `count` | `rewrite_id`, `file_id`, `api_token_id`, `board_id`, `user_id`, `path`, `method` | An agent downloaded a source file of a Jira import rewrite through GET /api/import_rewrites/:id/files/:file_id. board_id is the rewrite's destination board; api_token_id is the API token's row id, never the token. Emitted once the stored file is open, before the first byte; a HEAD and a refused request are not counted. |
| `[:kanban, :api, :import_draft_submitted]` | event, legacy | `count` | `rewrite_id`, `api_token_id`, `board_id`, `user_id`, `path`, `method` | An agent's draft of a Jira import rewrite was accepted through POST /api/import_rewrites/:id/draft, moving the rewrite to drafted. board_id is the rewrite's destination board; api_token_id is the API token's row id, never the token. A refused draft is not counted. |
| `[:kanban, :api, :task_created]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent created a task. |
| `[:kanban, :api, :goal_created]` | event, legacy | `count` | `goal_id`, `child_task_count`, `batch`, `batch_index`, `board_id`, `user_id`, `path`, `method` | An agent created a goal with its child tasks. |
| `[:kanban, :api, :batch_goals_created]` | event, legacy | `count` | `total_goals`, `board_id`, `user_id`, `path`, `method` | An agent created goals in one batch. |
| `[:kanban, :api, :task_create_forbidden_fields_filtered]` | event, legacy | `count` | `goal_fields`, `child_fields`, `board_id`, `user_id`, `path`, `method` | Fields an agent may not set were dropped from a create request. |
| `[:kanban, :api, :task_updated]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent updated a task. |
| `[:kanban, :api, :task_update_column_change_forbidden]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent tried to move a task to another column with an update. |
| `[:kanban, :api, :task_update_forbidden_fields_filtered]` | event, legacy | `count` | `task_id`, `fields`, `board_id`, `user_id`, `path`, `method` | Fields an agent may not set were dropped from an update request. |
| `[:kanban, :api, :task_unclaimed]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent released a claimed task. |
| `[:kanban, :api, :task_marked_done]` | event, legacy | `count` | `task_id`, `review_status`, `board_id`, `user_id`, `path`, `method` | A reviewed task was marked done. |
| `[:kanban, :api, :task_returned_to_doing]` | event, legacy | `count` | `task_id`, `review_status`, `board_id`, `user_id`, `path`, `method` | A reviewed task was sent back to Doing. |
| `[:kanban, :api, :after_goal_reported]` | event, legacy | `count` | `task_id`, `exit_code`, `board_id`, `user_id`, `path`, `method` | An agent reported its after_goal result. |
| `[:kanban, :api, :task_changed_files_persisted]` | event, legacy | `count` | `task_id`, `file_count`, `board_id`, `user_id`, `path`, `method` | An agent's changed files were stored on a task. |
| `[:kanban, :api, :dependencies_fetched]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent fetched a task's dependencies. |
| `[:kanban, :api, :dependents_fetched]` | event, legacy | `count` | `task_id`, `count`, `board_id`, `user_id`, `path`, `method` | An agent fetched a task's dependents. |
| `[:kanban, :api, :task_tree_fetched]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent fetched a task tree. |
| `[:kanban, :api, :after_goal_status_fetched]` | event, legacy | `count` | `task_id`, `board_id`, `user_id`, `path`, `method` | An agent fetched a goal's after_goal status. |
| `[:kanban, :api, :mcp_tool_called]` | event, legacy | `count` | `tool`, `is_error`, `board_id`, `user_id`, `path`, `method` | An agent called an MCP tool. |
| `[:kanban, :api, :outdated_app_refused]` | event | `count` | `platform` | A mobile app request was refused with 426 app_update_required because its X-Stride-App version is below the configured minimum for its platform. platform is ios or android, never the raw header. |
| `[:kanban, :api, :agent_activity_recorded]` | event | `count` | `step`, `state` | The claim holder's activity report was accepted through POST /api/tasks/:id/activity. Emitted once per distinct step and state in the report; count is the number of its events with that step and state. step is :heartbeat with state :none, :user_wait with state :started or :finished when the agent starts or stops waiting for its user, or a workflow step (hook steps included) with state :started, :finished, :failed or :skipped. No agent name, task title, command or token is sent. |
| `[:kanban, :api, :hook_outcome_recorded]` | event | `count`, `duration_ms` | `hook`, `status`, `source` | A hook outcome was stored. Emitted with source :live once per hook step event with state finished or failed accepted through POST /api/tasks/:id/activity (a started or skipped hook event emits none), and with source :result_payload once per outcome stored from the *_result payload of a claim, complete, mark_reviewed or after_goal request. count is 1 and duration_ms is the hook's run time when the agent sent one. hook is :before_doing, :after_doing, :before_review, :after_review or, from a result payload only, :after_goal; status is :passed, :failed or :timed_out. No command, reason, output, agent name or task title is sent. |
| `[:kanban, :api, :agent_session_signal_recorded]` | event | `count` | `activity` | A session signal was recorded through POST /api/agent_sessions/signal. A signal ignored because its agent holds a claim in Doing emits nothing. count is 1; activity is :after_review, :after_goal or :none. No session key, agent name or token is sent. |

### Domain `attachment`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :attachment, :uploaded]` | event | `count`, `byte_size` | `attachment_id`, `task_id`, `board_id`, `comment_id`, `user_id`, `rewrite_id`, `source` | A file was attached to a task or comment, or stored as a source file of a Jira import's rewrite. source is :upload, :import or :rewrite; comment_id is set for a comment-level file. A :rewrite event carries only board_id, rewrite_id and source, and an :import event no user_id. The filename, contents and hash are never sent. |
| `[:kanban, :attachment, :downloaded]` | event | `count`, `byte_size` | `attachment_id`, `task_id`, `board_id`, `user_id`, `via` | A board member was authorized to fetch an attachment. via is :download when they download it, :preview when a thumbnail or the lightbox shows it, and :head for a HEAD request, which sends no body. The filename, contents and hash are never sent. |
| `[:kanban, :attachment, :deleted]` | event | `count`, `byte_size` | `attachment_id`, `task_id`, `board_id`, `user_id` | An attachment was deleted through Kanban.Attachments; its blob is queued for removal. user_id is the person who deleted it. The filename is never sent. |
| `[:kanban, :attachment, :upload_refused]` | event | `count` | `reason`, `source`, `task_id`, `board_id`, `user_id`, `rewrite_id` | An upload was refused. reason is :too_large, :type_not_allowed, :type_mismatch, :empty, :too_many_files, :quota_exceeded or :storage_unavailable, or :invalid_file for a file refused for anything else, such as an unusable name; source is :upload, :import or :rewrite, and a :rewrite event carries rewrite_id in place of task_id and user_id, and an :import event no user_id. A plan refusal is plan.feature_refused instead. |
| `[:kanban, :attachment, :blob_cleanup_completed]` | event | `deleted`, `in_use`, `invalid`, `failed`, `skipped`, `deferred`, `left` | none | A blob cleanup run finished. Each measurement counts tombstones: deleted (blob removed or already gone), in_use (a live attachment or rewrite source file still names the key), invalid (key failed validation), failed (storage refused; retried later), skipped (handled by another run), deferred (left because the run's time budget ran out) and left (still due when the run ended). A left that grows from run to run means blobs are not being removed. |

### Domain `audit`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :audit, :login_failed]` | event, legacy | `count` | none | A browser sign-in failed. |
| `[:kanban, :audit, :password_reset_requested]` | event, legacy | `count` | none | A password reset was requested. |
| `[:kanban, :audit, :api_token_auth_failed]` | event, legacy | `count` | `reason` | An API request presented a bad bearer token. |
| `[:kanban, :audit, :api_token_created]` | event, legacy | `count` | `user_id`, `board_id`, `workspace_id`, `organization_id`, `token_id` | An API token was created. |
| `[:kanban, :audit, :api_token_revoked]` | event, legacy | `count` | `user_id`, `token_id`, `organization_id` | An API token was revoked. |
| `[:kanban, :audit, :comment_deleted_by_owner]` | event, legacy | `count` | `user_id`, `organization_id`, `board_id`, `task_id`, `comment_id`, `author_user_id` | A board owner deleted someone else's comment. organization_id is set when the board is in an Organization, so the row is listed in that Organization's audit log. |
| `[:kanban, :audit, :task_released_by_owner]` | event, legacy | `count` | `user_id`, `organization_id`, `board_id`, `task_id`, `assignee_user_id` | A board owner released a task another member's agent had claimed. organization_id is set when the board is in an Organization, so the row is listed in that Organization's audit log. |
| `[:kanban, :audit, :attachment_deleted_by_owner]` | event, legacy | `count` | `user_id`, `organization_id`, `board_id`, `task_id`, `comment_id`, `attachment_id`, `uploaded_by_id` | A board owner or org-admin deleted someone else's attachment. organization_id is set when the board is in an Organization, so the row is listed in that Organization's audit log. |
| `[:kanban, :audit, :completion_notes_credential_suspected]` | event, legacy | `count` | `task_id`, `agent_name` | Completion notes looked like they contained a credential. |
| `[:kanban, :audit, :security_considerations_credential_suspected]` | event, legacy | `count` | `task_id`, `agent_name` | A security consideration in a reviewer result looked like it contained a credential. |
| `[:kanban, :audit, :agent_activity_credential_redacted]` | event, legacy | `count` | `task_id`, `kind` | A credential-shaped value in an agent's activity reason or failing command was redacted before storage. kind lists the redacted kinds, comma-separated; the matched text is never recorded. |
| `[:kanban, :audit, :two_factor_enabled]` | event, legacy | `count` | `user_id` | A user turned on two-factor authentication. |
| `[:kanban, :audit, :two_factor_disabled]` | event, legacy | `count` | `user_id`, `method` | A user turned off two-factor authentication. |
| `[:kanban, :audit, :recovery_codes_regenerated]` | event, legacy | `count` | `user_id` | A user regenerated their recovery codes. |
| `[:kanban, :audit, :two_factor_recovery_code_used]` | event, legacy | `count` | `user_id` | A user signed in with a recovery code. |
| `[:kanban, :audit, :login_succeeded_two_factor]` | event, legacy | `count` | `user_id`, `method` | A user completed a two-factor sign-in. |
| `[:kanban, :audit, :two_factor_challenge_failed]` | event, legacy | `count` | `user_id`, `method` | A two-factor challenge failed. |
| `[:kanban, :audit, :permission_denied]` | event, legacy | `count` | `user_id`, `gate`, `organization_id` | A user was refused access by a permission gate. organization_id is set when the gate knows the Organization, such as a refused API token's. |
| `[:kanban, :audit, :sudo_mode_entered]` | event, legacy | `count` | `user_id` | A recently authenticated user passed a sudo-mode check. |
| `[:kanban, :audit, :audit_log_exported]` | event, legacy | `count` | `user_id`, `format` | An admin exported the audit log. |
| `[:kanban, :audit, :org_audit_log_exported]` | event, legacy | `count` | `user_id`, `organization_id`, `format`, `truncated`, `signed`, `key_id`, `sha256` | An org-admin exported their Organization's audit log. user_id is the org-admin; truncated is true when the row cap cut the file. signed is true for a signed zip, which also carries key_id, the signing key's id, and sha256, the SHA-256 of the export file inside the zip. |
| `[:kanban, :audit, :organization_created]` | event, legacy | `count` | `user_id`, `organization_id` | A site admin created an Organization. user_id is the site admin. |
| `[:kanban, :audit, :organization_updated]` | event, legacy | `count` | `user_id`, `organization_id` | A site admin changed an Organization's details. user_id is the site admin. |
| `[:kanban, :audit, :org_admin_appointed]` | event, legacy | `count` | `user_id`, `organization_id`, `member_user_id`, `account_created` | A site admin made a user an org-admin. user_id is the site admin, member_user_id the appointee. account_created is true when the appointee's account was created for the appointment. |
| `[:kanban, :audit, :org_admin_removed]` | event, legacy | `count` | `user_id`, `organization_id`, `member_user_id` | A site admin removed an org-admin. user_id is the site admin, member_user_id the removed user. |
| `[:kanban, :audit, :org_member_removed]` | event, legacy | `count` | `user_id`, `organization_id`, `member_user_id` | An org-admin removed an ordinary member from their Organization. user_id is the org-admin, member_user_id the removed user. |
| `[:kanban, :audit, :org_member_added]` | event, legacy | `count` | `user_id`, `organization_id`, `member_user_id`, `invitation_id` | A user joined an Organization by accepting an invitation. user_id and member_user_id are the joining user, invitation_id the accepted invitation. Recorded only when the acceptance created the membership. |
| `[:kanban, :audit, :org_workspace_created]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id` | An org-admin created a workspace for their Organization. user_id is the org-admin. |
| `[:kanban, :audit, :org_workspace_renamed]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id` | An org-admin renamed one of their Organization's workspaces. user_id is the org-admin. |
| `[:kanban, :audit, :org_workspace_archived]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id` | An org-admin archived one of their Organization's workspaces. user_id is the org-admin. |
| `[:kanban, :audit, :organization_policy_updated]` | event, legacy | `count` | `user_id`, `organization_id`, `old_values`, `new_values` | An org-admin changed their Organization's security policy. user_id is the org-admin; old_values and new_values hold only the fields that changed (require_two_factor, two_factor_grace_days, audit_retention_days, hide_titles_in_notifications, refuse_code_diffs). |
| `[:kanban, :audit, :archived_task_retention_changed]` | event, legacy | `count` | `user_id`, `organization_id`, `from_period`, `to_period` | An org-admin changed how long their Organization keeps archived tasks to a period no shorter than the one in force, which applied at once. user_id is the org-admin; a period is "site", "forever" or the number of days. |
| `[:kanban, :audit, :archived_task_retention_change_scheduled]` | event, legacy | `count` | `user_id`, `organization_id`, `from_period`, `to_period`, `effective_at`, `estimated_count` | An org-admin chose a shorter archived task retention period, which waits 7 days, or replaced a waiting one and restarted the wait. effective_at (ISO 8601, UTC) is when the next nightly run may apply it; estimated_count is about how many archived tasks it would delete then. |
| `[:kanban, :audit, :archived_task_retention_change_cancelled]` | event, legacy | `count` | `user_id`, `organization_id`, `to_period` | An org-admin cancelled the waiting archived task retention change, or replaced it with a period no shorter than the one in force. to_period is the cancelled change's period. |
| `[:kanban, :audit, :archived_task_retention_change_applied]` | event, legacy | `count` | `organization_id`, `from_period`, `to_period` | The nightly retention job applied an Organization's waiting archived task retention change once its 7 days were up. No actor: Stride applied it; a period is "site", "forever" or the number of days. |
| `[:kanban, :audit, :legal_hold_placed]` | event, legacy | `count` | `user_id`, `organization_id`, `hold_id`, `scope_type`, `scope_id`, `pauses_audit_retention` | An org-admin placed a legal hold on their Organization, one of its workspaces or one of its boards. user_id is the org-admin; scope_type is "organization", "workspace" or "board" and scope_id that row's id. The matter name and reason are never recorded. |
| `[:kanban, :audit, :legal_hold_release_requested]` | event, legacy | `count` | `user_id`, `organization_id`, `hold_id`, `release_request_id`, `scope_type`, `scope_id`, `effective_at` | An org-admin asked to release a legal hold, which waits 7 days. effective_at (ISO 8601, UTC) is when the next nightly run may release it. The note is never recorded. |
| `[:kanban, :audit, :legal_hold_release_cancelled]` | event, legacy | `count` | `user_id`, `organization_id`, `hold_id`, `release_request_id` | An org-admin cancelled a legal hold's waiting release request; the hold stays in place. |
| `[:kanban, :audit, :legal_hold_released]` | event, legacy | `count` | `organization_id`, `hold_id`, `release_request_id`, `scope_type`, `scope_id` | The nightly retention job released a legal hold once its release request's 7 days were up. No actor: Stride applied it. |
| `[:kanban, :audit, :legal_hold_deletion_refused]` | event, legacy | `count` | `user_id`, `organization_id`, `entity_type`, `entity_id`, `board_id`, `hold_ids` | A delete on a board under an active legal hold was refused. user_id is who tried; entity_type is "task", "comment", "attachment", "label", "column" or "board" and entity_id that row's id; hold_ids are the active holds covering board_id. Recorded after the rollback, so an attempt always leaves a trace. The matter name and reason are never recorded. |
| `[:kanban, :audit, :legal_hold_export_requested]` | event, legacy | `count` | `user_id`, `organization_id`, `hold_id`, `workspace_ids`, `board_ids` | An org-admin started an export of a legal hold's data: one workspace export for each workspace the hold covers, limited to its boards, recorded once per request. user_id is the org-admin; workspace_ids are those workspaces and board_ids the boards the hold covered when it was requested. The matter name and reason are never recorded. |
| `[:kanban, :audit, :legal_hold_custodian_removed]` | event, legacy | `count` | `organization_id`, `removed_user_id` | An account was deleted while an Organization it belonged to, by membership or as its managing Organization, had an active legal hold; one event per such Organization, written inside the deleting transaction before the user row went. removed_user_id is the deleted account; there is no actor. Its name and email are in the audit row only, never in telemetry or the log line. |
| `[:kanban, :audit, :import_action_refused]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `action`, `surface` | A Jira import action was refused because the person is not, or is no longer, an enabled org-admin of the destination workspace's Organization. user_id is who tried; action is the fixed name of the action from Kanban.Imports.Policy.actions/0; run_id is set when the action was on a run; surface is the entry point from Kanban.Plans.surfaces/0. With surface "oban" a background job of the run stopped: jobs act with the rights of the run's creator, so user_id is the creator, who may have done nothing. No free text is recorded. |
| `[:kanban, :audit, :import_bundle_fetched]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id`, `token_id` | An agent downloaded the frozen bundle of a Jira import rewrite through GET /api/import_rewrites/:id/bundle. user_id is the API token's creator, an enabled org-admin of the destination workspace's Organization; token_id is the API token's row id, never the token. A HEAD and a refused request write nothing; no Jira key, title or bundle content is recorded. |
| `[:kanban, :audit, :import_rewrite_file_downloaded]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id`, `file_id`, `token_id` | An agent downloaded a source file of a Jira import rewrite through GET /api/import_rewrites/:id/files/:file_id. user_id is the API token's creator, an enabled org-admin of the destination workspace's Organization; file_id is the stored file's row id; token_id is the API token's row id, never the token. A HEAD and a refused request write nothing; no Jira key, file name or contents is recorded. |
| `[:kanban, :audit, :import_draft_submitted]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id`, `token_id`, `task_count` | An agent's draft of a Jira import rewrite was accepted through POST /api/import_rewrites/:id/draft and the rewrite moved to drafted. user_id is the API token's creator, an enabled org-admin of the destination workspace's Organization; token_id is the API token's row id, never the token; task_count is the draft's task count. A refused draft writes nothing; no Jira key, title or draft content is recorded. |
| `[:kanban, :audit, :import_connection_created]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `connection_id` | An org-admin saved a Jira connection for a workspace on the Connect page. user_id is the org-admin; connection_id is the saved connection. The site, the account email and the API token are never recorded. |
| `[:kanban, :audit, :import_connection_deleted]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `connection_id`, `reason` | A Jira connection's stored credential was deleted. reason by_user: an org-admin deleted the connection on the Connect page, and user_id is the org-admin. reason expired: the daily import cleanup deleted a credential unused for 30 days, keeping the connection, and there is no user_id. Archiving a workspace deletes its connections without this event. The site, the account email and the API token are never recorded. |
| `[:kanban, :audit, :import_run_started]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id` | An org-admin started the fetch of a draft Jira import run (Save and fetch on its Scope page), which queued the job that reads its issues from Jira. user_id is the org-admin; run_id is the run. The site, the chosen projects and the API token are never recorded. |
| `[:kanban, :audit, :import_restricted_opted_in]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `issue_count`, `rewrite_allowed` | An org-admin opted in to restricted Jira issues, those with a security level or restricted to some people, for one import run; there are two separate opt-ins. rewrite_allowed false: to import them, confirmed on the run's Scope page, and issue_count is about how many Jira said the choice brings. rewrite_allowed true: to send those that have not started to the agent that rewrites them, confirmed on its Rewrite or import page, and issue_count is how many were kept from it until then. user_id is the org-admin. Turning a choice off again writes nothing. No Jira key, title or level name is recorded. |
| `[:kanban, :audit, :import_run_imported]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `board_count`, `task_count` | A Jira import run reached imported: the job that wrote its last destination board settled it, with at least one board written, in the same transaction. user_id is the run's creator, as whom the boards were written (none when that account was deleted); board_count is the boards written and task_count the tasks on them. No board name, Jira key or title is recorded. |
| `[:kanban, :audit, :import_archive_downloaded]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id` | An org-admin downloaded the archive of everything a Jira import run fetched (Download all Jira data on its run page). user_id is the org-admin; run_id is the run. Written once the stored file is open, before it is sent. A HEAD and a refused request write no such row; no Jira key, title or content is recorded. |
| `[:kanban, :audit, :import_report_downloaded]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `format` | An org-admin downloaded the report of a Jira import run from its run page. user_id is the org-admin; run_id is the run; format is json or csv. Written once the file is built, before it is sent. A HEAD and a refused request write no such row; no Jira key, title, file name or reason is recorded. |
| `[:kanban, :audit, :import_run_undone]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `board_count`, `task_count` | An org-admin undid an imported Jira run (Undo import on its run page): its jobs were cancelled and the boards it created were deleted with everything on them, along with its import links, in one transaction. user_id is the org-admin; board_count is the boards deleted and task_count the tasks on them. No board name, Jira key or title is recorded. |
| `[:kanban, :audit, :import_undo_refused]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `reason` | An org-admin's Undo import of an imported Jira run was refused: nothing was cancelled or deleted. reason legal_hold, the only one: an active legal hold covers a board the undo would delete; legal_hold_deletion_refused, written beside it, names the board and the holds by id. A person who may not undo is import_action_refused instead. user_id is the org-admin; run_id is the run, which stays imported. No board name, matter name, Jira key or title is recorded. |
| `[:kanban, :audit, :import_rewrite_signed_off]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id`, `dropped_count` | An org-admin signed off a drafted Jira import rewrite on its Rewrite page, which wrote its goal and tasks to the board's Backlog in the same transaction and moved the rewrite to signed_off. user_id is the org-admin; dropped_count is how many Jira keys and source ids they had marked dropped. The Jira keys marked dropped, dropped_issues, are kept in the audit row and the log line only, never in telemetry; no task text is recorded. |
| `[:kanban, :audit, :import_rewrite_sent_back]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id`, `dropped_count` | An org-admin sent a drafted Jira import rewrite back to the agent with a note on its Rewrite page, moving it to pending; the draft is kept. user_id is the org-admin; dropped_count is how many Jira keys and source ids they had marked dropped. The Jira keys marked dropped, dropped_issues, are kept in the audit row and the log line only, never in telemetry; the note is never recorded. |
| `[:kanban, :audit, :import_rewrite_rebuilt]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id` | An org-admin had the bundle of a pending or drafted Jira import rewrite built again, moving it to preparing until the new bundle replaces the old one; its draft and note are kept. user_id is the org-admin. No Jira key, title, draft text or note is recorded. |
| `[:kanban, :audit, :import_rewrite_draft_discarded]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id` | An org-admin discarded the draft of a drafted Jira import rewrite, moving it to pending: the draft, its coverage and their review marks are deleted, and the agent's bundle is kept. user_id is the org-admin. No Jira key, title or draft text is recorded. |
| `[:kanban, :audit, :import_rewrite_left_in_jira]` | event, legacy | `count` | `user_id`, `organization_id`, `workspace_id`, `run_id`, `rewrite_id` | An epic's not-started work, or a project's work with no epic, was left in Jira instead of rewritten. Written when an org-admin leaves a pending or drafted rewrite in Jira on the run page, and when Import creates the rewrite of a group left in Jira on the Rewrite or import page, then with the user who chose it (none when that account was deleted). rewrite_id is the rewrite; it is absent when the group's project had nothing else to import, so Import wrote no board for it and the row is written when Import starts. The reason given, left_in_jira_reason, is kept in the audit row only, never in telemetry or the log line; no Jira key or title is recorded. |
| `[:kanban, :audit, :retention_purge]` | event, legacy | `count` | `organization_counts`, `site_count`, `archived_task_count`, `archived_task_counts`, `saml_count`, `release_signup_count`, `failed_steps`, `audit_stream_skipped` | The daily retention job ran. organization_counts maps each Organization id with a retention period to the audit events removed; site_count (audit events with no Organization) is nil when that purge is not configured; archived_task_count is the archived tasks removed across every Organization's boards and the boards outside one, nil when no board had a retention period or the Organizations' periods could not be read; archived_task_counts lists one organization_id, archived_count and held_count (the archived tasks past the cutoff kept because a legal hold covers their board) for each Organization whose archived tasks were removed or kept by a hold; saml_count is the expired SAML requests and assertion IDs removed; release_signup_count is the unconfirmed release-list signups removed; failed_steps names any step that failed; audit_stream_skipped lists the Organization ids whose audit purge was skipped for the day because a streaming destination's lease could not be taken. |
| `[:kanban, :audit, :user_deleted]` | event, legacy | `count` | `user_id`, `member_user_id` | A site admin deleted an account. user_id is the site admin, member_user_id the deleted account. |
| `[:kanban, :audit, :user_delete_refused]` | event, legacy | `count` | `user_id`, `member_user_id`, `reason` | An account deletion was refused. user_id is the acting user, member_user_id the target account, reason why: unauthorized, cannot_delete_self, user_has_boards, last_admin, last_org_admin, owns_shared_board, personal_workspace_has_boards or not_found. |
| `[:kanban, :audit, :account_self_deleted]` | event, legacy | `count` | `user_id` | A user deleted their own account from the account settings. user_id is the deleted account; no email is recorded. |
| `[:kanban, :audit, :board_given_to_site_admin]` | event, legacy | `count` | `user_id`, `board_id`, `member_user_id` | An account deletion left a board that no enabled member could reach, so the earliest enabled site admin was made its owner. user_id is the deleted account, member_user_id the site admin. |
| `[:kanban, :audit, :sso_login]` | event, legacy | `count` | `user_id`, `organization_id`, `sso_connection_id`, `protocol` | A user signed in through their Organization's single sign-on connection. protocol is oidc or saml. |
| `[:kanban, :audit, :sso_login_refused]` | event, legacy | `count` | `organization_id`, `sso_connection_id`, `reason`, `protocol` | A single sign-on sign-in was refused. protocol is oidc or saml. reason is why: missing_flow, flow_expired, idp_error, state_mismatch, missing_code, connection_unavailable, provider_unreachable, unsafe_url, invalid_discovery, issuer_mismatch, unsupported_algorithms, invalid_jwks, unsupported_client_auth, token_exchange_failed, token_expired, invalid_token, invalid_claims, email_not_verified, domain_not_verified, user_disabled, membership_conflict (the user belongs to another Organization), scim_deprovisioned (SCIM ended the membership and has not re-activated it), site_admin (site admins never sign in through an identity provider) or plan_required; for SAML also missing_request, request_expired, request_used, response_too_large, invalid_response, unsafe_xml, unsupported_algorithms, status_not_success, destination_mismatch, signature_invalid, audience_mismatch, recipient_mismatch, in_response_to_mismatch, assertion_not_yet_valid, assertion_expired, unsupported_name_id (a transient NameID), assertion_replayed or browser_mismatch (the response was posted from a browser that did not start the sign-in). organization_id and sso_connection_id are set when the connection is known. |
| `[:kanban, :audit, :saml_assertion_replayed]` | event, legacy | `count` | `organization_id`, `sso_connection_id` | A SAML assertion that had already been accepted was posted again and refused. |
| `[:kanban, :audit, :sso_user_provisioned]` | event, legacy | `count` | `user_id`, `organization_id`, `sso_connection_id` | Single sign-on created an account and an Organization membership for a new user. user_id is the new account. |
| `[:kanban, :audit, :sso_account_linked]` | event, legacy | `count` | `user_id`, `organization_id`, `sso_connection_id` | Single sign-on linked an existing account to its identity provider and made it an Organization member if it was not one. An account with two-factor turned on is linked only after its code is accepted. |
| `[:kanban, :audit, :organization_domain_verified]` | event, legacy | `count` | `user_id`, `organization_id`, `domain` | An org-admin verified an email domain for their Organization through its DNS TXT record. user_id is the org-admin. |
| `[:kanban, :audit, :organization_domain_unverified]` | event, legacy | `count` | `organization_id`, `domain` | A verified email domain stopped being verified because the daily re-check did not find its DNS TXT record three times in a row. Single sign-on and SCIM stop accepting addresses on it until it is verified again. |
| `[:kanban, :audit, :sso_connection_updated]` | event, legacy | `count` | `user_id`, `organization_id`, `sso_connection_id`, `protocol`, `enabled`, `issuer_changed`, `credentials_changed` | An org-admin created or changed their Organization's single sign-on connection. user_id is the org-admin; protocol is oidc or saml; issuer_changed and credentials_changed say whether the issuer (the IdP entity id for SAML) and the client id or secret (the signing certificates for SAML) changed, never their values. |
| `[:kanban, :audit, :scim_token_created]` | event, legacy | `count` | `user_id`, `organization_id`, `scim_token_id` | An org-admin created a SCIM provisioning token for their Organization. user_id is the org-admin; the token value is never recorded. |
| `[:kanban, :audit, :scim_token_revoked]` | event, legacy | `count` | `user_id`, `organization_id`, `scim_token_id` | An org-admin revoked one of their Organization's SCIM provisioning tokens. user_id is the org-admin. |
| `[:kanban, :audit, :scim_auth_failed]` | event, legacy | `count` | `reason` | A SCIM request presented a missing, unknown or revoked bearer token. reason is missing_token, not_found or revoked. |
| `[:kanban, :audit, :scim_user_provisioned]` | event, legacy | `count` | `organization_id`, `scim_token_id`, `member_user_id`, `outcome` | A SCIM client provisioned a user. outcome is created (a new account managed by the Organization), linked (an existing account joined it) or reactivated (a deprovisioned user was restored). |
| `[:kanban, :audit, :scim_user_updated]` | event, legacy | `count` | `organization_id`, `scim_token_id`, `member_user_id`, `fields` | A SCIM client changed a user's attributes. fields names what changed (name, external_id), never the values. |
| `[:kanban, :audit, :scim_user_deprovisioned]` | event, legacy | `count` | `organization_id`, `scim_token_id`, `member_user_id`, `reason`, `disabled`, `api_credentials_revoked` | A SCIM client deprovisioned a user: their Organization membership, workspace memberships and board access there were removed. reason is deactivated or deleted; disabled is true when the account, managed by the Organization, was disabled with every session and API token revoked. |
| `[:kanban, :audit, :scim_group_updated]` | event, legacy | `count` | `organization_id`, `scim_token_id`, `workspace_id`, `added_count`, `removed_count` | A SCIM client changed the members of a Group, one of the Organization's workspaces. |
| `[:kanban, :audit, :audit_stream_destination_created]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind`, `start_from`, `include_personal_data` | An org-admin added an audit log streaming destination. start_from is where its first batch begins; include_personal_data is true when its events keep actor emails and IPs. The destination's name and host are stored, never sent to telemetry. |
| `[:kanban, :audit, :audit_stream_destination_updated]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind`, `changed` | An org-admin changed an audit log streaming destination. changed names the fields that changed, never their values. |
| `[:kanban, :audit, :audit_stream_destination_paused]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind` | An org-admin paused an audit log streaming destination. |
| `[:kanban, :audit, :audit_stream_destination_resumed]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind` | An org-admin resumed an audit log streaming destination. |
| `[:kanban, :audit, :audit_stream_destination_deleted]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind` | An org-admin deleted an audit log streaming destination. |
| `[:kanban, :audit, :audit_stream_signing_secret_rotated]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id` | An org-admin rotated a streaming destination's signing secret. The secret is never recorded. |
| `[:kanban, :audit, :audit_stream_batch_skipped]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind`, `events`, `http_status`, `first_event_id`, `last_event_id` | An org-admin skipped a batch a streaming destination rejected. events is how many were skipped, first_event_id and last_event_id the range, and http_status the destination's last response. |
| `[:kanban, :audit, :audit_stream_test_sent]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `outcome` | An org-admin sent a test event to a streaming destination. outcome is the coarse result of the request. |
| `[:kanban, :audit, :audit_stream_failing]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind`, `reason` | A streaming destination was marked Failing. Recorded by the system, so user_id is not set; reason is the fixed cause. |
| `[:kanban, :audit, :audit_stream_recovered]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `kind`, `reason` | A Failing streaming destination accepted a batch again. Recorded by the system, so user_id is not set. |
| `[:kanban, :audit, :audit_stream_gap]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `events`, `reason`, `from`, `to` | Audit events a streaming destination will never receive were recorded as a gap. events is how many; from and to bound the lost range; reason is the fixed cause. |
| `[:kanban, :audit, :audit_stream_gap_dismissed]` | event, legacy | `count` | `user_id`, `organization_id`, `destination_id`, `gap_id` | An org-admin dismissed a streaming destination's recorded gap. |
| `[:kanban, :audit, :audit_stream_cursors_reseeded]` | event, legacy | `count` | `user_id`, `organization_id`, `destinations` | An operator's release command re-seeded the Organization's streaming cursors after a database move. destinations is how many were re-seeded; user_id is not set. |
| `[:kanban, :audit, :device_signed_in]` | event, legacy | `count` | `user_id`, `organization_id`, `device_id`, `platform`, `device_class`, `app_version` | A phone or tablet signed in: POST /oauth/token redeemed an authorization code and created the device. platform, device_class and app_version are what the app reported. |
| `[:kanban, :audit, :device_refresh_reuse_detected]` | event, legacy | `count` | `user_id`, `organization_id`, `device_id` | A device's used refresh token was presented again, the sign of a stolen token, so Stride revoked the device and expired all of its tokens. |
| `[:kanban, :audit, :device_revoked]` | event, legacy | `count` | `user_id`, `organization_id`, `device_id`, `device_user_id`, `reason` | A device was revoked and its tokens expired. reason is sign_out (the app signed itself out), user (the person revoked it), org_admin (an Organization admin revoked it), reuse_detected (an old refresh token, or an authorization code that was already redeemed, was presented again), password_changed (the person reset or changed their password, which signs every device out) or account_disabled (a site admin disabled the account, or SCIM deprovisioning did, which signs every device out for good). user_id is who revoked it, or no one on a SCIM account_disabled row, or the device's owner on a reuse_detected row; device_user_id is whose device it was. |
| `[:kanban, :audit, :device_push_token_moved]` | event, legacy | `count` | `user_id`, `organization_id`, `device_id` | Another app install registered a push token one of this person's devices held, such as a phone handed to someone else without signing out, so the token moved to that install and this device gets no more pushes. user_id is the person who held it and device_id their device; who registered it is not recorded. |
| `[:kanban, :audit, :feature_flag_enabled]` | event, legacy | `count` | `user_id`, `flag`, `target_user_id`, `scope` | A site admin turned a feature flag on at /admin/feature-flags. flag is its name; scope is user (target_user_id is whose gate was added) or everyone (target_user_id is not set). |
| `[:kanban, :audit, :feature_flag_disabled]` | event, legacy | `count` | `user_id`, `flag`, `target_user_id`, `scope` | A site admin turned a feature flag off at /admin/feature-flags. flag is its name; scope is user (target_user_id is whose gate was removed) or everyone (the everyone gate was turned off and every user's own gate kept; target_user_id is not set). |
| `[:kanban, :audit, :review_approved]` | event, legacy | `count` | `user_id`, `organization_id`, `task_id`, `identifier`, `board_id`, `via`, `device_id`, `device_class`, `app_version`, `approval_key`, `files`, `changed_lines`, `max_files`, `max_files_set_by`, `max_changed_lines`, `max_changed_lines_set_by`, `device_checked` | A reviewer approved a task, on the web or in the app. via is web, ios or android; device_id, device_class and app_version are set only for the app; approval_key is true when the device's approval signature was verified; files and changed_lines are the change size. For the app, max_files and max_changed_lines are the limits that allowed it, left out where there was none, each with who set it (organization or stride), and device_checked is whether the device passed Apple's or Google's check. Review notes and titles are never recorded. |
| `[:kanban, :audit, :review_changes_requested]` | event, legacy | `count` | `user_id`, `organization_id`, `task_id`, `identifier`, `board_id`, `via`, `device_id`, `device_class`, `app_version`, `files`, `changed_lines` | A reviewer requested changes to a task, on the web or in the app. The same fields as review_approved, without approval_key. The review notes are never recorded. |
| `[:kanban, :audit, :approval_signature_rejected]` | event, legacy | `count` | `user_id`, `organization_id`, `task_id`, `board_id`, `device_id`, `device_class`, `reason` | An approval made in the app was refused at its signature check. reason is missing (no nonce or signature), invalid (the nonce was not issued to this device for this review, or the signature does not verify), expired or reused. The nonce and the signature are never recorded. |
| `[:kanban, :audit, :approval_limit_refused]` | event, legacy | `count` | `user_id`, `organization_id`, `task_id`, `board_id`, `device_id`, `device_class`, `files`, `changed_lines`, `size_unknown`, `max_files`, `max_files_set_by`, `max_changed_lines`, `max_changed_lines_set_by`, `device_checked` | An approval made in the app, or its challenge, was refused because the change is above the device's limits. files and changed_lines are the change size, and size_unknown is true when part of it could not be counted. max_files and max_changed_lines are the limits, left out where there was none, each with who set it (organization or stride); device_checked is whether the device passed Apple's or Google's check. Titles are never recorded. |

### Domain `audit_stream`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :audit_stream, :batch_delivered]` | event | `count`, `events`, `bytes`, `duration_ms` | `kind` | A destination accepted a batch of audit events. events is the number of events in the batch, bytes the events' JSON size before compression, one separator each, without the adapter's entry or envelope, and duration_ms how long the request took. kind is the destination's kind. |
| `[:kanban, :audit_stream, :batch_failed]` | event | `count`, `duration_ms` | `kind`, `outcome` | A batch of audit events was not accepted. outcome is the fixed failure class of the attempt, never the response body; duration_ms is how long the attempt took. kind is the destination's kind. |
| `[:kanban, :audit_stream, :lag_measured]` | event | `lag_seconds`, `events_waiting`, `events_above_horizon` | `kind` | A destination's delivery lag was measured. lag_seconds is the age of its oldest undelivered event, events_waiting the events not yet sent and events_above_horizon those committed too recently to send safely. kind is the destination's kind. |
| `[:kanban, :audit_stream, :gap_recorded]` | event | `count`, `events` | `kind`, `reason` | Audit events that a destination will never receive were recorded as a gap. events is how many were lost and reason the fixed cause. kind is the destination's kind. |

### Domain `board`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :board, :creation]` | event, legacy | `count` | `board_id`, `user_id` | A board was created. |
| `[:kanban, :board, :updated]` | event | `count` | `board_id`, `actor_user_id`, `fields` | A board owner changed a board's settings. fields lists the changed field names, never their values. |
| `[:kanban, :board, :deleted]` | event | `count` | `board_id`, `actor_user_id` | A board owner deleted a board, with its columns, tasks and memberships. |
| `[:kanban, :board, :field_visibility_changed]` | event | `count` | `board_id`, `actor_user_id`, `fields` | A board owner changed which task fields the board shows. fields lists the toggled field names. |
| `[:kanban, :board, :member_added]` | event | `count` | `board_id`, `user_id`, `access`, `actor_user_id` | A user was given access to a board. user_id is the member, actor_user_id the owner who added them. |
| `[:kanban, :board, :member_removed]` | event | `count` | `board_id`, `user_id`, `access`, `actor_user_id` | A user was removed from a board. access is the level they held. |
| `[:kanban, :board, :member_access_changed]` | event | `count` | `board_id`, `user_id`, `from_access`, `to_access`, `actor_user_id` | A board member's access level changed. |
| `[:kanban, :board, :member_cap_reached]` | event | `count` | `board_id`, `actor_user_id`, `via` | Adding a member to a free board was refused because plans are enforced and the board already has 3 or more members. via is :direct_add (an owner adding the member) or :invitation (the invitee accepting a board invitation). |

### Domain `column`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :column, :created]` | event | `count` | `board_id`, `column_id`, `actor_user_id` | A board owner added a column. |
| `[:kanban, :column, :updated]` | event | `count` | `board_id`, `column_id`, `actor_user_id`, `fields` | A board owner changed a column. fields lists the changed field names, never their values. |
| `[:kanban, :column, :deleted]` | event | `count` | `board_id`, `column_id`, `actor_user_id` | A column was deleted, along with its tasks. |
| `[:kanban, :column, :reordered]` | event | `count`, `column_count` | `board_id`, `actor_user_id` | A board's columns were reordered. column_count is the number of column ids given. |

### Domain `decision`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :decision, :acted_on]` | event | `count`, `wait_seconds` | `kind`, `action`, `via`, `task_id`, `board_id` | A person first acted on a decision, on the web or in the app. wait_seconds is the whole seconds from the decision's since to the action, never below 0; action is :approve, :request_changes, :move, :promote or :reply; via is :web, :ios or :android; task_id is left out for ready_empty. |

### Domain `decisions`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :decisions, :built]` | event | `count`, `duration` | `source` | Kanban.Decisions built a person's decisions. count is the items waiting before the 100-item cap; duration is in native time units; source is :api, :channel or :push. |

### Domain `device`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :device, :signed_in]` | event | `count` | `platform`, `device_class`, `redirect_kind` | A phone or tablet signed in: POST /oauth/token redeemed an authorization code and created the device. platform is ios or android, device_class phone or tablet, redirect_kind https (the claimed HTTPS redirect URI) or scheme (the legacy private-use scheme); never the device's name, the redirect URI, the code or the state. |
| `[:kanban, :device, :revoked]` | event | `count` | `platform`, `reason` | A device was revoked and its tokens expired. platform is ios or android; reason is :sign_out, :user, :org_admin, :reuse_detected (an old refresh token, or an authorization code that was already redeemed, was presented again) or :password_changed (the person reset or changed their password) or :account_disabled (a site admin or SCIM deprovisioning disabled the account). Never the device's name or an id. |

### Domain `digest`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :digest, :sent]` | event | `count` | `user_id`, `week` | The mailer accepted one user's weekly digest. week is the ISO week, such as "2026-W45". |
| `[:kanban, :digest, :fanout_completed]` | event | `count` | `week` | The weekly digest fan-out finished enqueuing. count is the number of recipients and may be 0. |

### Domain `export`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :export]` | span | `duration` on `:stop` and `:exception`; `row_count` on `:stop` | `kind`, `format` | An export attempt that built or tried to build a download; a HEAD emits none. kind is :archive_csv, :metrics_pdf, :workspace_metrics, :audit_log, :org_audit_log or :workspace_export, format the file type; row_count is measured for the archive CSV only. |

- `[:kanban, :export]` is a span: it emits `[:kanban, :export, :start]`, `[:kanban, :export, :stop]` and `[:kanban, :export, :exception]`.

### Domain `github`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :github, :issue_created]` | event | `count` | `outcome`, `reason` | An issue report to GitHub finished. outcome is :ok or :error, including when GitHub is not configured. reason is :none, :not_configured, :http_error or :transport_error, never the error text. |

### Domain `goal`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :goal, :created_with_tasks]` | event, legacy | `goal_count`, `task_count` | `goal_id`, `column_id` | A goal was created together with its child tasks. |
| `[:kanban, :goal, :completed]` | event | `count` | `goal_id`, `board_id` | The last child of a goal was completed. Emitted once per goal, after the completion commits. |
| `[:kanban, :goal, :promoted_to_ready]` | event | `count`, `task_count` | `goal_id`, `board_id` | A goal and its Backlog children were moved to Ready. task_count is the number of tasks moved. |
| `[:kanban, :goal, :after_goal_succeeded]` | event | `count`, `duration_ms` | `goal_id`, `board_id`, `source` | A goal's after_goal hook succeeded and the goal moved to Done. source is :agent for an agent report or :grace_worker when the grace window expired; duration_ms is the agent's reported run time. |
| `[:kanban, :goal, :manually_closed]` | event | `count` | `goal_id`, `board_id`, `actor_user_id` | A person marked a goal as finished after its after_goal hook failed. Emitted instead of after_goal_succeeded: no hook ran, so there is no duration. actor_user_id is the person. |
| `[:kanban, :goal, :after_goal_failed]` | event | `count`, `duration_ms` | `goal_id`, `board_id`, `exit_code` | An agent reported a failed after_goal hook. Only the exit code and duration are sent, never the hook's output. |
| `[:kanban, :goal, :grace_window_scheduled]` | event | `count`, `grace_window_ms` | `goal_id`, `board_id` | The after_goal grace window was scheduled for a goal whose last child completed. |
| `[:kanban, :goal, :grace_window_expired]` | event | `count` | `goal_id`, `board_id` | The after_goal grace window expired with no agent report, and the grace worker moved the goal to Done. |
| `[:kanban, :goal, :reassigned]` | event | `count`, `moved_count`, `skipped_count` | `goal_id`, `board_id`, `actor_user_id`, `assigned_to_id` | A goal and its unstarted children were reassigned. moved_count counts the children moved and skipped_count the claimed children left alone. |
| `[:kanban, :goal, :reprioritized]` | event | `count`, `moved_count`, `skipped_count` | `goal_id`, `board_id`, `actor_user_id`, `priority` | A goal and its unstarted children were given a new priority. moved_count counts the children changed and skipped_count the claimed children left alone. |
| `[:kanban, :goal, :reassignment_undone]` | event | `count`, `moved_count`, `skipped_count` | `goal_id`, `board_id`, `actor_user_id` | A goal reassignment was undone. moved_count counts the children restored and skipped_count those that could no longer be restored. |
| `[:kanban, :goal, :reprioritization_undone]` | event | `count`, `moved_count`, `skipped_count` | `goal_id`, `board_id`, `actor_user_id` | A goal reprioritization was undone. moved_count counts the children restored and skipped_count those that could no longer be restored. |

### Domain `import`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :import, :fetch]` | span | `duration` on `:stop` and `:exception`; `items`, `comments`, `api_calls`, `rate_limited` on `:stop` | `source`, `run_id`, `outcome` | One attempt of the Jira import fetch job. items and comments count what it staged, api_calls the requests it sent and rate_limited the 429s it met; outcome is :fetched, :failed, :cancelled, :snoozed (a 429), :queued (another fetch of the workspace was running or had waited longer), :retry or :skipped. |
| `[:kanban, :import, :write]` | span | `duration` on `:stop` and `:exception`; `tasks`, `comments`, `warnings` on `:stop` | `source`, `run_id`, `board_id`, `outcome` | One attempt of the Jira import job for one destination board. tasks counts the goals and tasks it wrote and comments the comments, warnings the comments it shortened or skipped (restricted or blank); outcome is :written, :already_written (an earlier attempt committed the board), :failed (the re-check or the writer refused it) or :skipped (the run was no longer importing or the board was already recorded), every count 0 but for :written; board_id is set only when this attempt wrote the board. No board name, Jira key or title is sent. |
| `[:kanban, :import, :attachments]` | span | `duration` on `:stop` and `:exception`; `copied`, `linked`, `failed`, `restricted`, `bytes` on `:stop` | `source`, `run_id`, `rewrite_id`, `board_id`, `outcome` | One attempt of the job that copies the source files of one Jira import rewrite, or of the job that copies the files of one imported board's issues, which has no rewrite_id. copied and bytes count the files this attempt stored; linked (a rule refused the file, or the import was set to leave its files in Jira, so it stays a link to Jira), failed (it could not be copied) and restricted (a restricted comment points at it, or may) count, for a rewrite, every such file and only on the attempt that froze the bundle, and for a board the files this attempt recorded, with restricted 0 until its files are settled; outcome is :frozen (a rewrite), :settled (a board), :retry, :snoozed (Jira's 429, or ten minutes of work), :failed (the staged issues could not be read) or :skipped (the rewrite or the run had moved on). No file name, Jira key or URL is sent. |
| `[:kanban, :import, :rewrite_drafted]` | event | `count`, `tasks`, `issues`, `uncovered`, `warnings` | `source`, `run_id`, `rewrite_id`, `outcome` | An agent submitted a draft of a Jira import rewrite through POST /api/import_rewrites/:id/draft. outcome is :accepted (the rewrite moved to drafted) or :refused (every count but count is 0); tasks, issues, uncovered and warnings count the draft's tasks, the Jira issues its coverage report names, the uncovered keys and source ids, and the computed warnings. No Jira key, title or draft text is sent. |
| `[:kanban, :import, :rewrite_decided]` | event | `count`, `tasks`, `dropped`, `left_out`, `hours_since_draft` | `source`, `run_id`, `rewrite_id`, `outcome` | An org-admin decided on a Jira import rewrite. outcome is :signed_off (its tasks were written to the board's Backlog), :sent_back (back to the agent with a note), :discarded (its draft deleted, back to the agent) or :left_in_jira; tasks counts the draft's tasks, dropped the keys and source ids marked dropped, left_out the tasks left out, and hours_since_draft the hours since the draft arrived (absent when there was none). No Jira key, title, note or reason is sent. |
| `[:kanban, :import, :run_undone]` | event | `count`, `boards`, `tasks` | `source`, `run_id` | An org-admin undid an imported Jira run (Undo import on its run page): the boards it created were deleted with everything on them, and its import links went with them. boards counts the boards deleted and tasks the tasks on them. No board name, Jira key or title is sent. |

- `[:kanban, :import, :fetch]` is a span: it emits `[:kanban, :import, :fetch, :start]`, `[:kanban, :import, :fetch, :stop]` and `[:kanban, :import, :fetch, :exception]`.
- `[:kanban, :import, :write]` is a span: it emits `[:kanban, :import, :write, :start]`, `[:kanban, :import, :write, :stop]` and `[:kanban, :import, :write, :exception]`.
- `[:kanban, :import, :attachments]` is a span: it emits `[:kanban, :import, :attachments, :start]`, `[:kanban, :import, :attachments, :stop]` and `[:kanban, :import, :attachments, :exception]`.

### Domain `legal_hold`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :legal_hold, :placed]` | event | `count` | `scope_type` | An org-admin placed a legal hold. scope_type is :organization, :workspace or :board. The Organization, matter name and reason are never sent. |
| `[:kanban, :legal_hold, :released]` | event | `count`, `duration_days` | `scope_type` | The nightly retention job released a legal hold once its release request's 7 days were up. duration_days is how long the hold was in place. The Organization, matter name and reason are never sent. |
| `[:kanban, :legal_hold, :deletion_refused]` | event | `count` | `entity_type` | A delete on a board under an active legal hold was refused, by the application's check or the database guard (KLH01). entity_type is :task, :comment, :attachment, :label, :column or :board. No id, Organization, matter name or reason is sent. |

### Domain `mcp`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :mcp, :request]` | span | `duration` on `:stop` and `:exception` | `method`, `outcome` | An MCP JSON-RPC message was handled. method is a fixed label, never the name the client sent, and outcome is set on stop; it is plan_required when the token's board needs an Organization. |

- `[:kanban, :mcp, :request]` is a span: it emits `[:kanban, :mcp, :request, :start]`, `[:kanban, :mcp, :request, :stop]` and `[:kanban, :mcp, :request, :exception]`.

### Domain `message`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :message, :created]` | event | `count` | `message_id`, `sender_user_id` | An administrator published a broadcast message. |
| `[:kanban, :message, :deleted]` | event | `count` | `message_id`, `sender_user_id` | A broadcast message was deleted, with its dismissals. sender_user_id is its author. |
| `[:kanban, :message, :dismissed]` | event | `count` | `message_id`, `user_id` | A user dismissed a broadcast message for the first time. Dismissing it again emits nothing. |

### Domain `metrics`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :metrics, :retention_completed]` | event | `count`, `batches` | `retention_days` | The daily metrics retention job finished. count is the number of metrics_events rows removed, batches the number of DELETE batches run. |

### Domain `notification`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :notification, :created]` | event | `count` | `notification_id`, `user_id`, `event_type`, `board_id`, `in_app` | A notification was saved for one recipient. user_id is the recipient; in_app is false for an email-only row; board_id is absent for a board-less type. |
| `[:kanban, :notification, :read]` | event | `count` | `notification_id`, `user_id`, `event_type` | A user marked an unread notification read. Marking a read one again emits nothing. |
| `[:kanban, :notification, :all_read]` | event | `count` | `user_id` | A user marked all their notifications read. count is the number marked and may be 0. |
| `[:kanban, :notification, :preference_updated]` | event | `count` | `user_id`, `event_type`, `in_app`, `mail` | A user's delivery preference for one event type changed. in_app and mail are the saved flags; saving the same flags again emits nothing. |
| `[:kanban, :notification, :unsubscribed]` | event | `count` | `user_id`, `event_type` | Email for one event type was turned off from an unsubscribe link. user_id comes from the verified link. |
| `[:kanban, :notification, :email_sent]` | event | `count` | `notification_id`, `user_id`, `event_type` | The mailer accepted a notification email. |
| `[:kanban, :notification, :email_skipped]` | event | `count` | `notification_id`, `reason` | A notification email job sent nothing. reason is :not_found, :already_emailed, :user_disabled, :user_unconfirmed, :not_a_member, :unsubscribed or :plan_locked (a free board, or a board-less notification whose user has no paid access, while plans are enforced). |
| `[:kanban, :notification, :email_failed]` | event | `count` | `notification_id`, `user_id`, `event_type`, `error` | One notification email delivery attempt failed. error is :permanent_failure, :temporary_failure, :retries_exceeded or :delivery_failed, never the raw mailer reason. |

### Domain `organization`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :organization, :created]` | event | `count` | `organization_id`, `actor_user_id` | A site admin created an Organization. actor_user_id is the site admin. |
| `[:kanban, :organization, :updated]` | event | `count` | `organization_id`, `actor_user_id`, `fields` | A site admin changed an Organization's details. fields lists the changed field names, never their values. |
| `[:kanban, :organization, :member_added]` | event | `count` | `organization_id`, `user_id`, `role`, `actor_user_id`, `account_created` | A user joined an Organization with role, as a new member or a newly appointed org-admin. actor_user_id is the site admin, or the joining user. account_created is true when the account was created for the appointment. |
| `[:kanban, :organization, :member_removed]` | event | `count` | `organization_id`, `user_id`, `role`, `actor_user_id` | A user's Organization membership was deleted. role is the role they held. actor_user_id is the site admin who removed an org-admin, or the org-admin who removed a member. |
| `[:kanban, :organization, :workspace_created]` | event | `count` | `organization_id`, `workspace_id` | An org-admin created a workspace for their Organization. |
| `[:kanban, :organization, :workspace_renamed]` | event | `count` | `organization_id`, `workspace_id` | An org-admin renamed one of their Organization's workspaces. The name is never in the metadata. |
| `[:kanban, :organization, :workspace_archived]` | event | `count` | `organization_id`, `workspace_id` | An org-admin archived one of their Organization's workspaces. |

### Domain `plan`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :plan, :feature_refused]` | event | `count` | `feature`, `surface` | A plan check refused a paid feature because plans are enforced and the board, user or workspace is on the free plan. feature is one of Kanban.Plans.features/0 and surface names the entry point, never a board, user or workspace. |
| `[:kanban, :plan, :locked_feature_clicked]` | event | `count` | `feature` | A signed-in user followed a locked feature's Available to organizations prompt. feature is one of Kanban.Plans.features/0; the user is never sent, each user counts at most once per feature a week, and cross-site requests and visits while plan enforcement is off are not counted. |

### Domain `program`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :program, :created]` | event | `count` | `program_id`, `actor_user_id` | A user created a program. actor_user_id is its owner. |
| `[:kanban, :program, :updated]` | event | `count` | `program_id`, `actor_user_id`, `fields` | A program's owner changed it. fields lists the changed field names, never their values; saving no change emits nothing. |
| `[:kanban, :program, :target_assigned]` | event | `count` | `program_id`, `target_id`, `actor_user_id` | A program's owner added a target to it. Assigning a target to the program it is already in emits nothing. |
| `[:kanban, :program, :target_unassigned]` | event | `count` | `program_id`, `target_id`, `actor_user_id` | A target left a program: its program's owner removed it, or its own owner took it out. actor_user_id is whoever removed it; program_id is the program it left; a target in no program emits nothing. |

### Domain `pubsub`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :pubsub, :broadcast]` | event, legacy | `count` | `event`, `task_id`, `board_id` | A task, comment or attachment change was broadcast over PubSub. |

### Domain `push`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :push, :settings_changed]` | event | `count` | `mode`, `fields`, `via` | A person changed their push settings. mode is :decisions or :every after the change; fields names the settings and push switches that changed, never their values; via is :ios, :android or :web. |
| `[:kanban, :push, :sent]` | event | `count` | `platform`, `event_type` | A push service accepted one notification push for one device. platform is :ios or :android; event_type is the notification's event type, or :quiet_hours_summary for the summary sent when quiet hours end. |
| `[:kanban, :push, :failed]` | event | `count` | `platform`, `event_type`, `reason` | A notification push, or the summary sent when quiet hours end (event_type :quiet_hours_summary), to one device was not accepted. reason is a bounded atom such as :unregistered (the token was cleared), :rate_limited, :unavailable, :not_configured or :rejected. |
| `[:kanban, :push, :held]` | event | `count` | `event_type`, `reason` | A notification push was held at send time and not sent. reason is :mode (the push switch was turned off), :quiet_hours (the recipient's quiet hours held a decision push; an update push waits for them to end and emits nothing until it is sent) or :resolved (the decision was no longer open, or the wait, silence or hook failure was over). |
| `[:kanban, :push, :summarized]` | event | `count` | `outcome` | The summary push for one ended quiet period was taken. outcome is :sent, :failed, :nothing_waiting, :no_device, :switched_off, :plan_locked or :user_inactive. |
| `[:kanban, :push, :goal_followed]` | event | `count` | `via` | A device started following a goal's progress outside the app, or followed it again. via is :ios or :android. A refused follow emits nothing. |
| `[:kanban, :push, :goal_progress_attempted]` | event | `count` | `platform`, `result` | One try to send a message about a followed goal's progress, the last one included, to one device. platform is :ios or :android; result is :sent, :unregistered (the token is dead), :rate_limited or :unavailable (it is tried again later), or another bounded reason such as :not_configured or :rejected. |

### Domain `rate_limit`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :rate_limit, :denied]` | event | `count` | `surface` | A rate-limit check refused a request. surface names the limited action, never the key, IP address or identity. |

### Domain `retention`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :retention, :archived_tasks_purged]` | event | `count`, `tasks`, `held` | none | The nightly retention job finished its archived-task step while at least one board had a retention period; a failed step counts as 0 and the retention_purge failed_steps names it. count is 1, tasks the archived tasks removed across every board, held the archived tasks past the cutoff kept because a legal hold covers their board. It carries no Organization id; the retention_purge audit event has the per-Organization counts. |

### Domain `review`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :review, :structured_used]` | event, legacy | `count` | `task_id`, `identifier` | A task's review report, built from the structured review block, was shown. |
| `[:kanban, :review, :fallback_used]` | event, legacy | `count` | `task_id`, `identifier` | A task's review report, parsed from the legacy review summary, was shown. |
| `[:kanban, :review, :phone_approval_refused]` | event | `count`, `files`, `changed_lines` | `task_id`, `board_id`, `device_class` | The large-change guard refused an approval made in the app: the change is above the device's limit of files or of changed lines, or part of it could not be counted. files and changed_lines are its size; device_class is phone or tablet. |
| `[:kanban, :review, :approval_signature_rejected]` | event | `count` | `task_id`, `board_id`, `device_class`, `reason` | An app approval was refused at its signature check. reason is :missing, :invalid, :expired or :reused; device_class is phone or tablet. Never the nonce or the signature. |

### Domain `review_diff_panel`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :review_diff_panel, :opened]` | event, legacy | `system_time`, `count` | `task_id` | A reviewer opened the diff panel for a task in the review queue. |
| `[:kanban, :review_diff_panel, :closed]` | event, legacy | `system_time`, `count` | `task_id` | A reviewer closed the diff panel in the review queue. |

### Domain `status`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :status, :viewed]` | event | `count` | `surface`, `via` | A device read one of the app's status screens. surface is :programs (the programs list), :program (one program's target status), :targets (the targets list), :target (one target's goal status), :goals (the goals list) or :goal (one goal's task status); via is :ios or :android. |

### Domain `target`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :target, :created]` | event | `count` | `target_id`, `actor_user_id` | A user created a delivery target. actor_user_id is its owner. |
| `[:kanban, :target, :updated]` | event | `count` | `target_id`, `actor_user_id`, `fields` | A target's owner changed it. fields lists the changed field names, never their values; saving no change emits nothing. |
| `[:kanban, :target, :archived]` | event | `count` | `target_id`, `actor_user_id` | A target's owner archived an active, complete target. |
| `[:kanban, :target, :unarchived]` | event | `count` | `target_id`, `actor_user_id` | A target's owner restored an archived target. |
| `[:kanban, :target, :goal_assigned]` | event | `count` | `target_id`, `goal_id`, `board_id`, `actor_user_id` | A goal was attached to a target. board_id is the goal's board; assigning the target a goal already has emits nothing. |
| `[:kanban, :target, :goal_unassigned]` | event | `count` | `target_id`, `goal_id`, `board_id`, `actor_user_id` | A goal was detached from its target. target_id is the target it left; a goal with no target emits nothing. |
| `[:kanban, :target, :status_changed]` | event | `count` | `target_id`, `from_status`, `to_status` | The status sweep recorded a new delivery status for a target. from_status is nil on the first observation; both are :on_track, :at_risk, :missed or :complete. |
| `[:kanban, :target, :dependency_added]` | event | `count` | `target_id`, `predecessor_id`, `actor_user_id` | A target's owner made it depend on another target. target_id is the dependent, predecessor_id the target it waits for; a refused add emits nothing. |
| `[:kanban, :target, :dependency_removed]` | event | `count` | `target_id`, `predecessor_id`, `actor_user_id` | A target's owner removed one of its dependencies. target_id is the dependent, predecessor_id the target it no longer waits for; removing a missing edge emits nothing. |
| `[:kanban, :target, :forecast_computed]` | event | `count`, `duration_ms`, `trials` | `target_id`, `program_id`, `outcome` | Kanban.Forecasts stored a target's or program's Monte Carlo forecast. A target's forecast carries its target_id and its program_id (nil when in no program); a program's carries program_id and a nil target_id. outcome is :forecast, :beyond_horizon, :nothing_remaining or :no_throughput; trials is 0 when nothing was simulated. Deleting the row of a missing or archived subject emits nothing. |

### Domain `task`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :task, :creation]` | event, legacy | `count` | `task_id`, `column_id` | A task was created. |
| `[:kanban, :task, :archived]` | event, legacy | `count` | `task_id`, `identifier`, `via`, `goal_id` | A task was archived, directly, in bulk (via: :bulk) or with its goal (via: :goal_cascade). |
| `[:kanban, :task, :unarchived]` | event, legacy | `count` | `task_id`, `identifier` | A task was restored from the archive. |
| `[:kanban, :task, :bulk_archived]` | event, legacy | `count` | `board_id` | A batch of completed tasks on a board was archived. count is the number of tasks archived and may be 0. |
| `[:kanban, :task, :completed]` | event, legacy | `count` | `task_id`, `completed_by` | An agent completed a task. |
| `[:kanban, :task, :moved_to_review]` | event, legacy | `count`, `time_spent_minutes` | `task_id`, `completed_by_id` | A completed task moved to the Review column. time_spent_minutes is an integer, or absent when unknown. |
| `[:kanban, :task, :returned_to_doing]` | event, legacy | `count` | `task_id`, `reviewed_by`, `review_status` | A reviewed task was sent back to Doing. |
| `[:kanban, :task, :changed_files_missing]` | event, legacy | `count` | `task_id`, `identifier`, `board_id` | A task reached review reporting changed files but with no uploaded diff. |
| `[:kanban, :task, :updated]` | event | `count` | `task_id`, `board_id`, `fields`, `source`, `actor_user_id` | A task was edited in the UI (source :ui) or through the API (:api). fields lists the changed field names, never their values. |
| `[:kanban, :task, :moved]` | event | `count` | `task_id`, `board_id`, `from_column_id`, `to_column_id` | A task was moved from one column to another. |
| `[:kanban, :task, :reordered]` | event | `count`, `task_count` | `task_id`, `column_id`, `board_id` | Tasks were reordered within one column: one task (with task_id) or a whole column (with task_count, the number of task ids given). |
| `[:kanban, :task, :deleted]` | event | `count` | `task_id`, `board_id` | A task was deleted. |
| `[:kanban, :task, :claimed]` | event | `count` | `task_id`, `board_id`, `user_id` | A task was claimed, through the API or the MCP server. user_id is the claiming user. |
| `[:kanban, :task, :unclaimed]` | event | `count` | `task_id`, `board_id`, `user_id`, `has_reason` | A claimed task was released back to Ready. has_reason says whether a reason was given; the reason itself is never sent. |
| `[:kanban, :task, :claim_expired]` | event | `count` | `task_id`, `board_id`, `user_id` | A claim expired before the task was completed. Emitted once per claim; user_id is the assignee whose claim expired. |
| `[:kanban, :task, :review_approved]` | event | `count` | `task_id`, `board_id`, `reviewer_user_id`, `via`, `device_class` | A reviewer approved a task, on the web or in the app. via is web, ios or android; device_class is phone or tablet, nil on the web. Emitted once per approval. |
| `[:kanban, :task, :review_changes_requested]` | event | `count` | `task_id`, `board_id`, `reviewer_user_id`, `via`, `device_class` | A reviewer requested changes to a task, on the web or in the app. via is web, ios or android; device_class is phone or tablet, nil on the web. The review notes are never sent. |
| `[:kanban, :task, :comment_created]` | event | `count` | `task_id`, `board_id`, `comment_id`, `user_id`, `by_agent` | A comment was added to a task. user_id is the author and by_agent says whether an agent wrote it; the comment text is never sent. |
| `[:kanban, :task, :unblocked]` | event | `count` | `task_id`, `board_id` | A blocked task became unblocked because the last of its dependencies was completed. |

### Domain `telemetry`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :telemetry, :metadata_dropped]` | event | `count` | `event_name`, `reason`, `keys` | Kanban.Telemetry dropped metadata keys from an event, because they were forbidden or undeclared. count is the number of keys dropped. Carries key names only, never values. |

### Domain `user`

| Event | Kind | Measurements | Metadata | Description |
|---|---|---|---|---|
| `[:kanban, :user, :registration]` | event, legacy | `count` | `user_id` | A user registered. |
| `[:kanban, :user, :login]` | event, legacy | `count` | `user_id` | A user signed in through the browser. Renewing an existing session token does not count. |
| `[:kanban, :user, :logged_out]` | event | `count` | `user_id` | A user signed out of the browser. user_id is absent when nobody was signed in. |
| `[:kanban, :user, :sessions_revoked]` | event | `count` | `user_id` | A user's open sessions were disconnected after a password change or reset. count is the number of tokens revoked and may be 0; user_id is absent when no token names the user. |
| `[:kanban, :user, :password_changed]` | event | `count` | `user_id` | A signed-in user changed their password. |
| `[:kanban, :user, :password_reset_completed]` | event | `count` | `user_id` | A user set a new password through a password reset link. |
| `[:kanban, :user, :email_change_requested]` | event | `count` | `user_id` | A user asked to change their email address and a confirmation link was sent. Neither address is sent. |
| `[:kanban, :user, :email_changed]` | event | `count` | `user_id` | A user confirmed an email change and their address was updated. Neither address is sent. |
| `[:kanban, :user, :confirmed]` | event | `count` | `user_id` | A user confirmed their account. |
| `[:kanban, :user, :name_changed]` | event | `count` | `user_id` | A user changed their display name. The name itself is never sent. |
| `[:kanban, :user, :type_changed]` | event | `count` | `user_id`, `from_type`, `to_type` | A user's type changed, for example from :user to :admin. It carries no actor_user_id, because update_user_type/2 is not given one. |
| `[:kanban, :user, :disabled]` | event | `count` | `user_id`, `actor_user_id` | An administrator disabled an enabled user. user_id is the user, actor_user_id the administrator. |
| `[:kanban, :user, :enabled]` | event | `count` | `user_id`, `actor_user_id` | An administrator enabled a disabled user. user_id is the user, actor_user_id the administrator. |
| `[:kanban, :user, :deleted]` | event | `count` | `user_id`, `actor_user_id` | An administrator deleted a user. user_id is the deleted user's id, actor_user_id the administrator. |
<!-- event-reference:end -->
