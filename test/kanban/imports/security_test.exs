defmodule Kanban.Imports.SecurityTest do
  @moduledoc """
  The Jira import's telemetry, audit events and secret handling, checked
  together (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 20 and 21).

  Every MVP event of section 21.1 is in `Kanban.Telemetry.Catalog` with its
  metrics, persist and tags fields and in `docs/telemetry.md`; every MVP
  audit action of section 21.2 is declared with its keys and labelled in
  all seven locales; the free-text audit keys stay in the stored row and out
  of telemetry; and the connection's API token never reaches a log line, an
  Oban job's args or errors, an inspected struct, or the report.
  """

  # Not async: the log checks lower the global Logger level, as
  # Kanban.AuditLogTest does, and feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_storage: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Report
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.JiraStub
  alias Kanban.Organizations
  alias Kanban.Telemetry.Catalog
  alias Kanban.TelemetryDoc
  alias KanbanWeb.AuditLogActions

  require Logger

  @site "https://example-site.atlassian.net"

  # Logged inside every capture, so a refute on the captured log cannot pass
  # because nothing was captured at all.
  @canary "W3096 log capture canary"

  # Section 21.1, the MVP subset and Phase 1b's attachments span; resync and
  # run_finished wait for Phase 3.
  # name => {kind, metrics, persist, tags}
  @mvp_events %{
    [:kanban, :import, :fetch] => {:span, [summary: :duration], false, [:source, :outcome]},
    [:kanban, :import, :attachments] => {:span, [summary: :duration], false, [:source, :outcome]},
    [:kanban, :import, :write] => {:span, [summary: :duration], false, [:source, :outcome]},
    [:kanban, :import, :run_undone] => {:event, [counter: :count], true, [:source]},
    [:kanban, :import, :rewrite_drafted] => {:event, [counter: :count], true, [:outcome]},
    [:kanban, :import, :rewrite_decided] => {:event, [counter: :count], true, [:outcome]}
  }

  # Section 21.2, what is built, with the keys each declares:
  # import_run_resynced and import_run_finished wait for Phase 3.
  @common [:user_id, :organization_id, :workspace_id]
  @mvp_actions %{
    import_connection_created: @common ++ [:connection_id],
    import_connection_deleted: @common ++ [:connection_id, :reason],
    import_run_started: @common ++ [:run_id],
    import_run_imported: @common ++ [:run_id, :board_count, :task_count],
    import_archive_downloaded: @common ++ [:run_id],
    import_report_downloaded: @common ++ [:run_id, :format],
    import_run_undone: @common ++ [:run_id, :board_count, :task_count],
    import_undo_refused: @common ++ [:run_id, :reason],
    import_restricted_opted_in: @common ++ [:run_id, :issue_count, :rewrite_allowed],
    import_bundle_fetched: @common ++ [:run_id, :rewrite_id, :token_id],
    import_rewrite_file_downloaded: @common ++ [:run_id, :rewrite_id, :file_id, :token_id],
    import_draft_submitted: @common ++ [:run_id, :rewrite_id, :token_id, :task_count],
    import_rewrite_signed_off: @common ++ [:run_id, :rewrite_id, :dropped_count],
    import_rewrite_sent_back: @common ++ [:run_id, :rewrite_id, :dropped_count],
    import_rewrite_rebuilt: @common ++ [:run_id, :rewrite_id],
    import_rewrite_draft_discarded: @common ++ [:run_id, :rewrite_id],
    import_rewrite_left_in_jira: @common ++ [:run_id, :rewrite_id],
    import_action_refused: @common ++ [:run_id, :action, :surface]
  }

  @translated_locales ~w(de es fr ja pt zh)

  describe "the telemetry catalog" do
    test "Every MVP event is in the catalog" do
      for {name, {kind, metrics, persist, tags}} <- @mvp_events do
        assert {:ok, entry} = Catalog.fetch(name), "#{inspect(name)} is not in the catalog"
        assert entry.kind == kind
        assert entry.metrics == metrics
        assert entry.persist == persist
        assert entry.tags == tags
        assert Enum.all?(entry.tags, &(&1 in entry.metadata))
        refute :run_id in entry.tags
      end
    end

    test "every MVP event is documented in docs/telemetry.md" do
      rows = TelemetryDoc.doc_path() |> File.read!() |> TelemetryDoc.reference_rows()

      for name <- Map.keys(@mvp_events) do
        {:ok, entry} = Catalog.fetch(name)
        assert rows[name] == TelemetryDoc.row(entry), "#{inspect(name)} is not documented"
      end
    end

    test "no import event declares a site, account, key, title or free text" do
      free_text = [
        :site_url,
        :email,
        :account_id,
        :key,
        :title,
        :reason,
        :note,
        :dropped_issues,
        :left_in_jira_reason
      ]

      for %{domain: :import} = entry <- Catalog.events() do
        assert entry.metadata -- free_text == entry.metadata,
               "#{inspect(entry.name)} declares free text"
      end
    end
  end

  describe "the audit actions" do
    test "Every audit action has keys and labels" do
      for {action, keys} <- @mvp_actions do
        name = [:kanban, :audit, action]
        assert {:ok, entry} = Catalog.fetch(name), "#{action} is not declared"
        assert Enum.sort(entry.metadata) == Enum.sort(keys), "#{action} declares other keys"

        string = Atom.to_string(action)
        label = AuditLogActions.action_label(string)
        refute label == string, "#{action} has no label"

        for locale <- @translated_locales do
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            translated = AuditLogActions.action_label(string)
            refute translated in [string, label], "#{action} untranslated (#{locale})"
          end)
        end
      end
    end

    test "the catalog declares exactly the MVP import_ audit actions" do
      declared =
        for %{domain: :audit, name: [:kanban, :audit, action]} <- Catalog.events(),
            action |> Atom.to_string() |> String.starts_with?("import_"),
            do: action

      assert Enum.sort(declared) == @mvp_actions |> Map.keys() |> Enum.sort()
    end
  end

  describe "free-text audit keys" do
    setup :org_setup

    test "Free-text keys absent from telemetry", ctx do
      attach_telemetry([
        [:kanban, :audit, :import_rewrite_signed_off],
        [:kanban, :audit, :import_rewrite_left_in_jira],
        [:kanban, :telemetry, :metadata_dropped]
      ])

      base = [
        user_id: ctx.admin.id,
        organization_id: ctx.organization.id,
        workspace_id: ctx.workspace.id,
        run_id: ctx.run.id
      ]

      :ok =
        AuditLog.event(
          :import_rewrite_signed_off,
          base ++ [dropped_count: 1, dropped_issues: ["STRA-7"]]
        )

      :ok =
        AuditLog.event(
          :import_rewrite_left_in_jira,
          base ++ [left_in_jira_reason: "Ana owns STRA-9, see Payments rework"]
        )

      assert [signed] = AuditLog.list_events([action: "import_rewrite_signed_off"], order: :asc)
      assert signed.metadata["dropped_issues"] == ["STRA-7"]

      assert [left] = AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)
      assert left.metadata["left_in_jira_reason"] == "Ana owns STRA-9, see Payments rework"

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_signed_off], _,
                      signed_meta}

      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_left_in_jira], _,
                      left_meta}

      refute Map.has_key?(signed_meta, :dropped_issues)
      refute Map.has_key?(left_meta, :left_in_jira_reason)
      refute inspect(signed_meta) =~ "STRA-7"
      refute inspect(left_meta) =~ "STRA-9"
      # Kept out on purpose, not dropped as undeclared keys.
      refute_received {:telemetry_event, [:kanban, :telemetry, :metadata_dropped], _, _}
    end
  end

  describe "the Jira API token" do
    # The fetch job stores an archive of what it fetched.
    @describetag :tmp_dir
    setup [:archive_storage, :org_setup]

    setup do
      original = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: original) end)
    end

    test "Token absent from logs, job args and inspect", ctx do
      %{token: token, email: email} = secrets(ctx)
      basic = Base.encode64("#{email}:#{token}")

      attach_telemetry([
        [:kanban, :import, :fetch, :stop],
        [:kanban, :import, :write, :stop],
        [:kanban, :audit, :import_run_started],
        [:kanban, :audit, :import_run_imported]
      ])

      log =
        capture_log([level: :debug], fn ->
          Logger.debug(@canary)
          assert {:ok, _fetching} = Fetch.start_fetch(ctx.admin_scope, ctx.run)
          JiraStub.stub_fetch()
          assert %{success: 1} = Oban.drain_queue(queue: :imports)

          assert {:ok, _importing} = Imports.start_import(ctx.admin_scope, Repo.reload!(ctx.run))
          assert %{success: 2} = Oban.drain_queue(queue: :imports)
        end)

      assert log =~ @canary
      assert %{status: :imported} = Repo.reload!(ctx.run)

      for secret <- [token, email, basic], do: refute(log =~ secret)

      metadata =
        for event <- [
              [:kanban, :import, :fetch, :stop],
              [:kanban, :import, :write, :stop],
              [:kanban, :import, :write, :stop],
              [:kanban, :audit, :import_run_started],
              [:kanban, :audit, :import_run_imported]
            ] do
          assert_receive {:telemetry_event, ^event, _measurements, metadata}
          metadata
        end

      dump = inspect(metadata, limit: :infinity, printable_limit: :infinity)
      for secret <- [token, email, basic, @site], do: refute(dump =~ secret)

      fetch_worker = inspect(FetchWorker)
      import_worker = inspect(ImportWorker)
      jobs = Oban.Job |> where([j], j.worker in [^fetch_worker, ^import_worker]) |> Repo.all()

      assert jobs |> Enum.map(& &1.worker) |> Enum.sort() ==
               [fetch_worker, import_worker, import_worker]

      for job <- jobs do
        assert Map.keys(job.args) -- ["container_key", "run_id"] == []
        dump = inspect(job, limit: :infinity, printable_limit: :infinity)
        for secret <- [token, email, @site], do: refute(dump =~ secret)
      end

      {:ok, conn} = Queries.load_credential(ctx.workspace, ctx.connection.id)
      assert conn.api_token == token
      dump = inspect(conn, limit: :infinity, printable_limit: :infinity)
      refute dump =~ token
      refute dump =~ email
    end

    test "a refused token fails the run and logs no credential", ctx do
      %{token: token, email: email} = secrets(ctx)
      fetching = run_in(ctx, :fetching)
      JiraStub.stub_fetch(%{{:search, nil} => {401, %{"errorMessages" => [token]}}})

      log =
        capture_log([level: :debug], fn ->
          Logger.debug(@canary)
          assert :ok = perform_job(FetchWorker, %{run_id: fetching.id})
        end)

      assert log =~ @canary
      failed = Repo.reload!(fetching)
      assert failed.status == :failed
      for secret <- [token, email], do: refute(log =~ secret)
      refute inspect(failed, limit: :infinity) =~ token
    end

    test "An error path that formats the connection", ctx do
      %{token: token, email: email} = secrets(ctx)
      fetching = run_in(ctx, :fetching)
      {:ok, conn} = Queries.load_credential(ctx.workspace, ctx.connection.id)

      # A crash on the last attempt: Oban records the formatted exception and
      # stacktrace in the job's errors, as it would in production.
      JiraStub.stub_fetch(%{
        {:search, nil} => fn _payload -> raise ArgumentError, "Jira stub crashed" end
      })

      {:ok, _job} =
        %{run_id: fetching.id} |> FetchWorker.new(max_attempts: 1) |> Oban.insert()

      log =
        capture_log([level: :debug], fn ->
          Logger.debug(@canary)
          assert %{discard: 1} = Oban.drain_queue(queue: :imports, with_safety: true)
        end)

      assert log =~ @canary
      assert %{status: :failed} = Repo.reload!(fetching)
      fetch_worker = inspect(FetchWorker)
      [job] = Oban.Job |> where([j], j.worker == ^fetch_worker) |> Repo.all()
      errors = inspect(job.errors, limit: :infinity, printable_limit: :infinity)
      assert errors =~ "Jira stub crashed"

      # A stacktrace that holds the connection formats it through Inspect,
      # which leaves the redacted fields out.
      formatted =
        Exception.format(:error, %RuntimeError{message: "boom"}, [
          {Client, :get, [conn, "/rest/api/3/myself", []], [file: ~c"client.ex", line: 1]}
        ])

      assert formatted =~ "Kanban.Imports.Connection"

      for text <- [log, errors, formatted], secret <- [token, email] do
        refute text =~ secret
      end
    end

    test "the report holds no credential", ctx do
      %{token: token, email: email} = secrets(ctx)

      run =
        run_fixture(ctx.workspace, %{
          status: :imported,
          connection_id: ctx.connection.id,
          created_by_id: ctx.admin.id
        })

      stage_full_items(run, jira_board_items())

      page_scope =
        ctx.admin_scope
        |> Scope.put_organization_membership(Organizations.get_membership(ctx.admin))
        |> Scope.put_workspace(ctx.workspace)

      assert {:ok, report} = Report.run_report(page_scope, run.id)
      assert report.run_id == run.id
      dump = inspect(report, limit: :infinity, printable_limit: :infinity)

      for secret <- [token, email], do: refute(dump =~ secret)
    end
  end

  # -- helpers -------------------------------------------------------------------

  defp org_setup(_context) do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    connection = connection_fixture(workspace, admin, site_url: @site)

    run =
      run_fixture(workspace, %{
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA", "STRB"], "epics" => []}
      })

    %{
      organization: organization,
      admin: admin,
      admin_scope: Scope.for_user(admin),
      workspace: workspace,
      connection: connection,
      run: run
    }
  end

  defp run_in(ctx, status),
    do: ctx.run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  # The token and email as stored, decrypted.
  defp secrets(ctx) do
    %Connection{api_token: token, email: email} = Repo.get!(Connection, ctx.connection.id)
    assert is_binary(token) and token != ""
    %{token: token, email: email}
  end
end
