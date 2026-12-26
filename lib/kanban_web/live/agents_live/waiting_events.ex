defmodule KanbanWeb.AgentsLive.WaitingEvents do
  @moduledoc """
  Gathers the `{:agent_activity, payload}` broadcasts that arrive close together on the
  agents pages (`KanbanWeb.AgentsLive` and `KanbanWeb.AgentsLive.Live`), so a page works
  itself out once for all of them. With a long history each time costs more than the
  time between two events of several busy agents, and a page that did it for every event
  fell further and further behind (D526).

  The first event to wait sets one timer, and the `:apply_events` message it sends makes
  the page apply everything that waits (`take/1`). A later event joins without moving the
  timer, so a steady stream never puts the update off, and an event that arrives alone
  shows after the same short time. While a page is busy, the events behind the message in
  its mailbox gather as well, so one that has fallen behind catches up in one update.

  No event is dropped here. The page checks which boards its viewer can see when it
  applies the events, so one of a board lost while it waited is not shown. A load that
  runs while events wait may already have read them: applying one again changes nothing.
  """

  import Phoenix.Component, only: [assign: 3]

  alias Kanban.AgentActivity.ActivityPayload
  alias Phoenix.LiveView.Socket

  # Well under the half second in which a lone event has to show.
  @gather_ms 200

  @doc "The socket with `payload` waiting, and the timer set when it is the first to."
  @spec add(Socket.t(), ActivityPayload.t()) :: Socket.t()
  def add(socket, payload) do
    waiting = waiting(socket)
    if waiting == [], do: Process.send_after(self(), :apply_events, @gather_ms)
    assign(socket, :waiting_events, [payload | waiting])
  end

  @doc "The payloads that wait, in the order they arrived, and the socket with none waiting."
  @spec take(Socket.t()) :: {[ActivityPayload.t()], Socket.t()}
  def take(socket),
    do: {socket |> waiting() |> Enum.reverse(), assign(socket, :waiting_events, [])}

  defp waiting(socket), do: socket.assigns[:waiting_events] || []
end
