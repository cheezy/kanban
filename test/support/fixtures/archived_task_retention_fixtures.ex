defmodule Kanban.ArchivedTaskRetentionFixtures do
  @moduledoc """
  Test helpers for an Organization's archived task retention: a column on one
  of the Organization's boards, archived tasks with a chosen archive time, and
  the site setting `archived_task_retention_days`.

  `put_site_days/1` changes application env, which is global, so a test
  module that calls it must not be async.
  """

  import Ecto.Query

  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @doc "A column on a board in one of the Organization's workspaces."
  def org_column(organization) do
    workspace = Kanban.WorkspacesFixtures.org_workspace_fixture(organization)
    board = Kanban.BoardsFixtures.board_fixture(Kanban.AccountsFixtures.user_fixture())

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [workspace_id: workspace.id])

    Kanban.ColumnsFixtures.column_fixture(board)
  end

  @doc "A task in `column` archived at `at`."
  def archived_task(column, at) do
    task = Kanban.TasksFixtures.task_fixture(column)
    from(t in Task, where: t.id == ^task.id) |> Repo.update_all(set: [archived_at: at])
    task
  end

  @doc """
  Sets the site setting `archived_task_retention_days` to `days` (`nil`
  unsets it) for the rest of the test, restoring the original on exit.
  """
  def put_site_days(days) do
    original = Application.get_env(:kanban, Kanban.Retention.PurgeWorker)

    Application.put_env(
      :kanban,
      Kanban.Retention.PurgeWorker,
      Keyword.put(original, :archived_task_retention_days, days)
    )

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:kanban, Kanban.Retention.PurgeWorker, original)
    end)
  end

  @doc "Form params choosing a number of days."
  def days_attrs(n),
    do: %{"archived_task_retention" => "days", "archived_task_retention_days" => "#{n}"}
end
