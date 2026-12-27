defmodule KanbanWeb.AgentsLive.ReleaseActions do
  @moduledoc """
  The Release task events of the live agent panel, for both pages that show it:
  `KanbanWeb.AgentsLive` and `KanbanWeb.AgentsLive.Live`.

  `open_release` opens the confirmation, `cancel_release` closes it and
  `release_task` releases through `Kanban.Tasks.release_task_as_owner/3`,
  which authorizes every call: neither the button nor the open dialog is
  trusted. The dialog names one agent, so it passes the claim it was opened
  for, its time and its assignee, and a task claimed again or given to someone
  else since is refused. `sync/2` closes the dialog when the viewer stops owning
  the board. Each `release_task` emits `[:kanban, :agents_live, :action_taken]`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2, assign: 3]

  alias Kanban.Agents.LivePanel
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias KanbanWeb.AgentsLive.ActionMessage

  @doc "The ids of the boards in `boards` (as `Kanban.Boards.list_boards/1` returns them) the viewer owns."
  def owner_board_ids(boards),
    do: for(%{user_access: :owner, id: id} <- boards, into: MapSet.new(), do: id)

  @doc """
  Handles one of the three events. `:panel_key` names the assign that holds the
  panel, `:reload` reads the page again, taking and returning the socket, and
  `:owner_board_ids` holds the boards the viewer owns, without which
  `open_release` opens nothing.
  """
  def handle_event("open_release", params, socket, opts) do
    panel = socket.assigns[Keyword.fetch!(opts, :panel_key)]
    owned = Keyword.fetch!(opts, :owner_board_ids)

    case confirmation(panel, params["id"], owned) do
      nil -> {:noreply, socket}
      release -> {:noreply, assign(socket, release: release)}
    end
  end

  def handle_event("cancel_release", _params, socket, _opts),
    do: {:noreply, assign(socket, release: nil)}

  def handle_event("release_task", params, socket, opts) do
    parsed = LivePanel.parse_task_id(params["id"])
    result = release(socket.assigns, parsed)
    emit(result)

    {:noreply, show_result(socket, parsed, result, opts)}
  end

  @doc "After an access change: closes the dialog of a board the viewer no longer owns."
  def sync(%{assigns: %{release: %{board_id: board_id}}} = socket, owner_board_ids) do
    if MapSet.member?(owner_board_ids, board_id),
      do: socket,
      else: assign(socket, release: nil)
  end

  def sync(socket, _owner_board_ids), do: socket

  defp show_result(socket, parsed, result, opts) do
    reload = Keyword.fetch!(opts, :reload)

    socket
    |> assign(release: nil)
    |> flash(result)
    |> remove_card(parsed, result, Keyword.fetch!(opts, :panel_key))
    |> reload.()
  end

  # What the dialog shows, for a card of the panel on a board the viewer owns.
  defp confirmation(%{header: header, cards: cards}, raw_id, owner_board_ids) do
    with {:ok, id} <- LivePanel.parse_task_id(raw_id),
         %{task: task} <- Enum.find(cards, &(&1.task.id == id)),
         true <- MapSet.member?(owner_board_ids, task.board_id) do
      dialog_for(task, header.name)
    else
      _missing -> nil
    end
  end

  defp confirmation(_no_panel, _raw_id, _owner_board_ids), do: nil

  defp dialog_for(task, agent_name) do
    %{
      task_id: task.id,
      board_id: task.board_id,
      identifier: task.identifier,
      title: task.title,
      agent_name: agent_name,
      claim: Map.take(task, [:claimed_at, :assigned_to_id]),
      opening: [:positive] |> System.unique_integer()
    }
  end

  defp release(assigns, {:ok, id}) do
    Tasks.release_task_as_owner(
      assigns.current_scope,
      %Task{id: id},
      confirmed_claim(assigns.release, id)
    )
  end

  defp release(_assigns, :error), do: {:error, :not_authorized}

  # The claim comes from the dialog the server holds, never from the client.
  defp confirmed_claim(%{task_id: id, claim: claim}, id), do: claim
  defp confirmed_claim(_no_dialog, _id), do: nil

  # Fixed values only: no name, title or id (design section 20).
  defp emit(result) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :action_taken], %{count: 1}, %{
      action: :release,
      result: outcome(result)
    })
  end

  defp outcome({:ok, _task}), do: :ok
  defp outcome({:error, _reason}), do: :refused

  defp flash(socket, {:ok, task}) do
    ActionMessage.put(
      socket,
      :info,
      gettext("Task %{identifier} was released.", identifier: task.identifier)
    )
  end

  defp flash(socket, {:error, reason}), do: ActionMessage.put(socket, :error, refusal(reason))

  # `Kanban.Tasks` gives one answer for a deleted task and for a viewer who does
  # not own the board, so that neither learns which it is: the text names both.
  defp refusal(:not_authorized),
    do:
      gettext(
        "The task was not released. It may have been deleted, or you are not an owner of its board."
      )

  # An agent may still hold it, in Review or on an archived task.
  defp refusal(:not_claimed),
    do: gettext("The task was not released. It may have been moved, finished or archived.")

  defp refusal(:claim_changed),
    do:
      gettext(
        "The task was claimed again or its assignee was changed in the meantime, so it was not released."
      )

  defp refusal(_reason), do: gettext("The task could not be released.")

  # Before the reload, which keeps this panel only if the agent has left the
  # roster and otherwise builds a card the agent still holds again. A refusal
  # because the claim is over takes the card too, or it would stay on a page
  # whose agent has no other work.
  defp remove_card(socket, {:ok, id}, result, panel_key) do
    if claim_over?(result),
      do: release_card(socket, socket.assigns[panel_key], id, panel_key),
      else: socket
  end

  defp remove_card(socket, :error, _result, _panel_key), do: socket

  defp claim_over?({:ok, _task}), do: true
  defp claim_over?({:error, reason}), do: reason in [:not_claimed, :claim_changed]

  defp release_card(socket, nil, _id, _panel_key), do: socket

  defp release_card(socket, panel, id, panel_key),
    do: assign(socket, panel_key, LivePanel.release(panel, id))
end
