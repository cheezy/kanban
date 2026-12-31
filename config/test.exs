import Config

# Mark this as test environment
config :kanban, :env, :test

# Disable the BoardLive.Index periodic metrics refresh during tests so
# the 30s timer doesn't fire after the Ecto sandbox is checked back in,
# which would otherwise spray Postgrex disconnect errors into the log.
config :kanban, :board_index_refresh_ms, 0

# The Archive page reloads at once on a relevant task broadcast in tests
# instead of after its debounce, so a render right after a change sees it.
config :kanban, :archive_reload_debounce_ms, 0

# The /demo replay (KanbanWeb.DemoBoardLive) arms no timer in tests; they send
# its ticks themselves, so a replay never advances on its own mid-assertion.
config :kanban, :demo_board_tick_ms, 0
config :kanban, :demo_board_message_ms, 0
config :kanban, :demo_board_pause_ms, 0
config :kanban, :demo_board_review_ms, 0

# Enable the Phoenix.Ecto.SQL.Sandbox plug in the endpoint so LiveView
# processes spawned by tests share the test owner's sandbox connection
# instead of checking out their own (and triggering disconnect logs).
config :kanban, :sql_sandbox, true

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :kanban, Kanban.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "kanban_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  # (D230) DBConnection defaults to a 50ms queue_target, which a machine under
  # ordinary concurrent load routinely exceeds: Ecto's parallel preloader spawns
  # Tasks that each check out a sandbox connection, the checkout queues past the
  # target, and DBConnection begins SHEDDING requests. The test then fails with
  # "could not checkout the connection owned by #PID<...>" — a spurious failure
  # indistinguishable from a real one to whoever reads the result, which is
  # exactly the diagnostic tax D230 exists to remove. Reproduced at 2 failures
  # in 6 runs under 4 CPU burners on an 8-core M2; both were checkouts inside a
  # preloader, and both runs otherwise reported 7460/7461 passing.
  #
  # What this actually changes, stated precisely: queue_target is not a failure
  # deadline. It is the input to a LOAD-SHEDDING heuristic — DBConnection sheds
  # only once queue delay stays above the target across a queue_interval window.
  # The hard deadline for a checkout is :timeout (15s default), which this does
  # NOT touch, so the boundary at which a genuinely stuck query fails is
  # unchanged. queue_interval is deliberately left at its 1000ms default: the
  # measured drops were at 124-270ms, which justifies raising the target and
  # says nothing about widening the window.
  #
  # The cost, named rather than glossed: a pool-starvation or connection-leak
  # regression used to surface fast and loud as a dropped checkout. It now has
  # to sustain >500ms of queue delay to do so, and may instead present as a slow
  # suite or as a :timeout failure later. True deadlock is still caught by
  # ExUnit's own timeout.
  queue_target: 500

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :kanban, KanbanWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "7YQl5fs9op/3Wifv7co9100Y4tYeE0mimiZEpMlsppsJNn76U2yxPfHthYIJmI0X",
  server: false

# In test we don't send emails
config :kanban, Kanban.Mailer, adapter: Swoosh.Adapters.Test

# Deliver auth emails inline (not via the supervised Task) in test so the
# Swoosh test adapter's assert_email_sent/1 assertions are deterministic. The
# off-request async dispatch (D134) is exercised explicitly by the async:false
# UserNotifier task-path test.
config :kanban, :async_email_delivery, false

