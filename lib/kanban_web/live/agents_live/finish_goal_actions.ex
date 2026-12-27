defmodule KanbanWeb.AgentsLive.FinishGoalActions do
  @moduledoc """
  The *Mark as finished* events of a goal's tile on `KanbanWeb.AgentsLive` (W3370).

  `open_finish_goal` opens the confirmation
  (`KanbanWeb.AgentsLive.Components.FinishGoalDialog`), `cancel_finish_goal` closes it
  and `finish_goal` closes the goal through `Kanban.Tasks.finish_failed_goal/3`,
  which checks the viewer's rights and the goal's state every time: neither the
  button, the open dialog nor the id from the browser is trusted. The dialog asks the
  person to check the goal's work first, so it passes the attempt and the last task it
  was opened for, and a goal that has had another since is refused. So is a
  `finish_goal` with no open dialog, or for another goal than the dialog's: nobody
  was asked. `sync/1` closes the dialog when the viewer may no longer change the board.
  Each `finish_goal` emits `[:kanban, :agents_live, :action_taken]`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]

  alias Kanban.Agents.LivePanel
  alias Kanban.Tasks
  alias KanbanWeb.AgentsLive.ActionMessage

  @doc """
  The ids of the boards in `boards` (as `Kanban.Boards.list_boards/1` returns them)
  the viewer may change.
  """
  def writable_board_ids(boards) do
    for %{user_access: access, id: id} <- boards,
        access in [:owner, :modify],
        into: MapSet.new(),
        do: id
  end

  @doc """
  Handles one of the three events. `reload` reads the page again, taking and
  returning the socket.
  """
  def handle_event("open_finish_goal", params, socket, _reload) do
    case confirmation(socket.assigns, LivePanel.parse_task_id(params["id"])) do
      nil -> {:noreply, socket}
      finishing -> {:noreply, assign(socket, finishing: finishing)}
    end
  end

  def handle_event("cancel_finish_goal", _params, socket, _reload),
    do: {:noreply, assign(socket, finishing: nil)}

  def handle_event("finish_goal", params, socket, reload) do
    result = finish(socket.assigns, LivePanel.parse_task_id(params["id"]))
    emit(result)

    {:noreply, socket |> assign(finishing: nil) |> flash(result) |> reload.()}
  end

  @doc """
  After an access change, with the viewer's `boards` read again: closes the dialog of
  a board the viewer may no longer change.
  """
  def sync(%{assigns: %{finishing: %{board_id: board_id}, boards: boards}} = socket),
    do: if(writable?(boards, board_id), do: socket, else: assign(socket, finishing: nil))

  def sync(socket), do: socket

  defp writable?(boards, board_id), do: board_id in writable_board_ids(boards)

  # What the dialog shows, for a goal with a tile on a board the viewer may change.
  defp confirmation(%{failed_goals: goals, boards: boards}, {:ok, id}) do
    with %{board_id: board_id} = goal <- Enum.find(goals, &(&1.id == id)),
         true <- writable?(boards, board_id) do
      goal
      |> Map.take([:id, :board_id, :identifier, :title, :attempts, :last_task_id])
      |> Map.put(:opening, System.unique_integer([:positive]))
    else
      _missing -> nil
    end
  end

  defp confirmation(_assigns, :error), do: nil

  # What the person saw comes from the dialog the server holds, never from the client.
  defp finish(%{finishing: %{id: id} = goal} = assigns, {:ok, id}) do
    shown = Map.take(goal, [:attempts, :last_task_id])
    Tasks.finish_failed_goal(assigns.current_scope, id, shown)
  end

  defp finish(_no_dialog_for_it, _parsed), do: {:error, :not_found}

  # Fixed values only: no title or id.
  defp emit(result) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :action_taken], %{count: 1}, %{
      action: :finish_goal,
      result: outcome(result)
    })
  end

  defp outcome({:ok, _goal}), do: :ok
  defp outcome({:error, _reason}), do: :refused

  defp flash(socket, {:ok, goal}) do
    ActionMessage.put(
      socket,
      :info,
      gettext("Goal %{identifier} was marked as finished.", identifier: goal.identifier)
    )
  end

  defp flash(socket, {:error, reason}), do: ActionMessage.put(socket, :error, refusal(reason))

  # One text for both, so it does not say whether a goal exists.
  defp refusal(reason) when reason in [:not_found, :not_authorized],
    do: gettext("This goal is gone, or you may not change its board.")

  defp refusal(:not_failed),
    do: gettext("The goal no longer waits on a failed after-goal step, so nothing was changed.")

  defp refusal(:open_work),
    do: gettext("The goal has unfinished tasks, so it was not marked as finished.")

  defp refusal(:goal_changed),
    do:
      gettext(
        "The goal's after-goal step was reported again or another of its tasks was finished in the meantime, so it was not marked as finished."
      )

  defp refusal(_reason), do: gettext("The goal could not be marked as finished.")
end
