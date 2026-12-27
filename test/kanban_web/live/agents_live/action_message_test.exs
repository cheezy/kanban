defmodule KanbanWeb.AgentsLive.ActionMessageTest do
  @moduledoc """
  The order of the messages of two actions, when the first says only later that it ended
  (D542). The page tests of each action cover the rest.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentsLive.ActionMessage
  alias KanbanWeb.AgentsLive.CommentActions
  alias KanbanWeb.TaskLive.CommentThreadComponent
  alias Phoenix.LiveView.Socket

  defp socket,
    do: %Socket{assigns: %{__changed__: %{}, flash: %{}, load_failures: 0, failure_shown?: false}}

  defp answered(socket, at) do
    {:noreply, socket} =
      CommentActions.handle_info({CommentThreadComponent, {{:answered, at}, 1}}, socket)

    socket
  end

  test "an action that ended first leaves the message of a later one" do
    at = ActionMessage.now()
    socket = socket() |> ActionMessage.put(:error, "Not released") |> answered(at)

    assert socket.assigns.flash == %{"error" => "Not released"}
  end

  test "an action that ended later takes the earlier message away" do
    socket = ActionMessage.put(socket(), :error, "Not released")

    assert answered(socket, ActionMessage.now()).assigns.flash == %{}
  end

  test "an action that ends on a page with no message changes nothing" do
    assert answered(socket(), ActionMessage.now()).assigns.flash == %{}
  end
end
