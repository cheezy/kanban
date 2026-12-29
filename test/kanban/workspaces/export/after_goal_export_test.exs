defmodule Kanban.Workspaces.Export.AfterGoalExportTest do
  @moduledoc """
  A goal's `after_goal` attempts (D596) through a workspace export and import:
  the hook's output never leaves in an archive and is dropped from one that
  carries it, and everything else about an attempt is kept.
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

  @output "D596 output marker"
  @failure %{
    "exit_code" => 1,
    "output" => @output,
    "duration_ms" => 42,
    "reported_at" => "2026-12-01T10:00:00Z"
  }
  @success %{@failure | "exit_code" => 0, "reported_at" => "2026-12-01T11:00:00Z"}

  defp reported(attempt), do: Map.delete(attempt, "output")

  # A goal's row in tasks.json, with nothing written to the database.
  defp exported_row(changes) do
    :tasks |> Serializer.encode_row(struct(Task, [type: :goal] ++ changes)) |> Jason.encode!()
  end

  defp exported(changes), do: changes |> exported_row() |> Jason.decode!()

  describe "serializer" do
    test "a workspace export holds no output in after_goal_result or after_goal_attempts" do
      row = exported_row(after_goal_result: @success, after_goal_attempts: [@failure, @success])

      refute row =~ @output
      refute row =~ ~s("output")
    end

    test "exit code, duration, time and a person's close are still exported" do
      close = %{"source" => "person", "user_id" => 7, "closed_at" => "2026-12-02T09:00:00Z"}
      row = exported(after_goal_result: close, after_goal_attempts: [@failure, close])

      assert row["after_goal_result"] == close
      assert row["after_goal_attempts"] == [reported(@failure), close]
    end

    test "a key nobody named is left out" do
      attempt = Map.put(@failure, "stderr", @output)

      assert exported(after_goal_result: attempt)["after_goal_result"] == reported(@failure)
    end

    test "a goal with no attempts exports as before" do
      row = exported([])

      assert Map.fetch!(row, "after_goal_result") == nil
      assert Map.fetch!(row, "after_goal_attempts") == []
    end

    test "an attempt that is not a map does not fail the export" do
      row = exported(after_goal_result: @output, after_goal_attempts: [@output, @failure, nil])

      assert row["after_goal_result"] == nil
      assert row["after_goal_attempts"] == [%{}, reported(@failure), %{}]
    end

    test "a stored list of attempts that is not a list does not fail the export" do
      assert exported(after_goal_attempts: @output)["after_goal_attempts"] == nil
    end
  end

  describe "export then import" do
    setup do
      ctx = seed_workspace(export_org_fixture())

      ctx.goal
      |> Ecto.Changeset.change(
        after_goal_status: :succeeded,
        after_goal_result: @success,
        after_goal_attempts: [@failure, @success]
      )
      |> Repo.update!()

      dir = tmp_export_dir()
      {:ok, export} = Export.request_export(ctx.org_admin, ctx.workspace)
      %{success: 1} = Oban.drain_queue(queue: :workspace_exports)
      path = Repo.get!(WorkspaceExport, export.id).file_path

      # The import makes a new workspace; the source boards go, so the imported
      # goal is the only one with its title.
      from(b in Board, where: b.workspace_id == ^ctx.workspace.id) |> Repo.delete_all()

      Map.merge(ctx, %{dir: dir, path: path, files: raw_archive(path)})
    end

    defp imported_goal(ctx, path) do
      assert {:ok, %{counts: %{tasks: 6}}} =
               Importer.import_archive(path, ctx.org_admin.email)

      Repo.get_by!(Task, title: ctx.goal.title)
    end

    test "keeps a goal's after-goal state", ctx do
      refute ctx.files |> Map.values() |> Enum.join() =~ @output

      goal = imported_goal(ctx, ctx.path)

      assert goal.after_goal_status == :succeeded
      assert goal.after_goal_result == reported(@success)
      assert goal.after_goal_attempts == [reported(@failure), reported(@success)]
    end

    test "an older archive with output imports without it", ctx do
      rows =
        ctx.files["tasks.json"]
        |> Jason.decode!()
        |> Enum.map(fn row ->
          if row["id"] == ctx.goal.id,
            do: %{
              row
              | "after_goal_result" => @success,
                "after_goal_attempts" => [@failure, @success]
            },
            else: row
        end)

      older = Map.put(ctx.files, "tasks.json", Jason.encode!(rows))
      assert older["tasks.json"] =~ @output

      goal = imported_goal(ctx, write_raw_archive(ctx.dir, older))

      assert goal.after_goal_result == reported(@success)
      assert goal.after_goal_attempts == [reported(@failure), reported(@success)]
    end
  end

  describe "decode_rows/2" do
    test "leaves a result or attempts of the wrong shape for the import to refuse" do
      rows = [
        %{"after_goal_result" => "text", "after_goal_attempts" => "text"},
        %{"after_goal_attempts" => ["text"]}
      ]

      assert Serializer.decode_rows(:tasks, Jason.encode!(rows)) == {:ok, rows}
    end
  end
end
