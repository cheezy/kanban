defmodule Kanban.Imports.WriterRewritesTest do
  use Kanban.DataCase, async: true

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.AuditLog
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Writer

  # The fixture board, plus not-started work: a rewrite-only epic (STRA-50),
  # one left in Jira on the Rewrite or import page (STRA-70), a not-started
  # story under the started epic STRA-10 (a split epic) and a not-started
  # story with no epic.
  defp rewrite_items do
    jira_board_items() ++
      [
        jira_epic("STRA-50", jira_status(:todo), title: "Billing"),
        jira_item("STRA-51", jira_under("STRA-50")),
        jira_epic("STRA-70", jira_status(:todo)),
        jira_item("STRA-71", jira_under("STRA-70")),
        jira_item("STRA-12", jira_under("STRA-10")),
        jira_item("STRA-60")
      ]
  end

  setup do
    organization = organization_fixture()
    actor = user_fixture()
    organization_member_fixture(organization, actor, :org_admin)
    chooser = user_fixture()
    organization_member_fixture(organization, chooser, :org_admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, actor)

    run =
      run_fixture(workspace, %{
        status: :importing,
        connection_id: connection.id,
        created_by_id: actor.id
      })

    stage_full_items(run, rewrite_items())

    %{actor: actor, chooser: chooser, workspace: workspace, run: run}
  end

  defp leave_before_import(run, group, by_id) do
    left = %{
      group => %{
        "epic_key" => group,
        "project" => "STRA",
        "reason" => "Owned by the payments team",
        "by_id" => by_id,
        "at" => "2026-12-13T10:00:00Z"
      }
    }

    run |> Ecto.Changeset.change(options: %{"left_in_jira" => left}) |> Repo.update!()
  end

  defp rewrites(run) do
    from(r in Rewrite, where: r.run_id == ^run.id, order_by: r.id)
    |> Repo.all()
    |> Map.new(&{&1.group_key, &1})
  end

  defp goal_of(board, key) do
    from(l in TaskLink, where: l.board_id == ^board.id and l.key == ^key, select: l.task_id)
    |> Repo.one!()
  end

  describe "write_board/3: rewrites" do
    test "Import creates rewrite rows", ctx do
      run = leave_before_import(ctx.run, "STRA-70", ctx.chooser.id)
      attach_telemetry([:kanban, :audit, :import_rewrite_left_in_jira])

      assert {:ok, summary} = Writer.write_board(run, "STRA", ctx.actor)
      assert summary.rewrites == 4
      board = summary.board

      rows = rewrites(run)

      assert rows |> Map.keys() |> Enum.sort() == [
               "STRA-10",
               "STRA-50",
               "STRA-70",
               "no_epic:STRA"
             ]

      assert rows |> Map.values() |> Enum.all?(&(&1.board_id == board.id and &1.round == 1))

      # A split epic: under the goal this board wrote for it.
      split = rows["STRA-10"]
      assert split.status == :preparing
      assert split.goal_id == goal_of(board, "STRA-10")
      assert split.epic_external_id == "id-STRA-10"
      assert split.epic_external_key == "STRA-10"

      # A rewrite-only epic has no goal yet; nor has a no-epic group.
      assert %Rewrite{status: :preparing, goal_id: nil, epic_external_id: "id-STRA-50"} =
               rows["STRA-50"]

      assert %Rewrite{status: :preparing, goal_id: nil, epic_external_key: nil} =
               rows["no_epic:STRA"]

      left = rows["STRA-70"]
      assert left.status == :left_in_jira
      assert left.left_in_jira_reason == "Owned by the payments team"
      assert left.left_in_jira_by_id == ctx.chooser.id
      assert left.left_in_jira_at == ~U[2026-12-13 10:00:00Z]
      assert is_nil(left.bundle_json) and is_nil(left.bundle_sha256)

      assert [event] = AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)
      assert event.metadata["user_id"] == ctx.chooser.id
      assert event.metadata["rewrite_id"] == left.id
      assert event.metadata["run_id"] == run.id
      assert event.metadata["workspace_id"] == ctx.workspace.id
      assert event.metadata["left_in_jira_reason"] == "Owned by the payments team"

      # Telemetry after commit, without the reason.
      assert_receive {:telemetry_event, [:kanban, :audit, :import_rewrite_left_in_jira], _m,
                      metadata}

      assert metadata.rewrite_id == left.id
      refute Map.has_key?(metadata, :left_in_jira_reason)
    end

    test "a retry writes no second rewrite", ctx do
      assert {:ok, %{rewrites: 4}} = Writer.write_board(ctx.run, "STRA", ctx.actor)
      assert {:ok, :already_written} = Writer.write_board(ctx.run, "STRA", ctx.actor)

      assert map_size(rewrites(ctx.run)) == 4
    end

    test "a chooser deleted since is recorded as nobody", ctx do
      gone = user_fixture()
      run = leave_before_import(ctx.run, "STRA-70", gone.id)
      Repo.delete!(gone)

      assert {:ok, _summary} = Writer.write_board(run, "STRA", ctx.actor)

      assert %Rewrite{status: :left_in_jira, left_in_jira_by_id: nil} = rewrites(run)["STRA-70"]
      assert [event] = AuditLog.list_events([action: "import_rewrite_left_in_jira"], order: :asc)
      refute event.metadata["user_id"]
    end

    test "a board with no not-started work gets no rewrite", ctx do
      assert {:ok, %{rewrites: 0}} = Writer.write_board(ctx.run, "OPS", ctx.actor)
    end
  end
end
