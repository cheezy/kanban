defmodule Kanban.Imports.Workers.FetchExclusiveTest do
  @moduledoc """
  One running fetch per workspace (`Kanban.Imports.FetchTurn`), with real job
  rows run through `Oban.drain_queue/1`, so a job is `executing`, snoozed and
  retried as Oban does it. `Kanban.Imports.FetchTurnRaceTest` races the turn
  itself on several connections.
  """
  # Feature flags are global state, and a fetch is run by a process of its own.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_storage: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.FetchTurn
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.JiraStub
  alias Kanban.Repo

  # The job stores an archive of what it fetched.
  @moduletag :tmp_dir
  setup :archive_storage

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization, name: "Platform")

    ctx = %{organization: organization, admin: admin, workspace: workspace}
    Map.merge(ctx, %{first: fetching_run(ctx, workspace), second: fetching_run(ctx, workspace)})
  end

  defp fetching_run(ctx, workspace) do
    connection =
      connection_fixture(workspace, ctx.admin, site_url: "https://example-site.atlassian.net")

    run_fixture(workspace, %{
      status: :fetching,
      connection_id: connection.id,
      created_by_id: ctx.admin.id,
      scope: %{"projects" => ["STRA", "STRB"], "epics" => []}
    })
  end

  defp enqueue(run), do: %{run_id: run.id} |> FetchWorker.new() |> Oban.insert!()

  defp drain(opts \\ []), do: Oban.drain_queue([queue: :imports] ++ opts)

  # Starts the fetch of `run` in a process of its own and returns once it waits
  # for its first page. It goes on when sent `:go`.
  defp start_paused(run) do
    JiraStub.stub_fetch(%{{:search, nil} => paused_page(self())})
    job = enqueue(run)
    fetch = Task.async(fn -> drain() end)
    assert_receive {:paused, pid}, 5_000
    assert Repo.reload!(job).state == "executing"
    # What the paused fetch asked so far; the next requests are another's.
    _ = JiraStub.requests()
    JiraStub.stub_fetch()

    {fetch, pid}
  end

  # The first page, answered once the process that asks for it is sent `:go`.
  defp paused_page(test_pid) do
    first_page = JiraStub.two_pages()[nil]

    fn _payload ->
      send(test_pid, {:paused, self()})
      receive do: (:go -> first_page)
    end
  end

  defp finish({fetch, pid}) do
    send(pid, :go)
    assert %{success: 1} = Task.await(fetch)
  end

  test "of two concurrent jobs of a workspace one runs and one snoozes, then runs", ctx do
    attach_telemetry([:kanban, :import, :fetch, :stop])
    :ok = Fetch.subscribe(ctx.second.id)
    running = start_paused(ctx.first)
    waiting = enqueue(ctx.second)

    assert %{snoozed: 1, success: 0} = drain()

    # Nothing was asked of Jira, and the job comes back by itself.
    assert JiraStub.requests() == []
    assert %{state: "scheduled", attempt: 0} = snoozed = Repo.reload!(waiting)
    assert_in_delta DateTime.diff(snoozed.scheduled_at, DateTime.utc_now()), 30, 5

    second_id = ctx.second.id

    assert_receive {:telemetry_event, _event, %{api_calls: 0, rate_limited: 0},
                    %{outcome: :queued, run_id: ^second_id}}

    assert_receive {:import_run_updated, %{id: ^second_id, status: :fetching, progress: progress}}
    assert progress["phase"] == "queued"
    assert ctx.second |> Repo.reload!() |> FetchTurn.queued?()

    # Still waiting: another try, but nothing new to tell the page.
    assert %{snoozed: 1} = drain(with_scheduled: true)
    refute_received {:import_run_updated, %{id: ^second_id}}

    finish(running)
    assert Repo.reload!(ctx.first).status == :fetched

    assert %{success: 1} = drain(with_scheduled: true)
    assert_receive {:import_run_updated, %{id: ^second_id, progress: %{"phase" => "issues"}}}

    fetched = Repo.reload!(ctx.second)
    assert fetched.status == :fetched
    assert fetched.progress == %{"phase" => "issues", "done" => 12, "total" => 12, "pages" => 2}
  end

  test "a fetch of another workspace runs at the same time", ctx do
    other_workspace = org_workspace_fixture(ctx.organization, name: "Mobile")
    other = fetching_run(ctx, other_workspace)
    running = start_paused(ctx.first)
    enqueue(other)

    assert %{success: 1, snoozed: 0} = drain()

    assert Repo.reload!(other).status == :fetched
    assert Repo.reload!(ctx.first).status == :fetching
    finish(running)
  end

  test "a fetch that crashed no longer keeps another one waiting", ctx do
    crashing = enqueue(ctx.first)
    JiraStub.stub_fetch(%{{:search, nil} => fn _payload -> raise "Jira stub crashed" end})
    assert %{failure: 1} = drain()
    assert %{state: "retryable", meta: %{"holds_fetch_turn" => true}} = Repo.reload!(crashing)

    JiraStub.stub_fetch()
    enqueue(ctx.second)

    assert %{success: 1, snoozed: 0} = drain()
    assert Repo.reload!(ctx.second).status == :fetched

    # The crashed one goes on too, when Oban tries it again.
    assert %{success: 1} = drain(with_scheduled: true)
    assert Repo.reload!(ctx.first).status == :fetched
  end

  test "a fetch waiting out a 429 does not hold the turn", ctx do
    enqueue(ctx.first)
    JiraStub.stub_fetch(%{{:search, nil} => :rate_limited})
    assert %{snoozed: 1} = drain()

    JiraStub.stub_fetch()
    enqueue(ctx.second)

    assert %{success: 1, snoozed: 0} = drain()
    assert Repo.reload!(ctx.second).status == :fetched
  end

  test "a queued run can be cancelled and its job never runs", ctx do
    running = start_paused(ctx.first)
    waiting = enqueue(ctx.second)
    assert %{snoozed: 1} = drain()

    queued = Repo.reload!(ctx.second)
    scope = Scope.for_user(ctx.admin)
    assert {:ok, cancelled} = Fetch.cancel_run(scope, queued)

    assert cancelled.status == :cancelled
    refute FetchTurn.queued?(cancelled)
    assert Repo.reload!(waiting).state == "cancelled"
    finish(running)
  end

  test "a run with only its archive left does not wait: it asks Jira for nothing", ctx do
    staged =
      ctx.second
      |> Ecto.Changeset.change(progress: %{"done" => 0, "total" => 0, "pages" => 1})
      |> Repo.update!()

    running = start_paused(ctx.first)
    enqueue(staged)

    assert %{success: 1, snoozed: 0} = drain()

    assert Repo.reload!(staged).status == :fetched
    assert JiraStub.requests() == []
    finish(running)
  end

  describe "the limit of 20 rate-limit snoozes" do
    setup do
      JiraStub.stub_fetch(%{{:search, nil} => :rate_limited})
    end

    test "does not count the waits for another fetch", ctx do
      meta = %{"snoozed" => 219, "fetch_turn_waits" => 200}

      assert {:snooze, 1} = perform_job(FetchWorker, %{run_id: ctx.first.id}, meta: meta)
      assert Repo.reload!(ctx.first).status == :fetching
    end

    test "still fails the run once 20 of them were for a 429", ctx do
      meta = %{"snoozed" => 220, "fetch_turn_waits" => 200}

      assert :ok = perform_job(FetchWorker, %{run_id: ctx.first.id}, meta: meta)
      assert %{status: :failed, error: "rate_limited"} = Repo.reload!(ctx.first)
    end
  end
end
