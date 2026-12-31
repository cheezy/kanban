defmodule Kanban.RateLimit do
  @moduledoc """
  Rate-limiting policy for abuse-prone authentication surfaces, the org-admin
  audit log export, audit stream test events, email invitations, the
  locked-feature click metric, the audit rows of refused API board gates,
  API attachment downloads, the device sign-in token endpoints, the
  release announcement signup, the claim holder's activity reports, the
  session signals of agents between tasks, and the check of a device with
  Apple's App Attest or Google's Play Integrity.

  Wraps the low-level `Kanban.RateLimiter` (Hammer/ETS) with per-surface
  thresholds and a two-key strategy: every check is evaluated against both a
  combined **IP + identity** key (the primary limit) and a looser **IP-only**
  ceiling. Both must pass. This stops single-source guessing across many
  accounts (the IP ceiling) and single-source targeting of one account (the
  IP+identity key) without letting one abuser behind a shared NAT/office IP lock
  everyone out (identity-only would allow that). It relies on
  `conn.remote_ip` being the real client IP — see `KanbanWeb.Plugs.RemoteClientIp`,
  which corrects it behind the Fly proxy. A botnet spread across many IPs is
  bounded per-source, not globally.

  ## Surfaces and default limits (window / IP+identity / IP-only)

    * `:login`     — 5 min  / 10 / 50   (failure-counted)
    * `:reset`     — 15 min / 3  / 15   (per submission)
    * `:resend`    — 15 min / 3  / 15   (per submission)
    * `:issue`     — 5 min  / 5  / 20   (per submission)
    * `:api_token` — 1 min  / 20        (IP-only, failure-counted)
    * `:two_factor` — 5 min / 10 / —    (identity-only, per attempt)
    * `:two_factor_challenge` — 5 min / — / 30 (IP-only, failure-counted)
    * `:two_factor_daily` — 24 h / 30 / —    (identity-only, failure-counted)
    * `:org_audit_export` — 1 h / 10 / —     (identity-only, per export)
    * `:audit_stream_test` — 1 h / 10 / —    (identity-only, per test event)
    * `:invite`    — 1 h / 20 / —           (identity-only, per invitation email)
    * `:account_delete` — 5 min / 5 / —     (identity-only, per attempt)
    * `:api_denied_audit` — 5 min / 1 / —   (identity-only, per audit row)
    * `:attachment_download` — 1 min / 60 / — (identity-only, per download)
    * `:import_rewrite` — 1 min / 60 / —    (identity-only, per request)
    * `:sso`       — 1 min  / — / 60        (IP-only, per request)
    * `:scim`      — 1 min  / 10 / 100      (failure-counted)
    * `:oauth_token` — 1 min / — / 60       (IP-only, per request)
    * `:oauth_revoke` — 1 min / — / 30      (IP-only, per request)
    * `:oauth_device` — 1 min / 10 / —      (identity-only, per request)
    * `:review_approval` — 1 min / 20 / —   (identity-only, per request)
    * `:attachment_upload` — 1 min / 20 / — (identity-only, per request)
    * `:device_attestation` — 1 min / 10 / — (identity-only, per request)
    * `:play_integrity` — 24 h / 20 / —     (identity-only, per token decoded)
    * `:release_signup` — 1 h / — / 10      (IP-only, per signup)
    * `:agent_activity` — 1 min / 120 / —   (identity-only, per report)
    * `:agent_session` — 1 min / 60 / —     (identity-only, per signal)

  `:two_factor` counts every second-factor code attempt per user (`identity:
  "user:<id>"`, no IP) wherever a code is checked, with `check/2` so the
  count is taken atomically before the code is looked at, and an open session
  cannot script guesses at a 6-digit code, in sequence or in parallel. It has no IP ceiling: the callers are
  authenticated, and a shared ceiling keyed on an absent IP would let one user
  lock everyone out.

  `:two_factor_challenge` is the IP side of the sign-in challenge
  (`POST /users/two-factor`): wrong codes from one IP are counted across every
  account, so a client holding several stolen passwords cannot spread its
  guesses over them. The per-user ceiling there is still `:two_factor`.
  `:two_factor_daily` caps wrong sign-in codes per user (`identity:
  "user:<id>"`) over a day, so someone who has the password cannot keep
  guessing at the `:two_factor` rate for weeks.

  `:org_audit_export` counts Organization audit log downloads
  (`GET /org/audit/export`) per org-admin (`identity: "user:<id>"`, the id from
  `current_scope`, never a request param, and no IP), with `check/2` before the
  export is audited, built or streamed. A refused request therefore opens no
  stream and writes no audit row. Signed (`signed=true`) and unsigned exports
  are counted together; a signed request refused because the instance has no
  signing key is not counted. Like `:two_factor` it has no IP ceiling, so
  org-admins behind one office NAT do not block each other.

  `:audit_stream_test` counts audit stream test events
  (`Kanban.AuditStream.send_test_event/3`) per Organization (`identity:
  "organization:<id>"`, the id read from the org-admin's own membership, no
  IP), with `check/2` after the caller is authorized and before anything is
  sent, so deleting and re-creating a destination does not reset it, and
  several org-admins share one limit (§12.5 of
  `docs/plans/AUDIT-LOG-STREAMING-DESIGN.md`). A refused test sends nothing
  and records no audit event. The counter lives in this node's ETS table, so
  an instance running several nodes allows 10 an hour on each node.

  `:invite` counts invitation emails per inviter (`identity: "user:<id>"`, the
  id of the signed-in inviter, no IP), with `check/2` before a workspace or
  board invitation is sent or resent (`Kanban.Workspaces.Invitations`), so the
  app cannot be used to flood addresses with invitation email. A refused
  request writes and sends nothing. An invitation queued from a Jira import
  (`Kanban.Imports.People.Invites`) looks with `peek/2` each time it wakes and
  waits on while the limit is reached, so a long queue adds denied events
  without a new request from anybody.

  `:account_delete` counts password attempts on the self-service account
  deletion form (`Kanban.Accounts.AccountDeletion`) per user (`identity:
  "user:<id>"`, no IP), with `check/2` so the count is taken atomically before
  the password is hashed. A session left open in sudo mode therefore cannot be
  used to guess the password, in sequence or in parallel: at most the limit of
  attempts per window ever reach bcrypt. A correct password within the limit
  succeeds (and deletes the account).

  Thresholds are a product/ops decision — override per environment via:

      config :kanban, Kanban.RateLimit,
        login: %{scale_ms: 300_000, id_limit: 10, ip_limit: 50}

  `:sso` counts single sign-on requests per IP (`GET /users/sso/start` and
  `GET /users/sso/callback`, `KanbanWeb.SSOController`), with `check/2` before
  any lookup, discovery fetch or token exchange, so one source cannot use
  sign-in to hammer the identity providers or the database. There is no
  identity: neither request has a trusted one yet. One sign-in uses two
  requests, and the ceiling leaves room for an office behind one NAT.

  `:scim` counts failed SCIM authentications (`KanbanWeb.Plugs.AuthenticateScimToken`)
  with `peek/2` before the token lookup and `record_failure/2` after a
  failure. The identity is a short digest of the presented token
  (`"token:<hex>"`), never the token itself. Identity providers call from
  shared egress addresses, so the IP ceiling is looser than `:api_token`'s and
  one tenant retrying a revoked token is stopped by its own key first.

  `:api_denied_audit` counts the `permission_denied` audit rows a refused API
  board gate writes (`Kanban.ApiTokens.DeniedAudit`) per token and gate
  (`identity: "token:<id>:<gate>"`, no IP), with `check/2` before the row is
  written, so a token repeating a refused request writes one row per window
  instead of one per request. The request is refused either way.

  `:attachment_download` counts API attachment downloads
  (`GET /api/tasks/:id/attachments/:attachment_id` and the MCP
  `stride_get_attachment` tool, both through
  `KanbanWeb.API.AttachmentActions`) per API token (`identity: "token:<id>"`,
  no IP), with `check/2` after the plan gate and before any lookup, so a
  leaked token cannot pull a board's files in bulk. A task holds at most 20
  files, so the limit leaves room to fetch several whole tasks a minute. The
  app's downloads (`GET /api/me/tasks/:id/attachments/:attachment_id`) count
  in the same bucket per device (`identity: "device:<id>"`), before anything
  is looked up.

  `:import_rewrite` counts requests to the Jira import rewrite API
  (`GET /api/import_rewrites/:id`, its `/bundle` and `/files/:file_id`, and
  `POST /api/import_rewrites/:id/draft`, through
  `Kanban.Imports.RewriteApi`) per API token (`identity: "token:<id>"`, no
  IP and no rewrite id), with `check/2` after the feature flag and before
  the rewrite is looked up. A refused request counts too, so a token probing
  rewrite ids is slowed, and the verdict depends only on how many requests
  the token made, never on whether a rewrite exists.

  `:oauth_token` and `:oauth_revoke` count requests to `POST /oauth/token`
  and `POST /oauth/revoke` (`KanbanWeb.OAuthTokenController`) per IP, with
  `check/2` before anything is parsed or looked up, so one source cannot
  guess authorization codes or refresh tokens. Neither request has a
  trusted identity yet. `:oauth_device` then counts refresh and revoke
  requests per presented refresh token (`identity: "token:<hex>"`, a short
  digest of the token, never the token itself, and no IP), so one token
  cannot be hammered from many addresses. Every presented token is counted
  the same way whether it is unknown, revoked or live, and nothing is looked
  up first, so an unknown and a revoked token reach the limit after the same
  number of attempts and get the same `429`: the limit says nothing about
  which tokens were ever real (decided 2026-11-19). The
  `authorization_code` grant has no refresh token, so only the IP ceiling
  applies to it.

  `:review_approval` counts the app's review decision requests,
  `POST /api/me/reviews/:task_id/approval_challenge`,
  `POST /api/me/reviews/:task_id/approve` and
  `POST /api/me/reviews/:task_id/request_changes` together, a replayed
  `Idempotency-Key` retry included, per device (`identity:
  "device:<id>"`, the authenticated device, no IP), with `check/2` before
  any lookup. Each challenge writes a row and each refused signature writes
  an audit row, so a signed-in device cannot write either without bound. An
  approval takes two requests, so the limit allows ten a minute.

  `:attachment_upload` counts the app's photo uploads,
  `POST /api/me/tasks/:id/attachments`, refused ones and replays included,
  per device (`identity: "device:<id>"`, no IP), with `check/2` before any
  lookup and before the body is read. A task holds at most 20 files, so the
  limit lets a person fill one in a minute.

  `:device_attestation` counts the app's two device check requests,
  `POST /api/me/devices/current/attestation_challenge` and
  `POST /api/me/devices/current/attestation` together, per device
  (`identity: "device:<id>"`, the authenticated device, no IP), with `check/2`
  before anything else. Each challenge writes a row, and each answer costs
  several signature checks (Apple's) or two requests to Google, so a signed-in
  device cannot ask for either without bound. An app does this once after a
  sign-in and takes two requests, so the limit allows five tries a minute.

  `:play_integrity` counts the integrity tokens Google is asked to decode, per
  user over a day (`identity: "user:<id>"`, no IP), with `check/2` before the
  request to Google. Google decodes 10,000 a day for one app, so without this
  limit one person with a few devices could use up everyone's. A device needs
  one for each sign-in.

  `:release_signup` counts signups to the release announcement list
  (`POST /releases/subscribe`, `Kanban.Subscribers.subscribe/2`) per IP, with
  `check/2` before the address is validated or looked up, so the form cannot
  be used to mail-bomb strangers with confirmation emails or to probe the
  list. There is no identity: counting per address would reveal which
  addresses were tried before.

  `:agent_activity` counts activity reports (`POST /api/tasks/:id/activity`,
  `KanbanWeb.API.AgentActivityController`) per API token (`identity:
  "token:<id>"`, no IP), with `check/2` before the board access check or any
  lookup, so one token cannot flood the endpoint. An agent sends about one
  heartbeat a minute, and the limit leaves room for many sessions and
  subagents sharing a token.

  `:agent_session` counts session signals (`POST /api/agent_sessions/signal`,
  `KanbanWeb.API.AgentActivityController`) per API token (`identity:
  "token:<id>"`, no IP), with `check/2` before the board access check or any
  write. It is its own surface, so heartbeats and session signals never
  spend each other's allowance. A session between tasks signals about once a
  minute and a token holds at most 20 live sessions, so the limit leaves three
  times that for retries.

  ## Operations

    * `check/2`  — increment and evaluate; use for per-submission surfaces
      (`:reset`, `:resend`, `:issue`, `:two_factor`, `:org_audit_export`,
      `:audit_stream_test`, `:invite`, `:account_delete`, `:api_denied_audit`, `:sso`,
      `:attachment_download`, `:import_rewrite`, `:oauth_token`, `:oauth_revoke`,
      `:oauth_device`, `:review_approval`, `:attachment_upload`,
      `:device_attestation`, `:play_integrity`, `:release_signup`,
      `:agent_activity`, `:agent_session`).
    * `peek/2`   — evaluate WITHOUT incrementing; use to block before doing work
      (`:login`, `:api_token`, `:two_factor_challenge`, `:two_factor_daily`,
      `:scim`)
      so a flood cannot force password hashing or DB lookups. `:invite` peeks
      too, for invitations that wait to be sent.
    * `record_failure/2` — increment the failure counter after an authentication
      attempt fails; pair with `peek/2`.

  A denied `check/2` or `peek/2` emits the `[:kanban, :rate_limit, :denied]`
  telemetry event carrying only the `surface`.

  All three return `:ok` or `{:error, {:rate_limited, retry_after_ms}}`.
  """

  @default_limits %{
    login: %{scale_ms: 300_000, id_limit: 10, ip_limit: 50},
    reset: %{scale_ms: 900_000, id_limit: 3, ip_limit: 15},
    resend: %{scale_ms: 900_000, id_limit: 3, ip_limit: 15},
    issue: %{scale_ms: 300_000, id_limit: 5, ip_limit: 20},
    api_token: %{scale_ms: 60_000, ip_limit: 20},
    two_factor: %{scale_ms: 300_000, id_limit: 10},
    two_factor_challenge: %{scale_ms: 300_000, ip_limit: 30},
    two_factor_daily: %{scale_ms: 86_400_000, id_limit: 30},
    org_audit_export: %{scale_ms: 3_600_000, id_limit: 10},
    audit_stream_test: %{scale_ms: 3_600_000, id_limit: 10},
    invite: %{scale_ms: 3_600_000, id_limit: 20},
    account_delete: %{scale_ms: 300_000, id_limit: 5},
    api_denied_audit: %{scale_ms: 300_000, id_limit: 1},
    attachment_download: %{scale_ms: 60_000, id_limit: 60},
    import_rewrite: %{scale_ms: 60_000, id_limit: 60},
    sso: %{scale_ms: 60_000, ip_limit: 60},
    scim: %{scale_ms: 60_000, id_limit: 10, ip_limit: 100},
    oauth_token: %{scale_ms: 60_000, ip_limit: 60},
    oauth_revoke: %{scale_ms: 60_000, ip_limit: 30},
    oauth_device: %{scale_ms: 60_000, id_limit: 10},
    review_approval: %{scale_ms: 60_000, id_limit: 20},
    attachment_upload: %{scale_ms: 60_000, id_limit: 20},
    device_attestation: %{scale_ms: 60_000, id_limit: 10},
    play_integrity: %{scale_ms: 86_400_000, id_limit: 20},
    release_signup: %{scale_ms: 3_600_000, ip_limit: 10},
    agent_activity: %{scale_ms: 60_000, id_limit: 120},
    agent_session: %{scale_ms: 60_000, id_limit: 60}
  }

  @type surface ::
          :login
          | :reset
          | :resend
          | :issue
          | :api_token
          | :two_factor
          | :two_factor_challenge
          | :two_factor_daily
          | :org_audit_export
          | :audit_stream_test
          | :invite
          | :account_delete
          | :api_denied_audit
          | :attachment_download
          | :import_rewrite
          | :sso
          | :scim
          | :oauth_token
          | :oauth_revoke
          | :oauth_device
          | :review_approval
          | :attachment_upload
          | :device_attestation
          | :play_integrity
          | :release_signup
          | :agent_activity
          | :agent_session
  @type opts :: [ip: term(), identity: String.t() | nil]
  @type result :: :ok | {:error, {:rate_limited, non_neg_integer()}}

  @doc "Increment the counters and evaluate. For per-submission surfaces."
  @spec check(surface(), opts()) :: result()
  def check(surface, opts) do
    if enabled?(), do: surface |> evaluate(opts, 1) |> report_denial(surface), else: :ok
  end

  @doc """
  Evaluate WITHOUT incrementing. For block-before-work surfaces (`:login`,
  `:api_token`): denies once the recorded failure count has reached the limit.
  """
  @spec peek(surface(), opts()) :: result()
  def peek(surface, opts) do
    if enabled?(), do: surface |> evaluate_peek(opts) |> report_denial(surface), else: :ok
  end

  @doc "Record a failed attempt (increment the counters, ignore the verdict)."
  @spec record_failure(surface(), opts()) :: :ok
  def record_failure(surface, opts) do
    if enabled?(), do: evaluate(surface, opts, 1)
    :ok
  end

  # A denied check or peek emits [:kanban, :rate_limit, :denied] with the
  # surface only. The key, IP address and identity never leave this module, not
  # even hashed: a key is often an email or an IP. record_failure/2 discards its
  # verdict, so it never reports a denial.
  defp report_denial({:error, {:rate_limited, _retry_after_ms}} = denied, surface) do
    Kanban.Telemetry.emit([:kanban, :rate_limit, :denied], %{count: 1}, %{surface: surface})
    denied
  end

  defp report_denial(result, _surface), do: result

  # Defaults on (prod/dev); the test environment turns it off globally and the
  # throttle-specific tests opt back in with known limits, so the broad suite
  # never trips the shared-IP counters.
  defp enabled? do
    Application.get_env(:kanban, __MODULE__, [])
    |> Keyword.get(:enabled, true)
  end

  defp evaluate(surface, opts, increment) do
    limits = limits_for(surface)
    ip = format_ip(Keyword.get(opts, :ip))
    identity = normalize_identity(Keyword.get(opts, :identity))

    limits
    |> keyed_checks(surface, ip, identity)
    |> Enum.reduce(:ok, fn {key, limit}, acc ->
      combine(acc, hit(key, limits.scale_ms, limit, increment))
    end)
  end

  # Non-incrementing evaluation: read the current window count and deny when it
  # has reached the limit, so a surface that records failures via
  # `record_failure/2` blocks exactly on the (limit+1)th attempt.
  defp evaluate_peek(surface, opts) do
    limits = limits_for(surface)
    ip = format_ip(Keyword.get(opts, :ip))
    identity = normalize_identity(Keyword.get(opts, :identity))

    limits
    |> keyed_checks(surface, ip, identity)
    |> Enum.reduce(:ok, fn {key, limit}, acc ->
      count = Kanban.RateLimiter.get(key, limits.scale_ms)

      if count >= limit do
        combine(acc, {:error, {:rate_limited, limits.scale_ms}})
      else
        combine(acc, :ok)
      end
    end)
  end

  # The IP-only ceiling applies to every surface that has one; the combined
  # IP+identity key only when an identity is present (absent for :api_token,
  # and defensively for any surface called without one).
  defp keyed_checks(limits, surface, ip, identity) do
    ip_check =
      case Map.fetch(limits, :ip_limit) do
        {:ok, ip_limit} -> [{"#{surface}:ip:#{ip}", ip_limit}]
        :error -> []
      end

    case {identity, Map.fetch(limits, :id_limit)} do
      {nil, _} -> ip_check
      {_identity, :error} -> ip_check
      {identity, {:ok, id_limit}} -> [{"#{surface}:id:#{ip}:#{identity}", id_limit} | ip_check]
    end
  end

  defp hit(key, scale_ms, limit, increment) do
    case Kanban.RateLimiter.hit(key, scale_ms, limit, increment) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:error, {:rate_limited, retry_after_ms}}
    end
  end

  # A single denied bucket denies the whole check; keep the longest retry hint.
  defp combine(:ok, :ok), do: :ok
  defp combine(:ok, {:error, _} = err), do: err
  defp combine({:error, _} = err, :ok), do: err

  defp combine({:error, {:rate_limited, a}}, {:error, {:rate_limited, b}}),
    do: {:error, {:rate_limited, max(a, b)}}

  defp limits_for(surface) do
    overrides = Application.get_env(:kanban, __MODULE__, [])
    base = Map.fetch!(@default_limits, surface)

    case Keyword.get(overrides, surface) do
      nil -> base
      %{} = override -> Map.merge(base, override)
    end
  end

  defp normalize_identity(nil), do: nil

  defp normalize_identity(identity) when is_binary(identity) do
    case identity |> String.trim() |> String.downcase() do
      "" -> nil
      normalized -> normalized
    end
  end

  # Accept a raw IP tuple (conn.remote_ip / peer_data address) or a string.
  defp format_ip(nil), do: "unknown"
  defp format_ip(ip) when is_binary(ip), do: ip

  defp format_ip(ip) when is_tuple(ip) do
    case :inet.ntoa(ip) do
      {:error, _} -> "unknown"
      charlist -> to_string(charlist)
    end
  end

  defp format_ip(_), do: "unknown"

  if Mix.env() == :test do
    def __limits__(surface), do: limits_for(surface)
  end
end
