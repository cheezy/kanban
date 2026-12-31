defmodule Kanban.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      KanbanWeb.Telemetry,
      Kanban.Repo,
      # Rate-limit bucket store (Hammer/ETS) backing Kanban.RateLimit. Expired
      # buckets are swept every 10 minutes; the longest limit window is 15 min.
      {Kanban.RateLimiter, clean_period: :timer.minutes(10)},
      {DNSCluster, query: Application.get_env(:kanban, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: Kanban.PubSub},
      # Counts each API token's long-polling GET /api/tasks/next?wait=N
      # requests so one token cannot hold too many open (W3010). Entries
      # disappear with the request process that registered them.
      {Registry, keys: :duplicate, name: Kanban.Tasks.NextTaskWaiters},
      # Feature flags (Kanban.FeatureFlags, W2907). Its cache-bust notifier
      # subscribes to Kanban.PubSub, so it must start after it; Kanban.Repo,
      # which stores the toggles, is already up.
      FunWithFlags.Supervisor,
      # Fault-isolated supervisor for fire-and-forget background work, e.g.
      # off-request auth-email delivery (Kanban.Accounts.UserNotifier, D134).
      {Task.Supervisor, name: Kanban.TaskSupervisor},
      # Removes, at boot and every 15 minutes, the temporary directories a VM
      # killed during a signed audit export left behind.
      {Kanban.AuditLog.SignedExport.Sweeper, name: Kanban.AuditLog.SignedExport.Sweeper},
      # Caps how many signed audit exports hold a snapshot, and a pool
      # connection, at once (D424).
      Kanban.AuditLog.SignedExport.Slots,
      # ETS cache of highlighted review diffs (Kanban.Reviews.DiffHighlighter);
      # entries live one hour and are swept every 10 minutes.
      {Kanban.Reviews.DiffCache, name: Kanban.Reviews.DiffCache},
      KanbanWeb.AgentsPresence,
      # Pigeon dispatchers for native push (Kanban.Push). It starts a child
      # only for a platform whose credentials config/runtime.exs set, so dev
      # and test start none and never connect to Apple or Google.
      Kanban.Push.Supervisor,
      # Oban runs the after_goal grace-window worker (W493). The queue
      # depth is set deliberately low — these are one-shot timer jobs,
      # one per goal completion, not a high-throughput pipeline.
      {Oban, Application.fetch_env!(:kanban, Oban)},
      # Start a worker by calling: Kanban.Worker.start_link(arg)
      # {Kanban.Worker, arg},
      # ChromicPDF for server-side PDF generation. On macOS its Chrome runs
      # under Kanban.ChromeWatchdog, which stops it once this VM is gone.
      {ChromicPDF, Kanban.ChromeWatchdog.wrap(chromic_pdf_options())},
      # Start to serve requests, typically the last entry
      KanbanWeb.Endpoint
    ]

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Kanban.Supervisor]

    Kanban.Plans.BootReport.log_enforcement()

    # Kanban.Repo.init/2 turns Ecto's query log off; this logs queries in its
    # place with the plaintext of encrypted fields redacted (D431).
    :ok = Kanban.Repo.QueryLogger.attach()

    # Pigeon and Goth print private keys in crash reports: the push keys and the
    # key of the account that checks Android devices. This filter redacts them.
    # It adds nothing when none of these keys is configured.
    :ok = Kanban.Push.LogRedaction.install()

    # fun_with_flags logs every flag write at :debug with the user gate
    # ("user:<id>") in it; this drops that line (W2907). The Repo query log
    # redacts the same value (Kanban.Repo.QueryLogger).
    :ok = Kanban.FeatureFlags.quiet_library_log()

    :kanban
    |> Application.get_env(Kanban.Attachments.BlobCleanupWorker, [])
    |> Kanban.Attachments.BlobCleanupWorker.Settings.check!()

    children
    |> Supervisor.start_link(opts)
    |> start_audit_log_boot_check()
  end

  # Once the tree is up, check the audit log hardening off the boot path: the
  # check runs under the task supervisor, is a no-op unless config/prod.exs
  # sets :audit_log_boot_check, and never raises (Kanban.Release). The start
  # result is returned unchanged either way.
  defp start_audit_log_boot_check({:ok, _pid} = started) do
    Task.Supervisor.start_child(Kanban.TaskSupervisor, Kanban.Release, :audit_log_boot_check, [])
    started
  end

  defp start_audit_log_boot_check(other), do: other

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    KanbanWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  @doc false
  # Public (with @doc false) only so test/kanban/application_test.exs can pin
  # the options handed to ChromicPDF. start/2 passes them through
  # Kanban.ChromeWatchdog.wrap/1 first; test/test_helper.exs uses them
  # unwrapped for ChromicPDF.warm_up/1, whose Chrome exits on its own.
  #
  # `on_demand: true` is added only when the :chromic_pdf_on_demand flag is set,
  # which config/test.exs does (D367). Without it ChromicPDF starts a resident
  # headless Chrome at boot, and ExUnit does not shut the supervision tree down
  # cleanly, so every `mix test` run leaked one orphaned Chrome. The flag is
  # read at runtime (like :async_email_delivery in
  # Kanban.Accounts.UserNotifier) so no environment bakes another's value in;
  # production and dev never set it and keep the resident browser.
  def chromic_pdf_options do
    [
      no_sandbox: true,
      discard_stderr: true,
      chrome_args: "--disable-dev-shm-usage --disable-gpu",
      session_pool: [timeout: 30_000, init_timeout: 30_000, checkout_timeout: 30_000]
    ]
    |> put_chrome_executable(System.find_executable("google-chrome-stable"))
    |> put_on_demand(Application.get_env(:kanban, :chromic_pdf_on_demand, false))
  end

  defp put_chrome_executable(opts, nil), do: opts
  defp put_chrome_executable(opts, path), do: [{:chrome_executable, path} | opts]

  defp put_on_demand(opts, true), do: [{:on_demand, true} | opts]
  defp put_on_demand(opts, _not_set), do: opts
end
