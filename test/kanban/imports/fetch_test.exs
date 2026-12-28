defmodule Kanban.Imports.FetchTest do
  # Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_of: 1, run_archive_fixture: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Repo

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, admin)

    run =
      run_fixture(workspace, %{
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    %{
      organization: organization,
      admin: admin,
      member: member,
      admin_scope: Scope.for_user(admin),
      member_scope: Scope.for_user(member),
      # What a page holds: the user, their membership and the current workspace.
      admin_page_scope: page_scope(admin, workspace),
      member_page_scope: page_scope(member, workspace),
      workspace: workspace,
      run: run
    }
  end

  defp staged_count(run) do
    StagedItem |> where([s], s.run_id == ^run.id) |> Repo.aggregate(:count)
  end

  # Straight into the table: staging through Staging needs a fetching run,
  # and these tests stage for runs in other states too.
  defp stage_one(run) do
    now = DateTime.utc_now(:second)

    Repo.insert_all(StagedItem, [
      %{
        run_id: run.id,
        external_id: "10001",
        data: %{"a" => 1},
        byte_size: 7,
        inserted_at: now,
        updated_at: now
      }
    ])
  end

  defp page_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Kanban.Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end

  defp with_status(run, status),
    do: run |> Ecto.Changeset.change(status: status) |> Repo.update!()

  describe "start_fetch/3" do
    test "moves a draft run to fetching, queues its job and audits it", ctx do
      attach_telemetry([:kanban, :audit, :import_run_started])
      :ok = Fetch.subscribe(ctx.run.id)

      assert {:ok, %Run{status: :fetching} = run} = Fetch.start_fetch(ctx.admin_scope, ctx.run)

      assert %DateTime{} = run.last_fetched_at
      assert_enqueued(worker: FetchWorker, args: %{run_id: run.id}, queue: :imports)

      assert [event] = AuditLog.list_events([action: "import_run_started"], order: :asc)
      assert event.metadata["run_id"] == run.id
      assert event.metadata["user_id"] == ctx.admin.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert_receive {:telemetry_event, [:kanban, :audit, :import_run_started], _m, _metadata}

      assert_receive {:import_run_updated, %{status: :fetching}}
    end

    test "fixes the date its done work goes back to in the scope the run holds now", ctx do
      recent = %{"projects" => ["STRA"], "epics" => [], "closed_work" => "recent"}
      # Saved by another request after ctx.run was read.
      ctx.run |> Ecto.Changeset.change(scope: recent) |> Repo.update!()

      now = DateTime.utc_now()
      assert {:ok, run} = Fetch.start_fetch(ctx.admin_scope, ctx.run)

      # Both sides of midnight, should it fall during the call.
      assert run.scope in [
               Kanban.Imports.Scope.freeze(recent, now),
               Kanban.Imports.Scope.freeze(recent, DateTime.utc_now())
             ]

      assert %{"closed_since" => <<_date::binary-size(10)>>} = run.scope
      assert Repo.reload!(run).scope == run.scope
    end

    test "fetches only the scope the caller expects, when it names one", ctx do
      expected = Repo.reload!(ctx.run).scope
      another = %{"projects" => ["STRB"], "epics" => [], "closed_work" => "all"}
      ctx.run |> Ecto.Changeset.change(scope: another) |> Repo.update!()

      assert Fetch.start_fetch(ctx.admin_scope, ctx.run, expected_scope: expected) ==
               {:error, :scope_changed}

      assert %Run{status: :draft, scope: ^another} = Repo.reload!(ctx.run)
      refute_enqueued(worker: FetchWorker)
      assert AuditLog.list_events([action: "import_run_started"], order: :asc) == []

      assert {:ok, %Run{status: :fetching}} =
               Fetch.start_fetch(ctx.admin_scope, ctx.run, expected_scope: another)
    end

    test "refuses a member and queues nothing", ctx do
      assert Fetch.start_fetch(ctx.member_scope, ctx.run) == {:error, :forbidden}

      assert Repo.reload!(ctx.run).status == :draft
      refute_enqueued(worker: FetchWorker)
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "fetch"
    end

    test "refuses a run past its draft", ctx do
      fetched = with_status(ctx.run, :fetched)

      assert Fetch.start_fetch(ctx.admin_scope, fetched) == {:error, :invalid_transition}
      refute_enqueued(worker: FetchWorker)
    end

    test "a second start of the same run is stale and queues one job", ctx do
      assert {:ok, _run} = Fetch.start_fetch(ctx.admin_scope, ctx.run)
      assert Fetch.start_fetch(ctx.admin_scope, ctx.run) == {:error, :stale}

      assert [_one] = all_enqueued(worker: FetchWorker)
      assert [_one_event] = AuditLog.list_events([action: "import_run_started"], order: :asc)
    end

    test "a run whose saved scope chooses nothing stays a draft", ctx do
      empty = ctx.run |> Ecto.Changeset.change(scope: %{}) |> Repo.update!()

      assert Fetch.start_fetch(ctx.admin_scope, empty) == {:error, :invalid_scope}

      assert Repo.reload!(empty).status == :draft
      refute_enqueued(worker: FetchWorker)
      assert AuditLog.list_events([action: "import_run_started"], order: :asc) == []
    end
  end

  describe "cancel_run/3" do
    for status <- [:draft, :fetching, :fetched] do
      test "cancels a #{status} run and purges its staging", ctx do
        run = with_status(ctx.run, unquote(status))
        stage_one(run)

        assert {:ok, %Run{status: :cancelled}} = Fetch.cancel_run(ctx.admin_scope, run)

        assert Repo.reload!(run).status == :cancelled
        assert staged_count(run) == 0
      end
    end

    test "cancels the run's queued job", ctx do
      {:ok, fetching} = Fetch.start_fetch(ctx.admin_scope, ctx.run)

      assert {:ok, _cancelled} = Fetch.cancel_run(ctx.admin_scope, fetching)

      worker = inspect(FetchWorker)

      jobs = from(j in Oban.Job, where: j.worker == ^worker)
      assert [%Oban.Job{state: "cancelled"}] = Repo.all(jobs)
    end

    test "cancels from where the run is now, not where the page last saw it", ctx do
      fetching = with_status(ctx.run, :fetching)
      _fetched = with_status(fetching, :fetched)

      assert {:ok, %Run{status: :cancelled}} = Fetch.cancel_run(ctx.admin_scope, fetching)
    end

    test "refuses a run that can no longer be cancelled", ctx do
      cancelled = with_status(ctx.run, :cancelled)

      assert Fetch.cancel_run(ctx.admin_scope, cancelled) == {:error, :invalid_transition}
    end

    test "leaves a run alone whose import has started since the page was read", ctx do
      fetched = with_status(ctx.run, :fetched)
      stage_one(fetched)
      run_archive_fixture(fetched)
      importing = with_status(fetched, :importing)

      for run <- [fetched, importing] do
        assert Fetch.cancel_run(ctx.admin_scope, run) == {:error, :invalid_transition}
      end

      assert Repo.reload!(ctx.run).status == :importing
      assert staged_count(ctx.run) == 1
      assert archive_of(ctx.run)
    end

    test "refuses a member and keeps the staging", ctx do
      run = with_status(ctx.run, :fetching)
      stage_one(run)

      assert Fetch.cancel_run(ctx.member_scope, run) == {:error, :forbidden}

      assert Repo.reload!(run).status == :fetching
      assert staged_count(run) == 1
    end
  end

  describe "fail/2" do
    test "settles a fetching run with its code and purges its staging", ctx do
      run = with_status(ctx.run, :fetching)
      stage_one(run)

      assert Fetch.fail(run, "staging_limit") == :failed

      assert %{status: :failed, error: "staging_limit"} = Repo.reload!(run)
      assert staged_count(run) == 0
    end

    test "leaves a run another request already moved", ctx do
      run = with_status(ctx.run, :fetching)
      _cancelled = with_status(run, :cancelled)

      assert Fetch.fail(run, "unauthorized") == :cancelled
      assert %{status: :cancelled, error: nil} = Repo.reload!(run)
    end

    test "only takes a known code", ctx do
      assert_raise FunctionClauseError, fn -> Fetch.fail(ctx.run, "Jira said no") end
    end
  end

  describe "give_up/1" do
    test "fails a run still fetching as jira_unavailable", ctx do
      run = with_status(ctx.run, :fetching)
      stage_one(run)

      assert Fetch.give_up(run.id) == :failed

      assert %{status: :failed, error: "jira_unavailable"} = Repo.reload!(run)
      assert staged_count(run) == 0
    end

    test "leaves any other run as it is", ctx do
      assert Fetch.give_up(ctx.run.id) == :skipped
      assert Repo.reload!(ctx.run).status == :draft
    end
  end

  describe "give_up_stranded/0" do
    test "gives up the fetching runs whose job is gone, and no other", ctx do
      run = fn status ->
        run_fixture(ctx.workspace, %{status: status, progress: %{"pages" => 1}})
      end

      states = ~w(available scheduled retryable executing)

      live =
        for state <- states do
          run = run.(:fetching)
          {:ok, job} = %{run_id: run.id} |> FetchWorker.new() |> Oban.insert()
          job |> Ecto.Changeset.change(state: state) |> Repo.update!()
          run
        end

      gone = run.(:fetching)
      {:ok, job} = %{run_id: gone.id} |> FetchWorker.new() |> Oban.insert()
      job |> Ecto.Changeset.change(state: "discarded") |> Repo.update!()
      fetched = run.(:fetched)

      assert Fetch.give_up_stranded() == 1

      assert %{status: :failed, error: "archive_failed"} = Repo.reload!(gone)
      assert Repo.reload!(fetched).status == :fetched
      assert live |> Enum.map(&Repo.reload!(&1).status) |> Enum.uniq() == [:fetching]
    end
  end

  describe "retry_archive/1" do
    test "enqueues one job, marked as the archive's, for later", ctx do
      assert {:ok, %Oban.Job{conflict?: false}} = Fetch.retry_archive(ctx.run)
      assert {:ok, %Oban.Job{conflict?: true}} = Fetch.retry_archive(ctx.run)

      assert [job] = all_enqueued(worker: FetchWorker)
      assert job.args == %{"run_id" => ctx.run.id, "archive" => true}
      assert job.state == "scheduled"
    end
  end

  describe "check/1" do
    test "needs the connection while pages are left, and only the creator after them", ctx do
      run = with_status(ctx.run, :fetching)
      assert {:ok, %Run{}, connection} = Fetch.check(run.id)
      assert connection.id == ctx.run.connection_id

      from(c in Kanban.Imports.Connection, where: c.id == ^connection.id)
      |> Repo.update_all(set: [api_token: nil])

      assert {:fail, %Run{}, "token_missing"} = Fetch.check(run.id)

      staged = run |> Ecto.Changeset.change(progress: %{"pages" => 1}) |> Repo.update!()
      assert {:staged, %Run{}} = Fetch.check(staged.id)

      staged |> Ecto.Changeset.change(created_by_id: ctx.member.id) |> Repo.update!()
      assert {:fail, %Run{}, "not_allowed"} = Fetch.check(staged.id)
    end

    test "stops for a run that is gone or no longer fetching", ctx do
      assert Fetch.check(ctx.run.id) == :stop
      assert Fetch.check(0) == :stop
    end
  end

  describe "connection_for/2" do
    test "returns whom and what a job acts for", ctx do
      assert {:ok, access} = Fetch.connection_for(ctx.run, :import)
      assert access.creator.id == ctx.admin.id
      assert access.workspace.id == ctx.workspace.id
      assert access.connection.id == ctx.run.connection_id
    end

    test "refuses a creator who is gone or lost the role", ctx do
      assert Fetch.connection_for(%{ctx.run | created_by_id: nil}, :import) ==
               {:error, "not_allowed"}

      assert Fetch.connection_for(%{ctx.run | created_by_id: ctx.member.id}, :import) ==
               {:error, "not_allowed"}
    end

    test "refuses a run with no connection, or one whose token is gone", ctx do
      assert Fetch.connection_for(%{ctx.run | connection_id: nil}, :import) ==
               {:error, "connection_missing"}

      from(c in Kanban.Imports.Connection, where: c.id == ^ctx.run.connection_id)
      |> Repo.update_all(set: [api_token: nil])

      assert Fetch.connection_for(ctx.run, :import) == {:error, "token_missing"}
    end
  end

  describe "check_source/1" do
    test "gives connection_for/2's answers, and records no refusal", ctx do
      assert Fetch.check_source(ctx.run) == :ok

      no_creator = %{ctx.run | created_by_id: nil}
      member = %{ctx.run | created_by_id: ctx.member.id}
      no_connection = %{ctx.run | connection_id: nil}

      from(c in Kanban.Imports.Connection, where: c.id == ^ctx.run.connection_id)
      |> Repo.update_all(set: [api_token: nil])

      codes = for run <- [no_creator, member, no_connection, ctx.run], do: Fetch.check_source(run)

      assert codes ==
               for(
                 code <- ~w(not_allowed not_allowed connection_missing token_missing),
                 do: {:error, code}
               )

      assert Kanban.AuditLog.list_events([action: "import_action_refused"], order: :asc) == []
    end
  end

  describe "the Kanban.Imports delegates" do
    test "start, cancel and subscribe go through Kanban.Imports", ctx do
      :ok = Kanban.Imports.subscribe_run(ctx.admin_page_scope, ctx.run.id)

      assert {:ok, %Run{status: :fetching} = run} =
               Kanban.Imports.start_fetch(ctx.admin_scope, ctx.run)

      assert_receive {:import_run_updated, %{status: :fetching}}
      assert {:ok, %Run{status: :cancelled}} = Kanban.Imports.cancel_run(ctx.admin_scope, run)
      assert_receive {:import_run_updated, %{status: :cancelled}}
    end
  end

  describe "subscribe_run/2" do
    test "subscribes only someone get_run/2 lets see the run", ctx do
      assert Kanban.Imports.subscribe_run(ctx.member_page_scope, ctx.run.id) ==
               {:error, :not_found}

      assert Kanban.Imports.subscribe_run(nil, ctx.run.id) == {:error, :not_found}

      Fetch.broadcast(%{ctx.run | status: :fetching})
      refute_receive {:import_run_updated, _update}

      assert :ok = Kanban.Imports.subscribe_run(ctx.admin_page_scope, ctx.run.id)
      Fetch.broadcast(%{ctx.run | status: :fetching})
      assert_receive {:import_run_updated, %{status: :fetching}}
    end
  end

  test "all_staged?/1 needs a committed page and no next one" do
    assert Fetch.all_staged?(%Run{page_token: nil, progress: %{"pages" => 1}})

    refute Fetch.all_staged?(%Run{page_token: "next", progress: %{"pages" => 1}})
    refute Fetch.all_staged?(%Run{page_token: nil, progress: %{"pages" => 0}})
    refute Fetch.all_staged?(%Run{page_token: nil, progress: %{}})
  end

  test "error_codes/0 names every code a failed run can hold" do
    assert "archive_failed" in Fetch.error_codes()
    assert "staging_limit" in Fetch.error_codes()
    assert "connection_missing" in Fetch.error_codes()
  end
end