# Start ChromicPDF in on_demand mode in test (D367, orphaned headless Chrome).
# With a resident browser, ChromicPDF launches a headless Chrome at boot of
# every `mix test`, and ExUnit does not shut the application supervisor down
# cleanly, so each run leaked one Chrome that outlived the VM. Those orphans
# ignore SIGTERM; enough of them exhausted macOS IOSurface clients, and the PDF
# tests then timed out. ChromicPDF's own docs ("On Demand" mode and
# "Terminating your supervisor after your test suite" in the chromic_pdf.ex
# moduledoc) recommend this for tests. In this mode Chrome is started only
# when a PDF renders, so a run with no PDF test starts none. Each
# PDF-printing test pays for a Chrome boot: ChromicPDF's docs say roughly
# 0.5s, and about 0.8s was measured here on a loaded machine.
#
# on_demand alone does not stop Chrome after the render: ChromicPDF stops
# each per-call browser by closing its pipe, and Chrome on macOS survives
# that. So test/test_helper.exs also attaches Kanban.ChromicPDFCleanup, which
# sends Chrome the DevTools Browser.close command after every render. It also
# registers an ExUnit.after_suite safety net. Neither runs when `mix test` is
# killed (for example by a hook timeout), so an in-flight Chrome can still be
# orphaned then.
# Read at runtime by Kanban.Application.chromic_pdf_options/0; prod and dev
# never set it and keep the resident browser.
config :kanban, :chromic_pdf_on_demand, true

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# `mix test` in a terminal turns ANSI colors on, which puts "\e[0m" between a
# captured log message and its newline; redirected runs and hooks turn them off.
# Keep them off so a log assertion means the same in both.
config :logger, :default_formatter, colors: [enabled: false]

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Use Oban's manual testing mode so jobs are inserted but not executed
# until tests drain them explicitly via Oban.Testing helpers.
#
# The throwaway race database (MIX_TEST_PARTITION=_race) runs Oban with
# testing :disabled instead: only then does a unique insert take Oban's
# advisory lock, which keeps job uniqueness true under concurrent inserts,
# and the audit stream worker's race tests (W2710) check it with committing
# connections. No queue,
# plugin, stager, leader or Postgres notifier runs there, so nothing executes
# a job by itself and nothing queries the sandboxed pool in the background.
if System.get_env("MIX_TEST_PARTITION") == "_race" do
  config :kanban, Oban,
    testing: :disabled,
    queues: false,
    plugins: false,
    stager: false,
    peer: false,
    notifier: Oban.Notifiers.Isolated
else
  config :kanban, Oban, testing: :manual
end

# Workspace exports (W2222) write under tmp/ in tests, which is gitignored.
# The sandbox nests every transaction inside its own, where the export's
# REPEATABLE READ snapshot can no longer be requested, so it is off here.
config :kanban, :export_dir, Path.expand("../tmp/test_exports", __DIR__)
config :kanban, Kanban.Workspaces.Export.Writer, snapshot_isolation: false

# The signed audit export (D424) reads under the same kind of snapshot, so it
# is off here too. Its own key, apart from Kanban.AuditLog.SignedExport's,
# which tests replace to point tmp_root at their own directory.
config :kanban, Kanban.AuditLog.SignedExport.Snapshot, snapshot_isolation: false

# Attachment storage (W2505): the local adapter writes under tmp/, which is
# gitignored, and every S3 request goes to a Req.Test stub, so no test
# touches the network. The S3 values are fixed fakes. Retries keep the
# adapter's own policy but wait 0 ms, so a stubbed 500 answers at once.
config :kanban, Kanban.Attachments.Storage.Local,
  root: Path.expand("../tmp/test_attachments", __DIR__)

config :kanban, Kanban.Attachments.Storage.S3,
  bucket: "test-bucket",
  endpoint: "https://storage.test",
  region: "test-region",
  access_key_id: "test-access-key-id",
  secret_access_key: "test-secret-access-key",
  path_style: false,
  req_options: [plug: {Req.Test, Kanban.Attachments.Storage.S3}, retry_delay: 0]

# App links (W2764): fixed fake ids, so the association files in
# /.well-known list one app per platform. They are public values in the
# shape config/runtime.exs checks, and match no real app.
config :kanban, :app_links,
  ios_team_id: "TEST123456",
  ios_bundle_id: "com.stride.test",
  android_package: "com.stride.test",
  android_cert_fingerprints: [
    "AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99:AA:BB:CC:DD:EE:FF:00:11:22:33:44:55:66:77:88:99"
  ]

# Native push (W2770): both platforms go to Mox doubles defined in
# test/test_helper.exs, and no APNs or FCM credentials are configured, so
# Kanban.Push.Supervisor starts no dispatcher and no test sends a real push.
# Kanban.Push.AdapterProgressSendTest sets stand-in credentials while it runs,
# with dispatchers that answer in the test.
config :kanban, Kanban.Push, adapters: [ios: Kanban.Push.APNsMock, android: Kanban.Push.FCMMock]

# Feature flags (W2907): no ETS cache in tests. The cache is one table shared
# by every test, so with it on a toggle set in one async test would leak into
# the others. Without it every read goes to the database through the test's
# own sandbox connection. FunWithFlags reads this setting at compile time.
config :fun_with_flags, :cache, enabled: false

