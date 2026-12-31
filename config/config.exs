# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :kanban, :scopes,
  user: [
    default: true,
    module: Kanban.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: Kanban.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :kanban,
  ecto_repos: [Kanban.Repo],
  generators: [timestamp_type: :utc_datetime]

# Strict mode gate for PATCH /api/tasks/:id/complete explorer_result and
# reviewer_result fields. When false (default), missing or invalid results
# produce a structured warning log but the request succeeds (grace mode).
# When true, missing or invalid results produce a 422 rejection.
# Runtime-toggleable via STRIDE_STRICT_COMPLETION_VALIDATION=true.
config :kanban, :strict_completion_validation, false

# Paid-plan enforcement (Kanban.Plans). Locked off in every environment until
# launch day; config/runtime.exs turns it on only when STRIDE_PLANS_ENFORCED is
# exactly "true". Read at call time by Kanban.Plans.enforced?/0, never at
# compile time.
config :kanban, :plans_enforced, false

# Configures the endpoint
config :kanban, KanbanWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  # The limit of a websocket message sent in parts, the same as `/live` has for a
  # whole one (KanbanWeb.Endpoint). Phoenix takes this one only for the server.
  http: [websocket_options: [max_fragmented_message_size: 400_000]],
  render_errors: [
    formats: [
      html: KanbanWeb.ErrorHTML,
      json: KanbanWeb.ErrorJSON,
      scim: KanbanWeb.SCIM.ErrorJSON
    ],
    layout: false
  ],
  pubsub_server: Kanban.PubSub,
  live_view: [signing_salt: "BTm5DXgl"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :kanban, Kanban.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  kanban: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.1.7",
  kanban: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id, :task_id, :rejected_fields, :actor_user_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# SCIM 2.0 responses (W2247) are JSON sent as application/scim+json. The
# mime types are compiled into the mime dependency, so after changing them
# run `mix deps.clean mime --build`.
config :mime, :types, %{"application/scim+json" => ["scim"]}
config :phoenix_template, :format_encoders, scim: Jason

# Configure error_tracker
config :error_tracker,
  repo: Kanban.Repo,
  otp_app: :kanban,
  enabled: true

# Redact secrets from logged request params. "token" covers the signed
# unsubscribe token in notification email links (W2201), which travels as a
# query parameter so it never appears in a logged request path.
# "security_considerations" keeps a credential-shaped consideration that a
# task write rejects (W2382) out of the logged request params as well.
# "client_secret" keeps an SSO connection's OIDC client secret out of the
# logged LiveView event params and ErrorTracker's event params (D436).
# "code" covers the device sign-in authorization code, code_verifier and
# code_challenge on /oauth/token, and "approval_public_key" the key a device
# registers there (W2746); "token" already covers refresh_token. "nonce" and
# "signature" cover the approval nonce and its signature an app approval
# sends to /api/me/reviews/:task_id/approve (W2754). "changed_files" keeps a
# task's uploaded diff out of the logged params, so a needs_review: false
# task's diff, which is never stored, is not logged either (W2985).
# "matter_name", "reason" and "note" keep a legal hold's matter name, its
# reason and a release request's note out of logged params and out of the
# event params ErrorTracker stores when a legal hold page raises (W2882).
# "jql" keeps the query an importer types on the Scope page, which is sent
# only to Jira, out of both as well (W3204). "attestation", "challenge" and
# "key_id" keep what a device proves itself with out of both (W3449).
config :phoenix, :filter_parameters, [
  "password",
  "token",
  "security_considerations",
  "client_secret",
  "code",
  "approval_public_key",
  "nonce",
  "signature",
  "changed_files",
  "matter_name",
  "reason",
  "note",
  "jql",
  "attestation",
  "challenge",
  "key_id"
]

# ErrorTracker stores raw query strings, params and headers, which
# :filter_parameters does not cover; this filter strips unsubscribe tokens.
config :error_tracker, filter: KanbanWeb.ErrorTrackerFilter

# Oban configuration — runs the after_goal grace-window worker (W493),
# notification email delivery (W2201) and webhook delivery (W2227).
# `:after_goal_grace` queue has a depth of 5 because each job is a single
# row update plus a status check; bursts are bounded by goal-completion
# rate, not throughput. `:notifications` sends one email per job, so its
# depth of 10 bounds concurrent SMTP sessions. `:webhooks` makes one HTTP
# POST per job, so its depth of 10 bounds concurrent outbound connections.
# `:maintenance` runs housekeeping jobs one at a time, so a long cleanup
# never competes with itself for table locks. `:workspace_exports` writes one
# workspace export archive at a time (W2222), bounding the disk and database
# load a burst of export requests can cause. `:attachments` runs the
# attachment blob cleanup one batch at a time (W2509). `:audit_stream` sends
# audit log streaming batches (W2710). Its limit of 5 applies per node, so n
# nodes make at most 5 x n sends at once, and being its own queue keeps
# streaming from delaying notifications, webhooks or exports.
# `:audit_stream_schedule` runs the minute streaming sweep one at a time on
# each node (W2711, W2736), on a queue of its own so it never waits behind
# the `:audit_stream` sends it queues. `:push` sends one notification's push
# to each of its recipient's devices per job (Kanban.Push.PushWorker,
# W2771), and one message about a followed goal's progress to one device
# (Kanban.Push.GoalProgressWorker, W3448); its depth of 10 bounds concurrent
# APNs and FCM sends, and being its own queue keeps pushes from waiting behind
# notification emails.
# `:forecasts` recomputes one target's or program's stored forecast per job
# (Kanban.Forecasts.Worker, W2981); its depth of 5 bounds concurrent Monte
# Carlo simulations. Jobs come from completions, debounced to one per target
# and per program a minute, and from the hourly status sweep, which fans one
# out for every active target and program (docs/forecasting.md).
# `:imports` fetches Jira import runs into staging (Kanban.Imports.Workers.
# FetchWorker, W3067), writes their boards (ImportWorker), copies their files
# onto the tasks (AttachmentWorker, W3196), copies the files of their rewrites
# (RewriteFileWorker, W3192) and copies those onto the tasks of a signed-off
# one (TaskFileWorker, W3194); its depth of 2 per node bounds the concurrent
# Jira reads, and the run's compare-and-set status, not the queue, keeps two
# jobs off one run.
# The Cron plugin runs the claim-expiry sweeper every five minutes (W2204),
# the weekly digest fan-out on Mondays at 13:00 UTC (W2207), the
# delivery-target status sweeper hourly at minute 17 (W2291), the
# metrics retention cleanup daily at 03:23 UTC (W2345), the workspace
# export cleanup hourly at minute 41 (W2222), the audit and archived-task
# retention purge daily at 03:47 UTC (W2244), the verified-domain re-check
# daily at 04:11 UTC, the attachment blob cleanup every 15 minutes
# (Kanban.Attachments.BlobCleanupWorker, W2509), the audit stream sweep every
# minute (Kanban.AuditStream.Scheduler, W2711), the audit stream attempt
# prune hourly at minute 29 (Kanban.AuditStream.AttemptPruneWorker, W2711),
# the expired approval challenge purge daily at 03:53 UTC
# (Kanban.Reviews.ApprovalChallengePurgeWorker, W2754), the expired
# device nonce sweep hourly at minute 37 (Kanban.Devices.NonceSweepWorker,
# W2755), the quiet-hours summary push every 15 minutes
# (Kanban.Push.SummaryWorker, W2772), the sweep every five minutes that ends
# the followed goals' progress nothing else ended
# (Kanban.Push.GoalProgressWorker, W3448) and the per-board throughput
# rollup refresh daily at 00:19 UTC, with its 90-day resync every Sunday at
# 00:41 UTC (Kanban.Metrics.ThroughputRollupWorker, W2978), which also runs
# its backfill chunks on `:maintenance`, and the Jira import cleanup (staging
# retention and idle credential expiry) daily at 04:31 UTC
# (Kanban.Imports.Workers.CleanupWorker, W3067), and the agent activity
# retention every five minutes, which deletes stale agent sessions and
# activity events past their retention (Kanban.AgentActivity.Retention,
# W3255, W3269), and the sweep every five minutes that tells an agent's
# followers when it went Silent (Kanban.Notifications.AgentSilentWorker,
# W3308).
config :kanban, Oban,
  repo: Kanban.Repo,
  engine: Oban.Engines.Basic,
  queues: [
    after_goal_grace: 5,
    notifications: 10,
    webhooks: 10,
    maintenance: 1,
    workspace_exports: 1,
    attachments: 1,
    audit_stream: 5,
    audit_stream_schedule: 1,
    push: 10,
    forecasts: 5,
    imports: 2
  ],
  # Lifeline moves a job left in `executing` for an hour, such as one whose
  # node was killed mid-run, back to `available`, or to `discarded` once its
  # attempts are used up (decided 2026-10-22). It goes by time alone, so a job
  # still genuinely running after an hour would run twice; no worker comes
  # close (webhook requests time out after 10 seconds), and a rescued
  # notification may send its email twice.
  lifeline: [rescue_after: {60, :minutes}],
  plugins: [
    {Oban.Plugins.Pruner, max_age: 60 * 60 * 24 * 7},
    {Oban.Plugins.Cron,
     crontab: [
       {"*/5 * * * *", Kanban.Notifications.ClaimExpiryWorker},
       {"*/5 * * * *", Kanban.Notifications.AgentSilentWorker},
       {"0 13 * * 1", Kanban.Notifications.DigestFanoutWorker},
       {"17 * * * *", Kanban.Notifications.TargetStatusWorker},
       {"23 3 * * *", Kanban.Metrics.RetentionWorker},
       {"47 3 * * *", Kanban.Retention.PurgeWorker},
       {"11 4 * * *", Kanban.SSO.DomainRecheckWorker},
       {"41 * * * *", Kanban.Workspaces.Export.CleanupWorker},
       {"*/15 * * * *", Kanban.Attachments.BlobCleanupWorker},
       {"* * * * *", Kanban.AuditStream.Scheduler},
       {"29 * * * *", Kanban.AuditStream.AttemptPruneWorker},
       {"53 3 * * *", Kanban.Reviews.ApprovalChallengePurgeWorker},
       {"37 * * * *", Kanban.Devices.NonceSweepWorker},
       {"*/15 * * * *", Kanban.Push.SummaryWorker},
       {"*/5 * * * *", Kanban.Push.GoalProgressWorker},
       {"19 0 * * *", Kanban.Metrics.ThroughputRollupWorker},
       {"31 4 * * *", Kanban.Imports.Workers.CleanupWorker},
       {"*/5 * * * *", Kanban.AgentActivity.Retention},
       {"41 0 * * 0", Kanban.Metrics.ThroughputRollupWorker, args: %{"mode" => "resync"}}
     ]}
  ]

# Workspace exports (W2222). Archives are written under `:export_dir`, which
# defaults at runtime to a `stride_exports` directory in the system temp
# directory (Kanban.Workspaces.Export.export_dir/0) and is set from the
# EXPORT_DIR environment variable in config/runtime.exs. The hourly cleanup
# fails exports left pending or running for `stale_after_hours` and deletes
# failed and expired export rows after `keep_days`.
config :kanban, Kanban.Workspaces.Export.CleanupWorker, stale_after_hours: 6, keep_days: 30

# Attachment blob cleanup (W2509). Each run removes the blobs of at most
# `batch_size` due tombstones in attachment_blob_deletions, oldest first.
config :kanban, Kanban.Attachments.BlobCleanupWorker, batch_size: 200

# Native push senders, one per platform (Kanban.Push, W2770). Their
# credentials are set only by config/runtime.exs in production, so in dev
# both adapters answer {:error, :not_configured} and nothing reaches Apple
# or Google. config/test.exs swaps in Mox doubles. See
# docs/push-notifications.md.
config :kanban, Kanban.Push, adapters: [ios: Kanban.Push.APNs, android: Kanban.Push.FCM]

# The signal light of an agent's task (docs/plans/LIVE-AGENT-VIEW-DESIGN.md,
# section 10.1 and decision 6). A signal under active_minutes old is Active, up
# to silent_minutes Quiet; a Doing task whose claim has sent a heartbeat is
# Silent, and stuck, after silent_minutes with no signal. A task with no
# heartbeat (an older plugin) is stuck after stuck_minutes with no activity.
# Read only through Kanban.Agents.signal_thresholds/0.
config :kanban, Kanban.Agents, active_minutes: 2, silent_minutes: 30, stuck_minutes: 60

# How many hours after its last activity an idle agent stays on the web Agents
# page. Older ones leave the roster and the Idle count, and the wall folds them
# into one line. The apps' list keeps them, with the time each one's hours run
# out. Read only through Kanban.Agents.idle_hours/0.
config :kanban, Kanban.Agents, idle_hours: 24

# How far back the claim-expiry sweeper looks for expired claims, so the
# first run after a deploy does not notify about historical claims.
config :kanban, Kanban.Notifications.ClaimExpiryWorker, lookback_seconds: 2 * 60 * 60

# How far back the Silent sweeper looks for agents that went Silent, so the
# first run after a deploy does not notify followers about old silences.
config :kanban, Kanban.Notifications.AgentSilentWorker, lookback_seconds: 2 * 60 * 60

# How many days of stored telemetry metrics (the metrics_events table) to keep.
# The daily Kanban.Metrics.RetentionWorker removes older rows, batch_size rows
# per DELETE. A missing value, or one that is not a positive whole number of
# days, removes nothing and logs a warning. Never applies to audit_events.
config :kanban, Kanban.Metrics.RetentionWorker, retention_days: 90, batch_size: 1_000

# How many days of agent activity events (the agent_activity_events table) to
# keep (design decision 3). Kanban.AgentActivity.Retention removes older rows,
# batch_size rows per DELETE, and also deletes agent sessions past the Silent
# threshold. A missing value, or one that is not a positive whole number of
# days, removes no events and logs a warning. Never applies to audit_events.
config :kanban, Kanban.AgentActivity.Retention, retention_days: 30, batch_size: 1_000

# The daily Kanban.Retention.PurgeWorker (W2244). Organization audit retention
# is each Organization's own security policy; these settings cover the rest.
# site_audit_retention_days applies to audit events with no Organization (at
# least 90, the database floor); 90 matches the "up to 90 days" /privacy
# promises. archived_task_retention_days applies to archived tasks, which are
# deleted for good, on boards outside an Organization and on the boards of
# Organizations that follow the site setting; every other Organization uses
# its own archived task retention period. nil keeps everything it covers, and
# an invalid value removes nothing and logs a warning. batch_size rows are
# removed per DELETE.
config :kanban, Kanban.Retention.PurgeWorker,
  site_audit_retention_days: 90,
  archived_task_retention_days: nil,
  batch_size: 1_000

# Grace window (in milliseconds) between the last child's completion and
# assuming the agent will not report after_goal: 5 minutes, long enough for
# the after_goal hook to run and report through
# `PATCH /api/tasks/:id/after_goal`. Only a goal whose plugin never reports is
# promoted by the grace worker. Tests override to 1ms.
config :kanban, :after_goal_grace_window_ms, 300_000

# Use the `tz` package as the IANA time-zone database so
# `DateTime.shift_zone/2` can convert stored UTC timestamps to an arbitrary
# browser-supplied zone (Elixir's built-in database only knows `Etc/UTC`).
# Backs the per-viewer local-time display in the /agents activity feed.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# Single sign-on (W2245): the clock skew, in seconds, oidcc allows when it
# checks an id_token's exp and nbf. Its own default is 0, which turns a few
# seconds of drift between Stride and an identity provider into a refused
# sign-in.
config :oidcc, max_clock_skew: 30

# Feature flags (Kanban.FeatureFlags, W2907). Toggles live in the
# fun_with_flags_toggles table through Kanban.Repo, and every change is
# broadcast on Kanban.PubSub so each node drops its cached copy of the flag.
# config/test.exs turns the cache off. Only Kanban.FeatureFlags calls
# FunWithFlags.
config :fun_with_flags, :persistence,
  adapter: FunWithFlags.Store.Persistent.Ecto,
  repo: Kanban.Repo

config :fun_with_flags, :cache_bust_notifications,
  enabled: true,
  adapter: FunWithFlags.Notifications.PhoenixPubSub,
  client: Kanban.PubSub

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.

import_config "#{config_env()}.exs"
