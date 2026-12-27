defmodule Kanban.Agents.NameChanges do
  @moduledoc """
  Tells the open agent pages and the apps' agent lists that something they show beside
  an agent's tasks changed: the name of an agent's owner, a goal's delivery target or a
  board's name (D540). None of these is a change to a task, so no task broadcast
  (`Kanban.Tasks.Broadcaster`) reports it.

  Each is sent as `{Kanban.Agents, event, board_id}` on the `"agents:ID"` topic of each
  board it can show on:

    * `:owner_renamed`: for `/agents`, an agent's own page and the apps' channel.
    * `:target_changed`: for the two pages. The apps' channel sends no target; the apps
      read theirs separately.
    * `:board_renamed`: for `/agents`, whose board menu names every board.

  The message carries no name. It is only a wake-up: a listener reads again what its
  viewer may see. Call each function after the change has been saved. Those that take a
  result return it unchanged, and send nothing for a change that did not save or that
  changed nothing shown.
  """

  import Ecto.Query, warn: false

  alias Ecto.Changeset
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @doc """
  Reports a user's new name on each board where an agent of theirs can be shown: one with
  a task an agent made or completed for them or that is assigned to them, or with a
  session of theirs.
  """
  @spec owner_renamed(result, Changeset.t()) :: result when result: term()
  def owner_renamed({:ok, %User{id: id}} = result, %Changeset{changes: %{name: _}}) do
    tasks =
      Task
      |> join(:inner, [t], c in assoc(t, :column))
      |> where(
        [t],
        t.assigned_to_id == ^id or
          (t.created_by_id == ^id and not is_nil(t.created_by_agent)) or
          (t.completed_by_id == ^id and not is_nil(t.completed_by_agent))
      )
      |> select([_t, c], c.board_id)

    sessions = from(s in AgentSession, where: s.owner_id == ^id, select: s.board_id)

    tasks |> union(^sessions) |> Repo.all() |> announce(:owner_renamed)
    result
  end

  def owner_renamed(result, _changeset), do: result

  @doc "Reports a new name or date of a target on the boards of its goals."
  @spec target_updated(result, Changeset.t()) :: result when result: term()
  def target_updated({:ok, %DeliveryTarget{} = target} = result, %Changeset{changes: changes}) do
    if Enum.any?([:name, :target_date, :archived_at], &is_map_key(changes, &1)) do
      Task
      |> join(:inner, [t], c in assoc(t, :column))
      |> where([t], t.target_id == ^target.id)
      |> distinct(true)
      |> select([_t, c], c.board_id)
      |> Repo.all()
      |> announce(:target_changed)
    end

    result
  end

  def target_updated(result, _changeset), do: result

  @doc "Reports that a goal of the board with `board_id` was given another target, or none."
  @spec goal_retargeted(integer()) :: :ok
  def goal_retargeted(board_id), do: announce([board_id], :target_changed)

  @doc "Reports a board's new name."
  @spec board_renamed(result, Changeset.t()) :: result when result: term()
  def board_renamed({:ok, %Board{id: id}} = result, %Changeset{changes: %{name: _}}) do
    announce([id], :board_renamed)
    result
  end

  def board_renamed(result, _changeset), do: result

  defp announce(board_ids, event) do
    AfterCommit.defer(fn ->
      for id <- board_ids,
          do: Phoenix.PubSub.broadcast(Kanban.PubSub, "agents:#{id}", {Kanban.Agents, event, id})

      :ok
    end)
  end
end
