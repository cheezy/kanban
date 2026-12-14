defmodule Kanban.Imports.WriterTest do
  use Kanban.DataCase, async: true
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards.Board
  alias Kanban.Columns.Column
  alias Kanban.Decisions.DecisionAction
  alias Kanban.Imports.Planner
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Labels.Label
  alias Kanban.Labels.TaskLabel
  alias Kanban.Notifications.Notification
  alias Kanban.Tasks.Task

  @silent_workers [
    Kanban.Notifications.EmailWorker,
    Kanban.Notifications.GoalCompletedWorker,
    Kanban.Notifications.TargetStatusWorker,
    Kanban.Webhooks.DeliveryWorker,
    Kanban.Push.PushWorker,
    Kanban.AfterGoal.GraceWorker,
    Kanban.Forecasts.Worker,
    Kanban.Metrics.ThroughputRollupWorker,
    Kanban.AuditStream.DispatchWorker
  ]

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection.id,
        created_by_id: actor.id
      })

    stage_full_items(run, jira_board_items())

    %{actor: actor, workspace: workspace, run: run}
  end

  # -- helpers -----------------------------------------------------------------

  defp board_tasks(board) do
    Task
    |> join(:inner, [t], c in assoc(t, :column))
    |> where([_t, c], c.board_id == ^board.id)
    |> preload([:column, :labels])
    |> Repo.all()
  end

  defp by_key(board) do
    links = from(l in TaskLink, where: l.board_id == ^board.id) |> Repo.all()
    tasks = board |> board_tasks() |> Map.new(&{&1.id, &1})
    Map.new(links, &{&1.key, Map.fetch!(tasks, &1.task_id)})
  end

  defp counts do
    Map.new(
      [Board, RunBoard, Task, Label, TaskLabel, TaskLink, Column],
      &{&1, Repo.aggregate(&1, :count)}
    )
  end

  defp mapped(run), do: run |> Staging.plan_items() |> then(&Planner.map_run(run, &1))

  defp stra_plan(run) do
    {:ok, plan} = run |> mapped() |> BoardPlan.build("STRA")
    plan
  end

  # The preview's STRA board, as the Preview page shows it.
  defp stra_preview(run) do
    plan = run |> Staging.plan_items() |> then(&Planner.plan(run, &1))
    Enum.find(plan.boards, &(&1.project == "STRA"))
  end

  defp source, do: %{source: :jira_cloud, site_url: "https://acme.atlassian.net"}

  # -- write_board/3 -----------------------------------------------------------

  describe "write_board/3" do
    test "write_board/3 writes the fixture board", %{run: run, actor: actor} do
      assert {:ok, summary} = Writer.write_board(run, "STRA", actor)

      board = summary.board
      assert board.name == "STRA (from Jira)"
      assert board.ai_optimized_board
      assert summary.goals == 2
      assert summary.tasks == 8
      assert summary.links == 10

      assert %RunBoard{status: :written, container_key: "STRA"} =
               Repo.get_by!(RunBoard, run_id: run.id, board_id: board.id)

      # The same goals, tasks and columns the preview counted.
      preview = stra_preview(run)
      tasks = board_tasks(board)
      {goals, work} = Enum.split_with(tasks, &(&1.type == :goal))
      assert length(goals) == preview.goals
      assert length(work) == preview.tasks

      assert Enum.frequencies_by(work, & &1.column.name) ==
               Map.reject(preview.by_column, fn {_column, count} -> count == 0 end)

      tasks = by_key(board)

      # Goals in the column their children place them, with their own status.
      assert tasks["STRA-10"].type == :goal
      # (the leftmost column holding a child: its open sub-tasks are in Backlog)
      assert tasks["STRA-10"].column.name == "Backlog"
      assert tasks["STRA-10"].status == :in_progress
      assert tasks["STRA-20"].column.name == "Done"
      assert tasks["STRA-20"].status == :completed

      # A sub-task goes under the epic above its story; its story is kept.
      assert tasks["STRA-11"].parent_id == tasks["STRA-10"].id
      assert tasks["STRA-13"].parent_id == tasks["STRA-10"].id
      assert tasks["STRA-21"].parent_id == tasks["STRA-20"].id
      assert is_nil(tasks["STRA-30"].parent_id)

      link = Repo.get_by!(TaskLink, board_id: board.id, key: "STRA-13")
      assert link.unmapped["parent_key"] == "STRA-11"
      assert link.source == :jira_cloud
      assert link.source_site == "https://acme.atlassian.net"
      assert link.run_id == run.id
      assert link.external_id == "id-STRA-13"

      assert %{"v" => 1, "fields" => fields} = link.snapshot

      assert Map.keys(fields) |> Enum.sort() ==
               ~w(column complexity description labels priority status title type)

      assert fields["title"] ==
               :crypto.hash(:sha256, "Issue STRA-13") |> Base.encode16(case: :lower)

      # Positions run from 0 in each column, goals first.
      for {_column, in_column} <- tasks |> Map.values() |> Enum.group_by(& &1.column_id) do
        assert in_column |> Enum.map(& &1.position) |> Enum.sort() ==
                 Enum.to_list(0..(length(in_column) - 1))
      end

      # Created when Jira created it.
      assert tasks["STRA-41"].inserted_at == ~N[2026-10-02 09:00:00]

      # Labels once each per board ("backend" merges into "Backend"), with
      # the mapping's jira-status: labels, attached to their tasks.
      label_names =
        from(l in Label, where: l.board_id == ^board.id, select: l.name) |> Repo.all()

      assert Enum.sort(label_names) ==
               ["Backend", "Urgent", "jira-status: In Progress", "jira-status: In Review"] ++
                 ["jira-status: To Do"]

      names = fn key -> tasks[key].labels |> Enum.map(& &1.name) |> Enum.sort() end
      assert ["Backend", "Urgent"] -- names.("STRA-13") == []
      assert "Backend" in names.("STRA-11")
      refute "Urgent" in names.("STRA-11")

      # A Review task is in the review queue as of the import, with no decision.
      review = tasks["STRA-30"]
      assert review.column.name == "Review"
      assert review.needs_review
      assert review.review_status == :pending
      assert DateTime.diff(DateTime.utc_now(), review.review_requested_at) < 60
    end

    test "identifiers are sequential per type, in staging order", %{run: run, actor: actor} do
      {:ok, %{board: board}} = Writer.write_board(run, "STRA", actor)
      tasks = by_key(board)

      assert tasks["STRA-10"].identifier == "G1"
      assert tasks["STRA-20"].identifier == "G2"

      assert Enum.map(
               ~w(STRA-11 STRA-13 STRA-14 STRA-30 STRA-40 STRA-41 STRA-42),
               &tasks[&1].identifier
             ) ==
               ~w(W1 W2 W3 W4 W5 W6 W7)

      assert tasks["STRA-21"].identifier == "D1"
    end

    test "Dependencies and blocked status", %{run: run, actor: actor} do
      {:ok, summary} = Writer.write_board(run, "STRA", actor)
      tasks = by_key(summary.board)

      # An open sub-task waiting on started work is blocked.
      assert tasks["STRA-13"].dependencies == [tasks["STRA-11"].identifier]
      assert tasks["STRA-13"].status == :blocked

      # One waiting only on completed work stays open.
      assert tasks["STRA-14"].dependencies == [tasks["STRA-21"].identifier]
      assert tasks["STRA-14"].status == :open

      # Started work keeps its status.
      assert tasks["STRA-11"].status == :in_progress

      # A link to another board is dropped.
      assert tasks["STRA-30"].dependencies == []

      # The cycle breaks where the preview broke it: the newest issue's link
      # to the one it blocks.
      preview = stra_preview(run)

      assert [%{blocker_key: "STRA-42", blocked_key: "STRA-40"}] =
               Enum.filter(preview.dropped_links, &(&1.reason == :cycle))

      assert tasks["STRA-40"].dependencies == []
      assert tasks["STRA-41"].dependencies == [tasks["STRA-40"].identifier]
      assert tasks["STRA-42"].dependencies == [tasks["STRA-41"].identifier]
      assert summary.dependencies == 4
    end

    test "Second call is a no-op", %{run: run, actor: actor} do
      ref = :telemetry_test.attach_event_handlers(self(), [[:kanban, :board, :creation]])
      on_exit(fn -> :telemetry.detach(ref) end)

      assert {:ok, %{board: board}} = Writer.write_board(run, "STRA", actor)
      before = counts()

      assert {:ok, :already_written} = Writer.write_board(run, "STRA", actor)
      assert counts() == before

      # A plan written again inside the transaction finds the row too.
      assert {:ok, :already_written} = Writer.write_plan(run, stra_plan(run), source(), actor)
      assert counts() == before

      # Other async tests create boards too, so only this actor's count.
      board_id = board.id
      actor_id = actor.id
      assert_received {[:kanban, :board, :creation], ^ref, _, %{board_id: ^board_id}}
      refute_received {[:kanban, :board, :creation], ^ref, _, %{user_id: ^actor_id}}
    end

    test "a retry finds the written board before reading staging", %{run: run, actor: actor} do
      assert {:ok, _summary} = Writer.write_board(run, "STRA", actor)
      from(s in StagedItem, where: s.run_id == ^run.id) |> Repo.delete_all()

      assert {:ok, :already_written} = Writer.write_board(run, "STRA", actor)
    end

    test "No notification, email or webhook job enqueued", %{run: run, actor: actor} do
      assert {:ok, _summary} = Writer.write_board(run, "STRA", actor)

      for worker <- @silent_workers, do: refute_enqueued(worker: worker)
      assert all_enqueued() == []
      assert Repo.aggregate(DecisionAction, :count) == 0
      assert Repo.aggregate(Notification, :count) == 0
    end

    test "created_via is :import", %{run: run, actor: actor} do
      {:ok, %{board: board}} = Writer.write_board(run, "STRA", actor)
      tasks = board_tasks(board)

      assert tasks != []
      assert Enum.all?(tasks, &(&1.created_via == :import))
      assert Enum.all?(tasks, &(&1.created_by_id == actor.id))
    end

    test "A bad row rolls the board back", %{run: run, actor: actor} do
      assert {:ok, %{board: ops}} = Writer.write_board(run, "OPS", actor)
      before = counts()

      plan = stra_plan(run)
      [first | rest] = plan.tasks
      bad = put_in(first.attrs[:title], nil)

      assert {:error, {:invalid_row, :tasks, "STRA-11", %Ecto.Changeset{} = changeset}} =
               Writer.write_plan(run, %{plan | tasks: [bad | rest]}, source(), actor)

      assert %{title: ["can't be blank"]} = errors_on(changeset)

      # The board, its labels and its goals were written before the bad row
      # and are gone; the other board is untouched.
      assert counts() == before
      refute Repo.get_by(RunBoard, run_id: run.id, container_key: "STRA")
      assert Repo.get!(Board, ops.id)
      assert [%{key: "OPS-3"}] = from(l in TaskLink, where: l.board_id == ^ops.id) |> Repo.all()
      assert all_enqueued() == []
    end

    test "a workspace archived before the write is refused", %{
      run: run,
      actor: actor,
      workspace: workspace
    } do
      workspace
      |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
      |> Repo.update!()

      before = counts()

      assert {:error, :workspace_refused} = Writer.write_board(run, "STRA", actor)
      assert counts() == before
      assert all_enqueued() == []
    end

    test "a run with no connection is refused", %{run: run, actor: actor} do
      run = %{run | connection_id: nil}
      assert {:error, :connection_missing} = Writer.write_board(run, "STRA", actor)
    end

    test "a container with nothing to write is skipped", %{run: run, actor: actor} do
      before = counts()
      assert {:error, :nothing_to_write} = Writer.write_board(run, "NONE", actor)
      assert counts() == before
    end

    test "a run with an undecodable issue is refused", %{run: run, actor: actor} do
      stage_items(run, [%{key: "STRA-99", status_category: "in_progress"}])
      before = counts()

      assert {:error, :not_importable} = Writer.write_board(run, "STRA", actor)
      assert counts() == before
    end
  end

  describe "announce_written_board/2" do
    test "reloads the board once", %{run: run, actor: actor} do
      {:ok, %{board: board}} = Writer.write_plan(run, stra_plan(run), source(), actor)
      board_id = board.id
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{board_id}")

      columns = from(c in Column, where: c.board_id == ^board_id) |> Repo.all()
      assert :ok = Writer.announce_written_board(%{board: board, columns: columns}, actor)
      assert_receive {Kanban.Columns, :columns_changed, ^board_id}
    end
  end
end
