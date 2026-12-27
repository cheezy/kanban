defmodule Kanban.Agents.NameChanges do
  @moduledoc """
  Tells the open agent pages and the apps' agent lists that something they show beside
  an agent's tasks changed: the name of an agent's owner or of the person who completed a
  task, a goal's delivery target or a board's name (D540, D545). None of these is a
  change to a task, so no task broadcast (`Kanban.Tasks.Broadcaster`) reports it.

  Each is sent as `{Kanban.Agents, event, board_id}` on the `"agents:ID"` topic of each
  board it can show on:

    * `:owner_renamed`: for `/agents`, an agent's own page and the apps' channel. Also
      sent when the person's account is deleted, as then nothing names them any more.
    * `:target_changed`: for the two pages. The apps' channel sends no target; the apps
      read theirs separately.
    * `:board_renamed`: for `/agents`, whose board menu names every board.

  The message carries no name. It is only a wake-up: a listener reads again what its
  viewer may see. Call each function after the change has been saved, except
  `owner_leaving/1`, which is called before the delete. Those that take a result return
  it unchanged, and send nothing for a change that did not save or that changed nothing
  shown.
  """

  import Ecto.Query, warn: false

  alias Ecto.Changeset
  alias Kanban.Accounts.User
  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.AgentSession
  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task
  alias Kanban.Telemetry.AfterCommit

  @doc """
  Reports a user's new name on each board where they or an agent of theirs can be shown:
  one with a task an agent made for them, that they or their agent completed or that is
  assigned to them, with a session of theirs, or with a goal whose after-goal step an
  agent of theirs reported. A user without a name is shown by their
  email (`Kanban.Agents.owner_label/1`), so for them a new email is reported too.
  """
  @spec owner_renamed(result, Changeset.t()) :: result when result: term()
  def owner_renamed({:ok, %User{} = user} = result, %Changeset{changes: changes}) do
    if relabelled?(user, changes), do: user |> board_ids() |> announce(:owner_renamed)
    result
  end

  def owner_renamed(result, _changeset), do: result

  @doc """
  Reports that a user's account is being deleted, on the same boards. Call it before the
  row is deleted, while the tasks still name the user, and inside
  `Kanban.Telemetry.AfterCommit.after_commit/1`, which sends it once the row is gone.
  """
  @spec owner_leaving(User.t()) :: :ok
  def owner_leaving(%User{} = user), do: user |> board_ids() |> announce(:owner_renamed)

  defp relabelled?(_user, %{name: _}), do: true
  defp relabelled?(%{name: name}, %{email: _}), do: name in [nil, ""]
  defp relabelled?(_user, _changes), do: false

  defp board_ids(%User{id: id}) do
    tasks =
      Task
      |> join(:inner, [t], c in assoc(t, :column))
      |> where(
        [t],
        t.assigned_to_id == ^id or t.completed_by_id == ^id or
          (t.created_by_id == ^id and not is_nil(t.created_by_agent))
      )
      |> select([_t, c], c.board_id)

    sessions = from(s in AgentSession, where: s.owner_id == ^id, select: s.board_id)

    reports =
      from(e in ActivityEvent,
        where: e.owner_id == ^id and e.step == "after_goal",
        select: e.board_id
      )

    tasks |> union(^sessions) |> union(^reports) |> Repo.all()
  end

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
