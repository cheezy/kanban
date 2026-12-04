# Security Review Baseline & Surface Inventory

This is a dated record for operators running Stride and for security
reviewers: what the G309 review checked on 2026-07-06. It is not current
guidance. Sections 1 to 5 are left as they were recorded, and
[Changes since the baseline](#6-changes-since-the-baseline) lists the figures
and surfaces that have changed since.

> Foundation artifact for the comprehensive security review tracked under Stride
> goal **G309** (review) and **G310** (remediation). This document is the shared
> attack-surface map and the known-good tooling baseline that the nine domain
> reviews (W1592–W1600) each drill into. Findings are diffs against the state
> recorded here.
>
> **Task:** W1591 · **Date:** 2026-07-06 · **Toolchain:** Elixir 1.20.2-otp-28,
> Erlang/OTP 28 (system), against `~> 1.20` requirement in `mix.exs`.

## 1. Tooling baseline (known-good starting point)

All security tooling was run against the working tree at review start. This is
the reference state — any *new* finding is a regression against a green baseline.

| Tool | Command | Result |
|------|---------|--------|
| Sobelow (static analysis) | `mix sobelow` (reads `.sobelow-conf`) | **SCAN COMPLETE — no findings.** Config: `threshold: :low`, empty `ignore` list, empty `ignore_files`, `skip: true` — every check runs; only the 20 triaged false positives fingerprinted in `.sobelow-skips` are suppressed (see the Sobelow 0.16.0 triage below). |
| Dependency CVE audit | `mix deps.audit` | **No vulnerabilities found.** |
| Retired/advisory packages | `mix hex.audit` | **No retired or security-advisory packages found.** |
| Outdated dependencies | `mix hex.outdated` | **All 35 dependencies up-to-date** (current == latest for every dep). |

### Tooling-hygiene note (candidate finding — Domain 7) — RESOLVED (W1683)

The invocation guides once referenced a mistyped Sobelow config filename
(`…-config` instead of the on-disk `.sobelow-conf`, no `ig`). Sobelow's
`--config` flag reads `.sobelow-conf` by its own fixed convention and ignores
the trailing positional argument, so the scan always ran against the intended
config regardless. W1683 corrected the stray reference in `.stride_dev.md` (the
CI workflow already used `.sobelow-conf`), so every tracked invocation now names
the real file. Not a vulnerability — logged here and under the
secrets/config/deploy domain (W1598) as tooling hygiene.

**Update (Sobelow 0.16.0):** 0.16.0 parses its arguments strictly and fails
with `Invalid Sobelow arguments: [".sobelow-conf"]` on any positional argument,
so the trailing filename is no longer ignored — it aborts the scan before it
runs. `--config` is a boolean flag that always reads `.sobelow-conf` from the
project root, so every invocation is now the bare `mix sobelow --config`.

### Sobelow 0.16.0 triage — 20 low-confidence findings, all false positives

0.16.0 added raw-output detection in HEEx templates and inline `~H` sigils,
which surfaced 20 pre-existing low-confidence findings. Each was reviewed and
none is exploitable, so they are recorded in `.sobelow-skips` (fingerprinted —
a changed or new sink at the same site reports again) with `skip: true` in
`.sobelow-conf`:

| Finding | Location | Why it is safe |
|---|---|---|
| 10 × `XSS.Raw` | `page_html/workflows.html.heex` | `gettext` strings with fixed link/span markup substituted in; no user input |
| 5 × `XSS.Raw` | `metrics_pdf_html/*.html.heex` (4), `workspace_metrics_pdf_html/report.html.heex` | Inlined static CSS from `shared_pdf_css/0` / `pdf_css/0` |
| `XSS.Raw` | `page_html/changelog.html.heex:52` | `priv/changelog/body.html`, read at compile time from the repo |
| `XSS.Raw` | `resources_live/components.ex:234` | Static how-to data; `render_markdown/1` HTML-escapes before converting |
| 2 × `XSS.Raw` | `components/review_report_panel.ex:119,195` | Agent-submitted `review_report`, but `MDEx.to_html/1` defaults to unsafe-off: raw HTML becomes `<!-- raw HTML omitted -->` and `javascript:` URLs are emptied (guarded by `review_report_panel_test.exs`) |
| `XSS.SendResp` | `metrics_pdf_controller.ex:127` | Served as `application/pdf` with `content-disposition: attachment`; 0.16.0 keeps PDF sinks at low confidence by design |

If a future change makes any of these sites render untrusted input without
escaping or sanitising it, remove its line from `.sobelow-skips` rather than
re-marking it.

## 2. Routes, pipelines, and auth boundaries

Source: `lib/kanban_web/router.ex`. The pipelines below, and the trust boundary
each route sits behind, are the single most important fact for the authz reviews.

### Pipelines

| Pipeline | Plugs (security-relevant) | Trust level |
|----------|---------------------------|-------------|
| `:browser_headers` | `put_secure_browser_headers` (with placeholder `default-src 'self'; frame-ancestors 'self'` CSP), `CspNonce` (its policy also ends in `frame-ancestors 'self'`: Phoenix 1.8 sends no X-Frame-Options, so the replaced default's anti-framing rule is restated) | Piped through first by every `:browser` route, ahead of `:browser` (D467). It must be its own pipeline: `protect_from_forgery` raises inside `:browser`, the router re-raises with the conn as it entered that pipeline, so headers set inside `:browser` were lost and the CSRF 403 page went out with no CSP, Referrer-Policy or X-Content-Type-Options. `test/kanban_web/browser_headers_pipeline_test.exs` enforces the order. `:browser` carries a `sobelow_skip ["Config.Headers"]` because of the move |
| `:browser` | `fetch_session`, `protect_from_forgery` (CSRF), `fetch_current_scope_for_user`, `Locale` | Session-cookie auth; CSRF-protected |
| `:put_google_ads` | `PutGoogleAds` (W2945, W3021): widens the CSP with the exact Google origins from `KanbanWeb.GoogleAds.csp_sources/0` when Google Ads is enabled for the visitor, and the exact Meta origins from `KanbanWeb.MetaPixel.csp_sources/0` when the Meta Pixel is, merged into one `put_policy/2` call | Piped through after `:browser` by `/`, `/pricing`, `/resources` (index only), `/users/register` and `/users/confirmation-pending`, each in a nested scope. Never on `:browser` or a whole scope; `test/kanban_web/plugs/put_google_ads_test.exs` pins the five routes |
| `:api_json` | `put_format "json"` only (D351) | Piped through first by both `/api` scopes, ahead of `:api` / `:api_public`. It pins the response format so a rejected `Accept` header renders a 406 through `ErrorJSON` (fixed `error` + `message`, no echo) instead of crashing in `ErrorHTML`. It must be its own pipeline: the router re-raises with the conn as it entered the failing pipeline, so a pin inside `:api` would be lost. Never on `:browser` |
| `:api` | `accepts ["json"]`, `ApiTelemetry`, **`AuthenticateApiToken`** | Bearer-token auth (the agent surface). The 406 from `accepts` fires before `AuthenticateApiToken`, so it reveals nothing about token validity, and before `ApiTelemetry`, so 406s are not counted in API telemetry |
| `:api_public` | `accepts ["json"]`, `ApiTelemetry` | **Unauthenticated** — only `/api/agent/onboarding` and `/api/openapi.json` |
| `:saml` | `fetch_session`, `RemoteClientIp`, `fetch_flash`, `put_secure_browser_headers` (`default-src 'none'; frame-ancestors 'none'`); **no** `protect_from_forgery` (W2246) | **Unauthenticated** — only `POST /users/sso/saml/:organization_id/acs`, the identity provider's cross-site POST. CSRF is replaced by the signed SAML response, the server-stored request found by RelayState, and a signed SameSite=None cookie binding that RelayState to the browser (`Kanban.SSO.SAMLLogin`); rate limited on `:sso` |
| (admin overlay) | `:browser` + `require_authenticated_user` + `require_admin_user` | Admin-only |

### Endpoint plugs and error rendering

Source: `lib/kanban_web/endpoint.ex`. These run on every request **before** the
router, so no pipeline above applies to an error they raise.

- **`KanbanWeb.Plugs.Parsers`** (D353) wraps `Plug.Parsers`. On an `/api` path
  a parse failure (malformed query string or body: 400; body over the limit:
  413) is re-raised as a `Plug.Conn.WrapperError` carrying the conn with its
  format pinned to json, so `Phoenix.Endpoint.RenderErrors` renders it through
  `ErrorJSON` (fixed `error` + `message`, no echo of the query, body or
  exception) whatever the `Accept` header says. The status is unchanged. On
  the agent API the pin is applied only on failure, so an unrouted `/api`
  path that parses still renders the HTML 404. `/api/me` and `/oauth` (except
  the browser's `/oauth/authorize` and `/oauth/callback` and the paths under
  each) are pinned before
  parsing (D462), so an unrouted path there answers that API's fixed JSON
  404, with the `no-store` cache headers those scopes set. The browser's
  `/oauth/authorize` and `/oauth/callback` pages are not pinned, but get
  `cache-control: no-store`
  before parsing (D463), so the redirects and errors sent before
  `OAuthController` runs are uncacheable too. `KanbanWeb.PathScope` decides
  the scope on decoded segments; no other browser path is pinned.
- **It must be the first plug that parses the query string.**
  `Phoenix.LiveDashboard.RequestLogger` calls `fetch_query_params`, so it sits
  after the parsers; moved back above them, a malformed query on `/api` would
  raise outside the wrapper and render as HTML. (Dev-tool cost only: the
  LiveDashboard request-logger stream no longer shows the request-start line.)
- **`ErrorHTML` has a `render/2` fallback** (D353) for every status without a
  template (400, 406, 413, 415 and any other). It renders the shared
  `error_page/1` chrome with fixed, translated wording and the status code
  only: nothing from the request or the exception reaches the page. Before it,
  such a status crashed the render and the client got a 500.
- `render_errors` keeps `html` first and `debug_errors` stays off outside dev;
  verify pre-router errors with `assert_error_sent/2`, which uses the
  production render path. See [`docs/error-pages.md`](error-pages.md).

### Route → boundary map

- **Public, unauthenticated (`:browser`, no auth):** marketing pages (`/`,
  `/about`, `/pricing`, `/privacy`, `/security`, `/terms`, `/product`,
  `/workflows`, `/changelog`, `/tango`, `/acceptable-use`), `POST /locale/:locale`.
- **Public LiveViews (`:current_user` / `:public` / `:public_app_shell`):**
  register, log-in, confirm, forgot/reset-password, confirmation-pending,
  `/issue`, `/resources`, `/resources/:id`. These mount `current_scope` but do
  **not** require auth — validation of what an anonymous user can see/do here
  belongs to the auth review (W1592).
- **Authenticated (`:require_authenticated_user`):** all `/boards*`, `/agents`,
  `/review`, `/metrics*`, `/users/settings*`, the metrics/archive export
  controllers, `POST /users/update-password`.
- **Admin-only (`require_admin_user`):** `/admin/messages`, LiveDashboard
  (`/admin/dashboard`), ErrorTracker (`/admin/errors`).
- **Dev-only (compile-gated `:dev_routes`):** Swoosh mailbox preview at
  `/dev/mailbox`. Confirm this cannot compile into production (W1598).
- **API, token-authenticated (`:api`):** the full task lifecycle — `next`,
  `claim`, `batch`, `unclaim`, `complete`, `changed_files`, `mark_reviewed`,
  `mark_done`, `after_goal`, dependency/tree reads, and the `resources "/tasks"`
  CRUD (index/show/create/update).
- **API, public (`:api_public`):** `GET /api/agent/onboarding` and
  `GET /api/openapi.json` (W2225) only. The spec is served from a fixed priv
  path and must carry no tokens, internal hostnames or undocumented routes;
  `open_api_contract_test.exs` enforces the hygiene and that every route's
  `bearerAuth` requirement matches its pipeline.

## 3. Per-domain surface inventory

Each domain review below has a concrete, non-exhaustive starting file list.
"Verify held" means confirm a previously-shipped hardening still stands.

### W1592 — Authentication & session management
- `lib/kanban_web/user_auth.ex` — scope plugs, `on_mount` hooks, remember-me, `renew_session`.
- `lib/kanban_web/controllers/user_session_controller.ex` — login, logout, register, `update_password`.
- `lib/kanban/accounts.ex`, `lib/kanban/accounts/user.ex` — credential verification, confirmation gate, password reset.
- `lib/kanban/api_tokens.ex`, `lib/kanban/api_tokens/api_token.ex` — token issuance, hashing, revocation.
- **Verify held:** confirmation-gate work (W1485–W1487), per-dev `SECRET_KEY_BASE`.

### W1593 — API token authN & capability authZ
- `lib/kanban_web/plugs/authenticate_api_token.ex` — bearer extraction, token→scope.
- `lib/kanban_web/controllers/api/task_controller.ex`, `agent_controller.ex`, `completion_result_gate.ex`.
- `lib/kanban/api_tokens.ex` — token→user→board resolution, capability enforcement.
- **Verify held:** live-board gate (W1430), owner gate (W1434), changed_files scope (W1433).

### W1594 — IDOR & cross-board access scoping
- `lib/kanban/boards.ex` — board access + membership scoping (`BoardScope`).
- `lib/kanban/tasks/queries.ex`, `lib/kanban/tasks/goals.ex` — must be board-scoped.
- Changesets guarding ownership fields: `lib/kanban/messages/message.ex` (D93/D94), `lib/kanban/columns/column.ex` (D93), `lib/kanban/boards/board_user.ex`.
- **Verify held:** `board_id` mass-assignment blocks (D93), `sender_id` cast removal (D94).

### W1595 — Injection & data-access (SQL, atoms, params)
- `fragment(...)` sites: `lib/kanban/metrics.ex`, `lib/kanban/metrics/task_queries.ex`, `lib/kanban/boards.ex`, `lib/kanban/tasks/agent_queries.ex`, `lib/kanban/tasks/compliance.ex`, `lib/kanban/tasks/dependencies.ex`.
- Param boundary: `lib/kanban_web/controllers/api/task_param_filter.ex`.
- `String.to_atom` risk sweep across `lib/`.
- **Verify held:** metric-param allow-list (W1431/W1432).

### W1596 — XSS, output encoding & CSP
- `lib/kanban_web/plugs/csp_nonce.ex` + router `put_secure_browser_headers` (both in the `:browser_headers` pipeline).
- `raw/1` sinks: `lib/kanban_web/components/review_report_panel.ex`, `lib/kanban_web/live/resources_live/components.ex` (user-content-adjacent); `metrics_pdf_html/*.heex`, `page_html/{changelog,workflows}.html.heex` (server-controlled — lower priority, still confirm).
- `lib/kanban_web/review_report_helpers.ex` — diff/report rendering.

### W1597 — Input validation, changesets & file-path handling
- `lib/kanban/tasks/task.ex` (`@api_update_fields`/`@api_create_fields` allow-lists, length validators), `lib/kanban/schemas/task/key_file.ex`, `verification_step.ex`.
- `lib/kanban_web/controllers/api/changed_files_transport.ex` — path-traversal surface.
- `lib/kanban/tasks/db_errors.ex` — DB-error→422 mapping (W1413).
- **Verify held:** length-validator regression guard (W1412), 422 translation (W1413/W1414).

### W1598 — Secrets, config & deployment hardening
- `config/runtime.exs`, `config/dev.exs`, `config/prod.exs` — secret sourcing, dev-fallback isolation.
- `Dockerfile.production`, `Dockerfile.review` — base-image digest pinning (W1429).
- `fly.production.toml`, `fly.review.toml` — env exposure.
- `.sobelow-conf` skip/ignore list; the config-filename naming discrepancy above (resolved in W1683).
- Dev-route compile gate (`:dev_routes`).
- **Verify held:** Chrome/base-image pinning (W1429), audit-credential env move (W1435, D-config).

### W1599 — Dependencies & supply-chain
- `mix.exs`, `mix.lock` — 35 deps, all current (baseline §1).
- Native/precompiled vector: `rustler_precompiled`, `mdex`, `bcrypt_elixir`, `chromic_pdf` (downloads Chrome).
- **Verify held:** plug retirement fix (1.20.1→1.20.2 lineage).

### W1600 — SSRF & hook/file-transport execution
- `lib/kanban/reviews.ex` — `diff_url` scheme/host allow-list (W1431).
- `lib/kanban/github.ex` — server-side fetches (only outbound-HTTP context module found).
- `lib/kanban_web/controllers/api/changed_files_transport.ex` — file-transport decode.
- `lib/kanban/hooks.ex` — hook env-var forwarding into executed commands.

## 4. Codebase scale (context)

- ~49k LOC of Elixir (`lib/`).
- 66 context files (`lib/kanban/`); 190 web files (`lib/kanban_web/`).
- 66 files reference auth/scope primitives (`BoardScope`, `require_authenticated`, `current_scope`, `authorize`).
- 6 `fragment(...)` context modules; 13 changeset-bearing modules; 1 outbound-HTTP context (`github.ex`).

## 5. Review conventions

- Each domain review files findings as **defect tasks under G310**, with
  severity (critical/high/medium/low), `file:line`, a concrete repro/attack
  path, and a suggested fix. A domain with no findings records an explicit
  clean bill citing the evidence reviewed.
- Severity taxonomy and the DoS/rate-limit exclusion follow the
  `stride-security-review` skill.
- Every finding is hand-traced against the code to confirm exploitability
  before filing — no pattern-match-only findings.

## 6. Changes since the baseline

Re-checked on 2026-10-22 (W2433). Each row names the command that produced the
current value, so it can be re-run. The baseline's own counting commands were
not recorded; the ones below give 69 context files, 197 web files and about
50k lines when run on the commit that added this document, so they count the
same way.

| Baseline claim | Value on 2026-10-22 | Command |
|---|---|---|
| Sobelow: no findings | 26 low-confidence findings printed: 14 `XSS.Raw` and 1 `XSS.SendResp` at sites listed in the triage table above, 10 `Traversal.FileModule` in `lib/kanban/workspaces/export/`, and 1 `SQL.Query` in `lib/kanban/audit_log/retention.ex`. `.sobelow-conf` sets `exit: false`, so the scan still exits 0 | `mix sobelow --config` |
| 20 triaged entries in `.sobelow-skips` | 21 entries | `grep -c . .sobelow-skips` |
| `mix deps.audit`: no vulnerabilities | No vulnerabilities, with advisory `GHSA-69m6-wcv4-rwcf` ignored | `mix deps.audit --ignore-advisory-ids GHSA-69m6-wcv4-rwcf` (the `before_doing` hook in `.stride.md`) |
| `mix hex.audit`: no retired or advisory packages | No retired packages, with the same advisory ignored | `HEX_IGNORE_ADVISORIES=GHSA-69m6-wcv4-rwcf mix hex.audit` |
| 35 dependencies, all up to date | 42 direct dependencies in `mix.exs` (86 packages in `mix.lock`), all up to date | `mix hex.outdated` |
| ~49k lines of Elixir in `lib/` | 122,246 lines | `find lib -name '*.ex' -print0 \| xargs -0 cat \| wc -l` |
| 66 context files | 287 | `find lib/kanban -name '*.ex' \| wc -l` |
| 190 web files | 384 | `find lib/kanban_web -type f \| wc -l` |
| 66 files with auth or scope primitives | 189 | `grep -rlE 'BoardScope\|require_authenticated\|current_scope\|authorize' lib \| wc -l` |
| 6 context modules with `fragment(...)` | 21 | `grep -rl 'fragment(' lib/kanban \| wc -l` |
| 13 changeset-bearing modules | 24 | `grep -rl 'def changeset' lib/kanban \| wc -l` |
| 1 outbound-HTTP context (`github.ex`) | 4 modules call `Req`: `lib/kanban/github.ex`, `lib/kanban/sso/oidc.ex`, `lib/kanban/webhooks/transport.ex` and the `lib/mix/tasks/kanban/backfill_changed_files.ex` mix task | `grep -rln 'Req\.' lib` |
| `@api_update_fields` / `@api_create_fields` in `lib/kanban/tasks/task.ex` | Both are in `lib/kanban/tasks/task/changesets.ex` | `grep -rnE '@api_(update\|create)_fields (\[\|@)' lib` |

The pipelines and routes have grown too
(`grep -n 'pipeline :' lib/kanban_web/router.ex`):

- `:browser` and `:api` now also run `KanbanWeb.Plugs.RemoteClientIp`, which
  resolves the client IP behind the proxy before rate limiting reads it.
- Pipelines the table in section 2 does not list:
  `:enforce_organization_two_factor`, `:scim`, `:one_click_unsubscribe`,
  `:mcp_discovery`, `:api_board_optional` and `:mcp_event_stream_accept`.
- Routes the boundary map does not list: SCIM provisioning under `/scim/v2`
  (SCIM token), `POST /api/mcp` and `GET /api/boards` (API token),
  `/admin/users`, `/admin/audit-log` and its export, and
  `/admin/organizations` (site admin), `/org` (org-admins), and
  `/workspace/settings` and `/locked/:feature` (signed in).
- The parse-failure pin in `KanbanWeb.Plugs.Parsers` now also applies to
  `/scim` paths, with the `scim` format, and a malformed JSON body on
  `POST /api/mcp` is answered by the MCP endpoint instead of raised (see
  [Errors raised before the router](error-pages.md#errors-raised-before-the-router)).

The toolchain line still holds: `.tool-versions` pins Elixir 1.20.2 on OTP 28.
