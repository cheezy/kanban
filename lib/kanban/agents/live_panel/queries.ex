defmodule Kanban.Agents.LivePanel.Queries do
  @moduledoc """
  The reads of `Kanban.Agents.LivePanel` that the roster's projected tasks do
  not cover. Each is one board-scoped query for all the ids given, so a task
  or a goal the viewer cannot see, or one deleted since the roster was read,
  is simply absent.

  Both require a scope with a user. `Kanban.Queries.BoardScope` applies no
  filter without one, so they match only `%Scope{user: %User{}}`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Queries.BoardScope
  alias Kanban.Repo
  alias Kanban.Tasks.Task

  @type detail :: %{
          board_id: integer(),
          complexity: atom() | nil,
          workflow_steps: [map()] | nil,
          key_file_count: non_neg_integer()
        }

  @type goal :: %{
          id: integer(),
          board_id: integer(),
          identifier: String.t(),
          title: String.t()
        }

  @doc """
  What a card shows of each task beyond the roster's fields, by task id. The
  key files are counted in the database, so their notes are never read.
  """
  @spec details(Scope.t(), [integer()]) :: %{integer() => detail()}
  def details(%Scope{user: %User{}}, []), do: %{}

  def details(%Scope{user: %User{}} = scope, task_ids) when is_list(task_ids) do
    scope
    |> visible(task_ids)
    |> where([t], t.type != ^:goal)
    |> select(
      [t, column: c],
      {t.id,
       %{
         board_id: c.board_id,
         complexity: t.complexity,
         workflow_steps: t.workflow_steps,
         key_file_count:
           fragment(
             "CASE WHEN jsonb_typeof(?) = 'array' THEN jsonb_array_length(?) ELSE 0 END",
             t.key_files,
             t.key_files
           )
       }}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "The goals among `goal_ids` the viewer can see, by goal id."
  @spec goals(Scope.t(), [integer()]) :: %{integer() => goal()}
  def goals(%Scope{user: %User{}}, []), do: %{}

  def goals(%Scope{user: %User{}} = scope, goal_ids) when is_list(goal_ids) do
    scope
    |> visible(goal_ids)
    |> where([t], t.type == ^:goal)
    |> select(
      [t, column: c],
      {t.id, %{id: t.id, board_id: c.board_id, identifier: t.identifier, title: t.title}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp visible(scope, ids) do
    Task
    |> join(:inner, [t], c in assoc(t, :column), as: :column)
    |> BoardScope.apply_board_scope(scope)
    |> where([t], t.id in ^ids)
  end
end
