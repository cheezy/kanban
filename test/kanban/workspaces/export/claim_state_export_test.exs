defmodule Kanban.Workspaces.Export.ClaimStateExportTest do
  @moduledoc """
  A task's `claimed_by_agent` and `last_signal_at` (W3167) through a workspace
  export and import: the export never writes them, whether set or null, and an
  import drops them from an archive that carries them.
  """
  # async: false — points the process-wide :export_dir at a directory of its own.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.WorkspaceExportFixtures

  alias Kanban.Boards.Board
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Export
  alias Kanban.Workspaces.Export.Importer
  alias Kanban.Workspaces.Export.Serializer
  alias Kanban.Workspaces.Export.WorkspaceExport
  alias Kanban.Workspaces.Workspace

  @agent "ai_agent:W3167 export marker"

  setup do
    ctx = seed_workspace(export_org_fixture())
    signal_at = DateTime.utc_now()

    {1, _} =
      from(t in Task, where: t.id == ^ctx.first.id)
      |> Repo.update_all(set: [claimed_by_agent: @agent, last_signal_at: signal_at])

    dir = tmp_export_dir()
    path = export_archive(ctx)

    Map.merge(ctx, %{dir: dir, path: path, files: raw_archive(path), signal_at: signal_at})
  end

  defp export_archive(ctx) do
    {:ok, export} = Export.request_export(ctx.org_admin, ctx.workspace)
    %{success: 1} = Oban.drain_queue(queue: :workspace_exports)
    Repo.get!(WorkspaceExport, export.id).file_path
  end

  defp task_rows(files), do: files["tasks.json"] |> Jason.decode!() |> Map.new(&{&1["id"], &1})

  # The seeded titles are unique, so a title names one imported task.
  defp imported(ctx, %Task{title: title}) do
    board_ids = org_board_ids(ctx.organization.id)

    from(t in Task,
      join: c in assoc(t, :column),
      where: c.board_id in subquery(board_ids) and t.title == ^title
    )
    |> Repo.one!()
  end

  defp org_board_ids(organization_id) do
    from(b in Board,
      join: w in Workspace,
      on: w.id == b.workspace_id,
      where: w.organization_id == ^organization_id,
      select: b.id
    )
  end

  test "neither field is an exported task field" do
    refute :claimed_by_agent in Serializer.fields(:tasks)
    refute :last_signal_at in Serializer.fields(:tasks)
  end

  test "neither is the agent's wait for its user (W3374)" do
    refute :user_wait_kind in Serializer.fields(:tasks)
    refute :user_wait_started_at in Serializer.fields(:tasks)
  end

  test "a task with both fields set exports without either", ctx do
    row = task_rows(ctx.files)[ctx.first.id]

    assert row["title"] == ctx.first.title
    refute Map.has_key?(row, "claimed_by_agent")
    refute Map.has_key?(row, "last_signal_at")
    refute ctx.files |> Map.values() |> Enum.join() =~ "W3167 export marker"
  end

  test "a task with both fields null exports without error and without either", ctx do
    task = Repo.get!(Task, ctx.second.id)
    assert task.claimed_by_agent == nil
    assert task.last_signal_at == nil

    row = task_rows(ctx.files)[ctx.second.id]

    assert row["title"] == ctx.second.title
    refute Map.has_key?(row, "claimed_by_agent")
    refute Map.has_key?(row, "last_signal_at")
  end

  test "an import drops both fields from an archive that carries them", ctx do
    crafted =
      Map.put(
        ctx.files,
        "tasks.json",
        ctx.files
        |> task_rows()
        |> Map.values()
        |> Enum.map(
          &Map.merge(&1, %{
            "claimed_by_agent" => @agent,
            "last_signal_at" => DateTime.to_iso8601(ctx.signal_at)
          })
        )
        |> Jason.encode!()
      )

    assert {:ok, decoded} = Serializer.decode_rows(:tasks, crafted["tasks.json"])
    refute Enum.any?(decoded, &Map.has_key?(&1, "claimed_by_agent"))
    refute Enum.any?(decoded, &Map.has_key?(&1, "last_signal_at"))

    from(b in Board, where: b.workspace_id == ^ctx.workspace.id) |> Repo.delete_all()

    assert {:ok, %{counts: %{tasks: 6}}} =
             ctx.dir |> write_raw_archive(crafted) |> Importer.import_archive(ctx.org_admin.email)

    task = imported(ctx, ctx.first)
    assert task.claimed_by_agent == nil
    assert task.last_signal_at == nil
  end
end
