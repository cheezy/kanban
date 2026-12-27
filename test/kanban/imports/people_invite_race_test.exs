defmodule Kanban.Imports.PeopleInviteRaceTest do
  @moduledoc """
  Shows that two invites of one address at the same moment queue one job
  (`Kanban.Imports.People.Invites.invite/4`), using real, separate Postgres
  sessions: the first one has queued its job and not committed when the second
  starts. The second waits, and then finds the job. A check without the lock
  would find nothing and queue another.

  On one run the run's row lock makes it wait; on two runs of a workspace the
  lock of `Kanban.Imports.People.Waiting` does.

  It also shows that a job about to send never renews an invitation somebody
  else sends at that moment: it finds theirs, or theirs waits for it.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async; `on_exit` deletes them,
  the jobs and the feature flag's gate included. An accepted invite writes no
  audit row, which could never be deleted.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.FeatureFlags
  alias Kanban.Imports.People
  alias Kanban.Imports.Workers.InviteWorker
  alias Kanban.LockSessions
  alias Kanban.Organizations.Organization
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Invitations
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    name = "Invite race #{System.unique_integer([:positive])}"
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(name) end)

    admin = Repo.insert!(%User{email: email(name), hashed_password: "unused"})
    organization = organization_fixture(name: name)
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: name)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)

    [first, second] =
      for _ <- 1..2 do
        run = run_fixture(workspace, %{status: :fetched, created_by_id: admin.id})
        ann = "Ann" |> jira_person() |> Map.put(:email, "ann@example.com")
        stage_full_items(run, [jira_item("PROJ-1", assignee: ann)])
        run
      end

    %{scope: %Scope{user: admin, workspace: workspace}, first: first, second: second}
  end

  test "two invites on one run queue one job", ctx do
    assert race(ctx, ctx.first, ctx.first) == {:ok, {:error, :already_waiting}}
    assert length(jobs([ctx.first])) == 1
  end

  test "two invites on two runs of the workspace queue one job", ctx do
    assert race(ctx, ctx.first, ctx.second) == {:ok, {:error, :already_waiting}}
    assert length(jobs([ctx.first, ctx.second])) == 1
  end

  # The job reads the open invitations twice: to see whether to send, and to
  # see whether there is one to renew. The second read decides, so an
  # invitation saved between the two is found, and one that comes after it
  # waits until the job has saved. Then it is as if it was sent a moment later.
  describe "somebody else's invitation while a job is about to send" do
    test "stays as it is when it is saved before the job decides", %{scope: scope} = ctx do
      job = queue(ctx)

      after_read(1, fn ->
        session = in_own_session(fn -> settings_invite(scope) end)
        send(self(), {:saved, Task.await(session)})
      end)

      assert :ok = InviteWorker.perform(job)

      assert_received {:saved, {:ok, %{id: id, token_hash: hash}}}
      assert [%{id: ^id, role: :member, token_hash: ^hash}] = invitations(scope)
      assert_received {:email, %{to: [{_, "ann@example.com"}]}}
      refute_received {:email, _}
    end

    test "to the workspace waits once the job has decided, and then wins", ctx do
      assert {:ok, %{id: id, token_hash: hash}} = invite_once_decided(ctx, nil)
      assert [%{id: ^id, role: :member, token_hash: ^hash}] = invitations(ctx.scope)
    end

    test "to a board waits once the job has decided", %{scope: scope} = ctx do
      board = Repo.insert!(%Board{name: "Race", workspace_id: scope.workspace.id})
      assert {:ok, %{id: id}} = invite_once_decided(ctx, board.id)
      assert [%{role: :guest, board_id: nil}, %{id: ^id, role: :member}] = invitations(scope)
    end
  end

  # Queued before `after_read/2` counts, since choosing Invite reads them too.
  defp queue(%{scope: scope, first: run}) do
    :ok = People.invite(scope, run, "acc-Ann")
    [job] = jobs([run])
    job
  end

  # Runs the job, and starts a settings invite when the job has read whether
  # there is an invitation to renew. The job goes on only when that one waits.
  defp invite_once_decided(%{scope: scope} = ctx, board_id) do
    job = queue(ctx)

    after_read(2, fn ->
      session = in_own_session(fn -> settings_invite(scope, board_id) end)
      # In a session of its own: this one is in the job's transaction, which
      # would go on seeing the first list of sessions it read.
      watcher = in_own_session(fn -> LockSessions.await_lock_waiters(1) end)
      Task.await(watcher)
      send(self(), {:waited, session})
    end)

    assert :ok = InviteWorker.perform(job)
    assert_received {:waited, session}
    Task.await(session)
  end

  defp settings_invite(%Scope{user: admin, workspace: workspace}, board_id \\ nil) do
    attrs = %{"email" => "ann@example.com", "role" => "member", "board_id" => board_id}
    Invitations.invite_to_workspace(admin, workspace, attrs, &"https://example.test/#{&1}")
  end

  defp invitations(%Scope{workspace: workspace}) do
    query = from(i in Invitation, where: i.workspace_id == ^workspace.id, order_by: i.id)
    Repo.all(query)
  end

  # Calls `fun` once this process has read the invitations `count` times.
  defp after_read(count, fun) do
    test_pid = self()
    id = "after-read-#{System.unique_integer([:positive])}"
    reads = :counters.new(1, [])

    :telemetry.attach(
      id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata.source == "workspace_invitations" do
          :counters.add(reads, 1, 1)

          if :counters.get(reads, 1) == count, do: fun.()
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # Both invites, the second started once the first has queued its job, which
  # commits only when the second waits on a lock.
  defp race(ctx, first_run, second_run) do
    test_pid = self()

    first =
      in_own_session(fn ->
        {:ok, result} =
          Repo.transaction(fn ->
            result = People.invite(ctx.scope, first_run, "acc-Ann")
            send(test_pid, :queued)
            receive do: (:commit -> result)
          end)

        result
      end)

    assert_receive :queued, 5_000
    second = in_own_session(fn -> People.invite(ctx.scope, second_run, "acc-Ann") end)

    LockSessions.await_lock_waiters(1)
    send(first.pid, :commit)
    {Task.await(first), Task.await(second)}
  end

  # Runs `fun` in a task with a database session of its own.
  defp in_own_session(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Repo.checkout(fn ->
        Repo.query!("SET lock_timeout = '5s'")
        result = fun.()
        Repo.query!("RESET lock_timeout")
        result
      end)
    end)
  end

  defp jobs(runs), do: runs |> Enum.map(& &1.id) |> jobs_of() |> Repo.all()

  defp jobs_of(run_ids) do
    ids = Enum.map(run_ids, &Integer.to_string/1)
    from(j in Oban.Job, where: fragment("?->>'run_id'", j.args) in ^ids)
  end

  defp email(name) do
    local = name |> String.downcase() |> String.replace(" ", "-")
    local <> "@example.com"
  end

  # on_exit runs in its own process, which needs its own connection. The runs
  # and their staged issues go with the workspace.
  defp delete_committed(name) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    workspaces = from(w in Workspace, where: w.name == ^name)

    from(r in Kanban.Imports.Run,
      where: r.workspace_id in subquery(select(workspaces, [w], w.id)),
      select: r.id
    )
    |> Repo.all()
    |> jobs_of()
    |> Repo.delete_all()

    boards = from(b in Board, where: b.workspace_id in subquery(select(workspaces, [w], w.id)))
    Repo.delete_all(boards)

    Repo.delete_all(workspaces)
    organizations = from(o in Organization, where: o.name == ^name)

    from(m in OrganizationMember,
      where: m.organization_id in subquery(select(organizations, [o], o.id))
    )
    |> Repo.delete_all()

    Repo.delete_all(organizations)

    if admin = Repo.get_by(User, email: email(name)) do
      :ok = FeatureFlags.disable_for_user(:jira_import, admin)
      Repo.delete!(admin)
    end
  end
end
