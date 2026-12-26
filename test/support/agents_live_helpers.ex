defmodule KanbanWeb.AgentsLiveHelpers do
  @moduledoc """
  Test helpers for the agents pages, `/agents` and `/agents/live/:agent_key`.
  """

  import Phoenix.LiveViewTest, only: [render: 1]

  @doc """
  Applies the step events that wait on `view` and returns its HTML.

  The page gathers the events that arrive close together and applies them when its timer
  sends `:apply_events` (`KanbanWeb.AgentsLive.WaitingEvents`). This sends that message
  now, behind every event already sent to the page, so a test reads what the page shows
  after the update without waiting for the timer. That the timer itself runs is tested in
  `KanbanWeb.AgentsLive.ActivityTest`.
  """
  def show_events(view) do
    send(view.pid, :apply_events)
    render(view)
  end

  @doc """
  How often each of `functions`, as `{module, name, arity}`, is called in any process
  while `fun` runs: `{the result of fun, %{function => calls}}`. Not for an async test, as
  another test's calls would count too.
  """
  def count_calls(functions, fun) do
    for {module, _name, _arity} = function <- functions do
      Code.ensure_loaded!(module)
      1 = :erlang.trace_pattern(function, true, [:local, :call_count])
    end

    try do
      result = fun.()

      calls =
        Map.new(functions, fn function ->
          {:call_count, count} = :erlang.trace_info(function, :call_count)
          {function, count}
        end)

      {result, calls}
    after
      for function <- functions,
          do: :erlang.trace_pattern(function, false, [:local, :call_count])
    end
  end
end
