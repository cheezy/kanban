defmodule KanbanWeb.AgentsLive.CommentActions do
  @moduledoc """
  The Comment on task dialog of the live agent panel, for both pages that show
  it: `KanbanWeb.AgentsLive` and `KanbanWeb.AgentsLive.Live`.

  The dialog's thread is `KanbanWeb.TaskLive.CommentThreadComponent`, which
  writes through `Kanban.Tasks`. The dialog opens only for a card of the panel
  on a board the viewer may comment on (`Kanban.Tasks.CommentPolicy`, asked
  each time), is read again on a broadcast only while that still holds, and
  closes when it stops holding. The thread itself also shows nothing to a
  viewer who is no longer on the board and asks the page to close it, since any
  re-render reads it again.

  `open_comment` leaves a dialog that is already open as it is, and
  `discard_comment` closes one only while it asks, so neither drops unsaved text
  unasked.

  The `:comment` assign, apart from the panel so that it outlives a released or
  archived card, is `nil` or the open task. A comment saved from the dialog
  emits `[:kanban, :agents_live, :action_taken]`.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2]
  import Phoenix.LiveView, only: [put_flash: 3]

  alias Kanban.Agents.LivePanel
  alias Kanban.Tasks.CommentPolicy
  alias KanbanWeb.AgentsLive.ActionMessage
  alias KanbanWeb.TaskLive.CommentThreadComponent

  @message_sources [CommentThreadComponent, Kanban.Tasks.Comments, Kanban.Attachments]

  @doc "The first element of every message `handle_info/2` takes."
  def message_sources, do: @message_sources

  @doc """
  Handles `open_comment`, `keep_comment` and `discard_comment`. `:panel_key`
  names the assign that holds the panel, which `open_comment` reads.
  """
  def handle_event("open_comment", _params, %{assigns: %{comment: %{}}} = socket, _opts),
    do: {:noreply, socket}

  def handle_event("open_comment", params, socket, opts) do
    panel = socket.assigns[Keyword.fetch!(opts, :panel_key)]

    case dialog(panel, params["id"], socket.assigns.current_scope) do
      nil -> {:noreply, socket}
      comment -> {:noreply, assign(socket, comment: comment)}
    end
  end

  def handle_event("keep_comment", _params, socket, _opts),
    do: {:noreply, confirming(socket, false)}

  def handle_event("discard_comment", _params, socket, _opts) do
    case socket.assigns.comment do
      %{confirming?: true} -> {:noreply, socket |> ActionMessage.clear() |> assign(comment: nil)}
      _not_asked -> {:noreply, socket}
    end
  end

  @doc """
  Handles the thread's messages and the comment and attachment broadcasts. The thread
  says `{:answered, at}` before the messages of an action, which can be two: a comment is
  saved and one of its files is not.
  """
  def handle_info({CommentThreadComponent, {{:answered, at}, _task_id}}, socket),
    do: {:noreply, ActionMessage.clear(socket, at)}

  def handle_info({CommentThreadComponent, {:flash, kind, message}}, socket),
    do: {:noreply, put_flash(socket, kind, message)}

  # Fixed values only: no name, title or id (design section 20).
  def handle_info({CommentThreadComponent, {:comment_created, _task_id}}, socket) do
    Kanban.Telemetry.emit([:kanban, :agents_live, :action_taken], %{count: 1}, %{
      action: :comment,
      result: :ok
    })

    {:noreply, confirming(socket, false)}
  end

  def handle_info({CommentThreadComponent, {:drafts_saved, _task_id}}, socket),
    do: {:noreply, confirming(socket, false)}

  def handle_info({CommentThreadComponent, {:close_requested, thread_id, unsaved?}}, socket) do
    {:noreply, close_requested(socket, thread_id, unsaved?)}
  end

  # The thread found the viewer no longer on the board, whether or not the page
  # has heard of the access change.
  def handle_info({CommentThreadComponent, {:access_lost, task_id}}, socket) do
    case socket.assigns.comment do
      %{task_id: ^task_id} -> {:noreply, assign(socket, comment: nil)}
      _closed_or_other_task -> {:noreply, socket}
    end
  end

  def handle_info({_source, _changed, %{task_id: task_id} = payload}, socket) do
    case socket.assigns.comment do
      %{task_id: ^task_id} = comment ->
        if readable?(socket, comment), do: CommentThreadComponent.refresh(payload)
        {:noreply, socket}

      _closed_or_other_task ->
        {:noreply, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  @doc """
  After an access change: closes the dialog of a board the viewer lost, and
  otherwise reads the thread again, since what they may do on it can differ.
  """
  def sync(%{assigns: %{comment: nil}} = socket), do: socket

  def sync(%{assigns: %{comment: comment}} = socket) do
    if readable?(socket, comment) do
      CommentThreadComponent.refresh(comment.task_id)
      socket
    else
      assign(socket, comment: nil)
    end
  end

  defp readable?(socket, comment),
    do: CommentPolicy.can_comment?(socket.assigns.current_scope, comment.board_id)

  # The id is client-supplied: only a card the panel shows can be opened.
  defp dialog(%{cards: cards}, raw_id, scope) do
    with {:ok, id} <- LivePanel.parse_task_id(raw_id),
         %{task: task} <- Enum.find(cards, &(&1.task.id == id)),
         true <- CommentPolicy.can_comment?(scope, task.board_id) do
      dialog_for(task)
    else
      _missing -> nil
    end
  end

  defp dialog(_no_panel, _raw_id, _scope), do: nil

  defp dialog_for(task) do
    %{
      task_id: task.id,
      board_id: task.board_id,
      identifier: task.identifier,
      title: task.title,
      opening: System.unique_integer([:positive]),
      confirming?: false
    }
  end

  # A request from a dialog that has since closed or been replaced is ignored.
  defp close_requested(%{assigns: %{comment: %{} = comment}} = socket, thread_id, unsaved?) do
    cond do
      thread_id != CommentThreadComponent.dom_id(:agent_panel, comment.task_id) -> socket
      unsaved? -> confirming(socket, true)
      true -> assign(socket, comment: nil)
    end
  end

  defp close_requested(socket, _thread_id, _unsaved?), do: socket

  defp confirming(%{assigns: %{comment: %{} = comment}} = socket, confirming?),
    do: assign(socket, comment: %{comment | confirming?: confirming?})

  defp confirming(socket, _confirming?), do: socket
end
