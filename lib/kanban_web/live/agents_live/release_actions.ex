defmodule KanbanWeb.AgentsLive.ReleaseActions do
  @moduledoc """
  The Release task events of the live agent panel, for both pages that show it:
  `KanbanWeb.AgentsLive` and `KanbanWeb.AgentsLive.Live`.

  `open_release` opens the confirmation, `cancel_release` closes it and
  `release_task` releases through `Kanban.Tasks.release_task_as_owner/2`,
  which authorizes every call: neither the button nor the open dialog is
  trusted. Each `release_task` emits
  `[:kanban, :agents_live, :action_taken]`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2, assign: 3]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Kanban.Agents.LivePanel
  alias Kanban.Tasks
  alias Kanban.Tasks.Task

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
    result = release(socket.assigns.current_scope, params["id"])
    emit(result)

    {:noreply, show_result(socket, result, opts)}
  end

  defp show_result(socket, result, opts) do
    reload = Keyword.fetch!(opts, :reload)

    socket
    |> assign(release: nil)
    |> flash(result)
    |> remove_card(result, Keyword.fetch!(opts, :panel_key))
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
      identifier: task.identifier,
      title: task.title,
      agent_name: agent_name,
      opening: [:positive] |> System.unique_integer()
    }
  end

  defp release(scope, raw_id) do
    case LivePanel.parse_task_id(raw_id) do
      {:ok, id} -> Tasks.release_task_as_owner(scope, %Task{id: id})
      :error -> {:error, :not_authorized}
    end
  end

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
    put_flash(
      socket,
      :info,
      gettext("Task %{identifier} was released.", identifier: task.identifier)
    )
  end

  defp flash(socket, {:error, reason}), do: put_flash(socket, :error, refusal(reason))

  defp refusal(:not_authorized), do: gettext("Only a board owner can release this task.")
  defp refusal(:not_claimed), do: gettext("The task is no longer held, so it was not released.")
  defp refusal(_reason), do: gettext("The task could not be released.")

  # Before the reload, which keeps this panel only if the agent has left the
  # roster.
  defp remove_card(socket, {:ok, task}, panel_key) do
    case socket.assigns[panel_key] do
      nil -> socket
      panel -> assign(socket, panel_key, LivePanel.release(panel, task.id))
    end
  end

  defp remove_card(socket, _refused, _panel_key), do: socket
end
