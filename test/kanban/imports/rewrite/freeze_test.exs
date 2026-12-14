defmodule Kanban.Imports.Rewrite.FreezeTest do
  use Kanban.DataCase, async: true

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Writer

  # A split epic (STRA-10 started, STRA-12 not started), a rewrite-only epic
  # (STRA-50) and a not-started story with no epic (STRA-60).
  defp items do
    jira_board_items() ++
      [
        jira_epic("STRA-50", jira_status(:todo)),
        jira_item("STRA-51", jira_under("STRA-50")),
        jira_item("STRA-12", jira_under("STRA-10")),
        jira_item("STRA-60")
      ]
  end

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

    stage_full_items(run, items())
    {:ok, summary} = Writer.write_board(run, "STRA", actor)

    %{run: run, actor: actor, board: summary.board, summary: summary}
  end

  defp rewrite(run, group_key), do: Repo.get_by!(Rewrite, run_id: run.id, group_key: group_key)

  defp keys(bundle_json, section),
    do: bundle_json |> Jason.decode!() |> Map.fetch!(section) |> Enum.map(& &1["key"])

  describe "after_write/3" do
    test "Freeze moves preparing to pending", %{run: run, summary: summary} do
      assert rewrite(run, "STRA-50").status == :preparing

      assert :ok = Freeze.after_write(run, "STRA", {:ok, summary})

      for group <- ["STRA-10", "STRA-50", "no_epic:STRA"] do
        frozen = rewrite(run, group)
        assert frozen.status == :pending
        assert is_binary(frozen.bundle_json)
        assert frozen.bundle_sha256 == Rewrite.sha256_hex(frozen.bundle_json)
        assert %DateTime{} = frozen.bundle_ready_at
      end

      # The rewrite-only epic sends the epic and its story to the agent.
      assert keys(rewrite(run, "STRA-50").bundle_json, "items") == ["STRA-50", "STRA-51"]
      assert keys(rewrite(run, "STRA-50").bundle_json, "context_items") == []

      # The split epic sends its not-started story, with the started work
      # (the epic, its story and that story's sub-tasks) as context only.
      split = rewrite(run, "STRA-10").bundle_json
      assert keys(split, "items") == ["STRA-12"]
      assert "STRA-11" in keys(split, "context_items")
      assert "STRA-10" in keys(split, "context_items")

      assert keys(rewrite(run, "no_epic:STRA").bundle_json, "items") == ["STRA-60"]
    end

    test "a retried job freezes what its earlier attempt left preparing", %{run: run} do
      assert :ok = Freeze.after_write(run, "STRA", {:ok, :already_written})
      assert rewrite(run, "STRA-50").status == :pending
    end

    test "a refused write, or a board this run never wrote, freezes nothing", %{run: run} do
      assert :ok = Freeze.after_write(run, "STRA", {:error, :workspace_refused})
      assert :ok = Freeze.after_write(run, "OPS", {:ok, :already_written})
      assert rewrite(run, "STRA-50").status == :preparing
    end

    test "a frozen rewrite is not frozen again", %{run: run, board: board} do
      assert %{frozen: 3, failed: 0} = Freeze.freeze_board(run, board.id)
      first = rewrite(run, "STRA-50")

      assert %{frozen: 0, failed: 0} = Freeze.freeze_board(run, board.id)
      assert rewrite(run, "STRA-50").bundle_ready_at == first.bundle_ready_at
    end
  end

  describe "freeze_board/2: a rewrite that cannot be frozen" do
    test "stays preparing when an item to rewrite cannot be decoded", ctx do
      %{run: run, board: board} = ctx
      # Staged with only a kind and a title: Split places it, Decoder refuses it.
      stage_items(run, [%{key: "STRA-61"}])

      log =
        capture_log(fn ->
          assert %{frozen: 2, failed: 1} = Freeze.freeze_board(run, board.id)
        end)

      no_epic = rewrite(run, "no_epic:STRA")
      assert no_epic.status == :preparing
      assert is_nil(no_epic.bundle_json)
      assert log =~ "rewrite #{no_epic.id} left preparing: undecodable"
      refute log =~ "STRA-61"
    end

    test "stays preparing when its group is gone from staging", ctx do
      %{run: run, board: board} = ctx
      Repo.delete_all(Kanban.Imports.StagedItem)

      capture_log(fn ->
        assert %{frozen: 0, failed: 3} = Freeze.freeze_board(run, board.id)
      end)

      assert rewrite(run, "STRA-50").status == :preparing
    end
  end
end
