defmodule Kanban.RetentionFixtures do
  @moduledoc """
  Test helpers for archived task retention: a board in an Organization with a
  join time, an Organization's period in force and waiting change, archiving a
  task at a given time, dependencies, and the site setting
  `archived_task_retention_days`.

  `put_site_archived_days/1` changes application env and registers an
  `on_exit` to restore it, so call it from a test or `setup` of a module that
  is not async.
  """

  import Ecto.Query, warn: false

  alias Kanban.Boards.Board
  alias Kanban.Organizations.SecurityPolicy
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias Kanban.WorkspacesFixtures

  @doc """
  A board in a new workspace of `organization` that joined it at `joined_at`
  (`nil` for no join time). Returns the board with both fields set.
  """
  def org_board_fixture(organization, joined_at \\ nil) do
    board =
      organization
      |> WorkspacesFixtures.org_workspace_fixture()
      |> WorkspacesFixtures.place_board_in_workspace()

    from(b in Board, where: b.id == ^board.id)
    |> Repo.update_all(set: [organization_joined_at: joined_at])

    %{board | organization_joined_at: joined_at}
  end

  @doc """
  Inserts `organization`'s security policy with the archived task retention
  `choice` (`:site`, `:forever` or `:days`) and `days`. Pass `pending:
  {choice, days}` and `effective_at:` for a waiting change.
  """
  def archived_retention_fixture(organization, choice, days \\ nil, opts \\ []) do
    {pending_choice, pending_days} = Keyword.get(opts, :pending, {nil, nil})

    Repo.insert!(%SecurityPolicy{
      organization_id: organization.id,
      archived_task_retention: choice,
      archived_task_retention_days: days,
      pending_archived_task_retention: pending_choice,
      pending_archived_task_retention_days: pending_days,
      archived_task_retention_effective_at: Keyword.get(opts, :effective_at)
    })
  end

  @doc "Sets `task`'s `archived_at` to `archived_at` (truncated to the second)."
  def archive_at!(%Task{} = task, %DateTime{} = archived_at) do
    archived_at = DateTime.truncate(archived_at, :second)

    from(t in Task, where: t.id == ^task.id)
    |> Repo.update_all(set: [archived_at: archived_at])

    %{task | archived_at: archived_at}
  end

  @doc "Makes `dependent` list `task`'s identifier in its dependencies."
  def depends_on!(%Task{} = dependent, %Task{identifier: identifier}) do
    from(t in Task, where: t.id == ^dependent.id)
    |> Repo.update_all(set: [dependencies: [identifier]])

    dependent
  end

  @doc """
  Sets the site setting `archived_task_retention_days` of
  `Kanban.Retention.PurgeWorker` for the rest of the test (`nil` unsets it).
  """
  def put_site_archived_days(days) do
    original = Application.get_env(:kanban, Kanban.Retention.PurgeWorker, [])

    Application.put_env(
      :kanban,
      Kanban.Retention.PurgeWorker,
      Keyword.put(original, :archived_task_retention_days, days)
    )

    ExUnit.Callbacks.on_exit(fn ->
      Application.put_env(:kanban, Kanban.Retention.PurgeWorker, original)
    end)
  end
end