# Webhook deliveries (W2227): route every request to a Req.Test stub and
# resolve webhook hosts from a fixed table, so no test touches the network
# or DNS. Both are static, so tests stay async.
config :kanban, Kanban.Webhooks.Transport,
  req_options: [plug: {Req.Test, Kanban.Webhooks.Transport}]

# Diff backfill mix task (W2989): its API requests go to a Req.Test stub.
config :kanban, Mix.Tasks.Kanban.BackfillChangedFiles,
  req_options: [plug: {Req.Test, Mix.Tasks.Kanban.BackfillChangedFiles}, retry: false]

config :kanban, Kanban.Webhooks.DeliveryWorker, resolver: {Kanban.WebhooksFixtures, :resolve}
config :kanban, Kanban.Webhooks, resolver: {Kanban.WebhooksFixtures, :resolve}

# Audit log streaming (W2706): Splunk and HTTPS destination hosts resolve from
# a fixed table, so no test touches DNS.
config :kanban, Kanban.AuditStream, resolver: {Kanban.AuditStreamFixtures, :resolve}

# Single sign-on (W2245): identity provider requests go to a Req.Test stub,
# issuer hosts resolve from a fixed table and TXT lookups come from a stub
# resolver, so no test touches the network or DNS.
config :kanban, Kanban.SSO.OIDC, req_options: [plug: {Req.Test, Kanban.SSO.OIDC}]
config :kanban, Kanban.SSO, resolver: {Kanban.SSOFixtures, :resolve}
config :kanban, Kanban.SSO.DomainVerification, resolver: Kanban.SSOFixtures.TxtResolver

# Jira import client (W3059): every request goes to a Req.Test stub and Jira
# hosts resolve from a fixed table, so no test touches the network or DNS.
# The client forces retry: false itself, so a 429 never waits.
config :kanban, Kanban.Imports.Sources.JiraCloud.Client,
  req_options: [plug: {Req.Test, Kanban.Imports.Sources.JiraCloud.Client}],
  resolver: {Kanban.ImportsFixtures, :resolve}

# Google's Play Integrity (W3450): both of its requests go to a Req.Test stub.
# No service account is set, so the check is off until a test sets one with
# Kanban.PlayIntegrityFixtures.
config :kanban, Kanban.Devices.PlayIntegrity,
  req_options: [plug: {Req.Test, Kanban.Devices.PlayIntegrity}]

# Kanban.PinnedHttp keeps a caller's :plug only when this is set (D502), so
# tests can stub with Req.Test; no other environment sets it, because a
# function plug can send to an address the URL check did not approve.
config :kanban, Kanban.PinnedHttp, allow_plug: true

# Speed up the after_goal grace window for tests so timing assertions
# can run synchronously via Oban.drain_queue(with_scheduled: true).
config :kanban, :after_goal_grace_window_ms, 1

# Rate limiting is disabled by default in the test suite so the shared test IP
# (127.0.0.1 / nil peer) does not cause cross-test interference. The
# throttle-specific tests opt back in with known limits via Application.put_env.
config :kanban, Kanban.RateLimit, enabled: false

# Key for Kanban.Encryption (TOTP secrets at rest). A fixed test-only key;
# production reads ENCRYPTION_KEY in runtime.exs.
config :kanban, Kanban.Encryption, key: "test-only-encryption-key-32byte!"

# Key for Kanban.AuditLog.Signing (signed audit exports and batches). With no
# AUDIT_SIGNING_KEY set, each test run generates its own Ed25519 key on first
# use and keeps it for the whole run; nothing is written to disk.
config :kanban, Kanban.AuditLog.Signing, fallback: :ephemeral

# Telemetry strict mode (W2336). Kanban.Telemetry.emit/3 and span/3 raise on an
# event or metadata key that Kanban.Telemetry.Catalog does not declare, so a
# telemetry mistake fails the test that made it. This is set ONLY here: in dev
# and prod an undeclared event is logged and skipped and an undeclared key is
# dropped, so telemetry can never take down a request. Forbidden keys (personal
# data, credentials) are dropped in every environment, strict or not.
config :kanban, Kanban.Telemetry, strict: true

# The test endpoint host stands in for the real site, so robots.txt there is
# the permissive one (W2891). Dev leaves this unset and disallows everything.
config :kanban, KanbanWeb.SeoController, indexable: true
