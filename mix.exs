defmodule Kanban.MixProject do
  use Mix.Project

  def project do
    [
      app: :kanban,
      version: "3.4.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      # Consolidation is a runtime optimization tests don't need, and leaving it
      # on in :test means every recompile of a struct that derives a protocol
      # impl (e.g. the `redact:`-generated Inspect on Kanban.Accounts.User) warns
      # "protocol has already been consolidated". Disable it in :test to silence.
      consolidate_protocols: Mix.env() != :test,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      test_coverage: test_coverage(),
      usage_rules: usage_rules(),
      # Reference comments in the POT/PO files name the file only, not the
      # line. With line numbers, any edit that shifts lines in a file with
      # gettext calls made default.pot stale, and only the after_goal hook's
      # `gettext.extract --check-up-to-date` noticed (G531, G476).
      gettext: [write_reference_line_numbers: false],
      # fun_with_flags is a `runtime: false` dependency (Kanban.Application
      # starts FunWithFlags.Supervisor itself, after Kanban.PubSub), and a
      # release leaves out every runtime: false dependency. Loading it here
      # keeps its modules in the production release (W2907).
      releases: [kanban: [applications: [fun_with_flags: :load]]]
    ]
  end

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Kanban.Application, []},
      extra_applications: [:logger, :runtime_tools, :public_key]
    ]
  end

  def cli do
    [
      preferred_envs: [precommit: :test]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  defp deps do
    [
      {:bcrypt_elixir, "~> 4.0"},
      {:mdex, "~> 0.16"},
      # mdex renders through a parser package it no longer pulls in by itself.
      {:mdex_native, "~> 0.5"},
      # Server-side diff highlighting (Kanban.Reviews.DiffHighlighter). Only
      # maintained lexers: JavaScript and CSS stay plain (design decision 11).
      {:makeup, "~> 1.2"},
      {:makeup_elixir, "~> 1.0"},
      {:makeup_erlang, "~> 1.1"},
      {:makeup_eex, "~> 2.0"},
      {:makeup_html, "~> 1.0"},
      {:phoenix, "~> 1.8.1"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.2.0"},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:phoenix_live_dashboard, "~> 0.9.0"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      {:swoosh, "~> 1.16"},
      {:gen_smtp, "~> 1.3"},
      {:castore, "~> 1.0"},
      {:chromic_pdf, "~> 1.17"},
      {:elixlsx, "~> 0.6"},
      {:req, "~> 0.5"},
      {:hammer, "~> 7.4"},
      {:nimble_totp, "~> 1.0"},
      {:oidcc, "~> 3.9"},
      {:simple_saml, "~> 1.2"},
      {:simple_xml, "~> 1.3"},
      {:eqrcode, "~> 0.3.0"},
      {:tz, "~> 0.28"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 1.0"},
      {:jason, "~> 1.2"},
      {:dns_cluster, "~> 0.3.0"},
      {:bandit, "~> 1.5"},
      {:ecto_psql_extras, "~> 0.8"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:usage_rules, "~> 1.0", only: [:dev]},
      # override: oidcc 3.9.2 caps its optional igniter below 0.9.0, which keeps
      # hex.outdated (and so the before_doing gate) failing. Drop the override
      # once oidcc accepts igniter 0.9.
      {:igniter, "~> 0.9", only: [:dev], override: true},
      {:sobelow, "~> 0.13", only: [:dev, :test], runtime: false},
      {:tidewave, "~> 0.2", only: :dev},
      {:error_tracker, "~> 0.7"},
      {:oban, "~> 2.18"},
      # Native push senders (Kanban.Push.APNs / Kanban.Push.FCM). Only the
      # prod release starts its dispatchers; dev and test never contact
      # Apple or Google.
      {:pigeon, "~> 2.1"},
      # Feature flags behind Kanban.FeatureFlags (W2907). runtime: false so it
      # does not start before Kanban.PubSub; Kanban.Application starts
      # FunWithFlags.Supervisor in the right place instead.
      {:fun_with_flags, "~> 1.13", runtime: false},
      # Decodes what Apple's App Attest sends (Kanban.Devices.AppAttest)
      {:cbor, "~> 1.0"},
      {:mox, "~> 1.3", only: :test}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: ["deps.get", "ecto.setup", "assets.setup", "assets.build"],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["compile", "tailwind kanban", "esbuild kanban"],
      "assets.deploy": [
        "tailwind kanban --minify",
        "esbuild kanban --minify",
        "phx.digest"
      ],
      precommit: [
        "compile --warnings-as-errors",
        "deps.unlock --unused",
        "format",
        "gettext.extract --check-up-to-date",
        "dark_mode.scan",
        "dark_mode.contrast --enforce",
        "test --warnings-as-errors",
        "credo --strict"
      ]
    ]
  end

  defp test_coverage do
    [
      summary: [threshold: 90],
      ignore_modules: [
        Kanban.AccountsFixtures,
        Kanban.Application,
        Kanban.BoardsFixtures,
        Kanban.DataCase,
        Kanban.Release,
        Kanban.Repo,
        Kanban.TasksFixtures,
        KanbanWeb.API.ErrorJSON,
        KanbanWeb.API.FallbackController,
        KanbanWeb.BoardLive.FormComponent,
        KanbanWeb.ConnCase,
        KanbanWeb.CoreComponents,
        KanbanWeb.ErrorHTML,
        KanbanWeb.ErrorJSON,
        KanbanWeb.Layouts,
        KanbanWeb.NavComponents,
        KanbanWeb.NotificationUnsubscribeHTML,
        KanbanWeb.PageController,
        KanbanWeb.PageHTML,
        KanbanWeb.Plugs.Locale,
        KanbanWeb.Router,
        KanbanWeb.Telemetry,
        Mix.Tasks.DarkMode.EnsureAuditUser,
        Mix.Tasks.DarkMode.Scan,
        Mix.Tasks.Kanban.BackfillChangedFiles,
        Mix.Tasks.Kanban.ScanMissingDiffs
      ]
    ]
  end

  defp usage_rules do
    [
      file: "AGENTS.md",
      usage_rules: [
        ~r/^usage_rules/
      ],

      # or use skills
      skills: [
        location: ".claude/skills",
        # build skills that combine multiple usage rules
        build: [
          "phoenix-framework": [
            description:
              "Use this skill working with Phoenix Framework. Consult this when working with the web layer, controllers, views, liveviews etc.",
            # Include all Phoenix dependencies
            usage_rules: [:phoenix, ~r/^phoenix\//]
          ]
        ]
      ]
    ]
  end
end
