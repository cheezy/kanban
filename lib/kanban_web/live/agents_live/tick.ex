defmodule KanbanWeb.AgentsLive.Tick do
  @moduledoc """
  The timer behind the agents pages (`KanbanWeb.AgentsLive` and
  `KanbanWeb.AgentsLive.Live`): a `:tick` message every 15 seconds, on which a
  page works its signal lights out again from what it has already read. An agent
  that stops reporting sends nothing, so only the passing of time can turn its
  light from Active to Quiet to Silent.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  @interval_ms 15_000

  @doc """
  The socket with the next `:tick` set, replacing one still waiting, so a page
  never has two timers. The static first render has no one to tick for: there
  `:tick_timer` is nil.
  """
  @spec schedule(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def schedule(socket) do
    if timer = socket.assigns[:tick_timer], do: Process.cancel_timer(timer)
    assign(socket, :tick_timer, if(connected?(socket), do: start()))
  end

  defp start, do: Process.send_after(self(), :tick, @interval_ms)
end
