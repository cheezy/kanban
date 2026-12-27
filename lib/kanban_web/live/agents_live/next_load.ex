defmodule KanbanWeb.AgentsLive.NextLoad do
  @moduledoc """
  The timer that makes `KanbanWeb.AgentsLive` read its data again without a change on a
  board, set after every load as a `:refresh_agents_data` message.

  - After a load that worked: for the moment the first session between tasks passes the
    Silent threshold, so a session that goes quiet leaves the page then rather than at the
    next sweep or unrelated event. With no such session there is no timer.
  - After a load that failed (D522): to try again, 2 seconds after the first failure and
    twice as long after each further one in a row, up to a minute. A random part of up to
    half as much again is added, so pages that failed together do not all come back
    together.

  Each load replaces the timer, so at most one waits, and a load that works ends the
  retries. The debounced load of a change on a board does not wait for this timer.
  """

  import Phoenix.Component, only: [assign: 3]

  alias Kanban.AgentActivity.Sessions
  alias Phoenix.LiveView.Socket

  @min_silent_delay_ms 1_000
  @first_retry_ms 2_000
  @max_retry_ms 60_000
  # The doublings after which the wait is past the longest one.
  @max_doublings 5

  @doc """
  The socket with the timer of the next load set, replacing one still waiting. It is
  chosen by `load_failures`, the loads that failed in a row, and by the `agents` shown.
  """
  @spec schedule(Socket.t()) :: Socket.t()
  def schedule(%{assigns: assigns} = socket) do
    if timer = assigns[:load_timer], do: Process.cancel_timer(timer)
    assign(socket, :load_timer, start(delay(assigns)))
  end

  @doc "The milliseconds to wait after `failures` failed loads in a row, with its random part."
  @spec retry_delay(pos_integer()) :: pos_integer()
  def retry_delay(failures) do
    wait = min(@first_retry_ms * 2 ** min(failures - 1, @max_doublings), @max_retry_ms)
    half = div(wait, 2)
    wait + :rand.uniform(half)
  end

  defp start(nil), do: nil
  defp start(delay), do: Process.send_after(self(), :refresh_agents_data, delay)

  defp delay(%{load_failures: 0, agents: agents}),
    do: silent_delay(Sessions.next_silent_at(agents))

  defp delay(%{load_failures: failures}), do: retry_delay(failures)

  defp silent_delay(nil), do: nil

  defp silent_delay(at),
    do: max(DateTime.diff(at, DateTime.utc_now(), :millisecond), @min_silent_delay_ms)
end
