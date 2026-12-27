defmodule KanbanWeb.AgentsLive.Tick do
  @moduledoc """
  The timer behind the agents pages (`KanbanWeb.AgentsLive` and
  `KanbanWeb.AgentsLive.Live`): a `:tick` message every 15 seconds, on which a
  page works its signal lights out again from what it has already read. An agent
  that stops reporting sends nothing, so only the passing of time can turn its
  light from Active to Quiet to Silent.

  Nor does a heartbeat reach a page, so `with_signals/3` first reads the last signals
  that `Kanban.Agents.LatestSignals` finds due, looking one tick of these 15 seconds
  ahead: of an agent about to look Quiet or Silent, waiting for its user or without a
  light yet, and of a session between tasks about to go Silent.
  """

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1]

  alias Kanban.Agents.LatestSignals
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.DataLoader
  alias Phoenix.LiveView.Socket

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

  @doc """
  What `fun` makes of the socket with the latest signals that are due in `sets`, the sets
  the page holds. When they, or what `fun` reads,
  cannot be read, the page keeps what it shows, and the next tick tries again: a light
  that turned without the read could be a false alarm.
  """
  @spec with_signals(
          Socket.t(),
          [LiveRoster.sets()],
          (Socket.t(), LiveRoster.signals() -> Socket.t())
        ) :: Socket.t()
  def with_signals(%{assigns: %{current_scope: scope}} = socket, sets, fun) do
    fun.(socket, LatestSignals.read(scope, sets))
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] ->
      DataLoader.log_failure(error)
      socket
  end

  defp start, do: Process.send_after(self(), :tick, @interval_ms)
end
