defmodule Kanban.AgentActivity.Steps.HookRuns do
  @moduledoc """
  Pure: groups one hook's events of one claim into its runs, oldest first.

  Rules:

    * Events with the same attempt number are one run, whatever order they came
      in, and numbered runs stay in attempt order even when a client's clock
      went back between them.
    * A `started` event without a number begins a new run when the one before it
      has ended, so a retry is a run of its own.
    * An outcome without a number, as stored from a `*_result` payload, ends the
      newest run still open when it happened. It never ends a run that started
      after it. With no open run it is a run of its own, or replaces the outcome
      of an unnumbered run right before it.
  """

  @typedoc """
  One run: its earliest start, its latest end, and `order`, the time it is
  listed at. Either event may be missing, never both.
  """
  @type run :: %{
          attempt: pos_integer() | nil,
          start: map() | nil,
          terminal: map() | nil,
          order: integer()
        }

  @doc "The runs of one hook, from its events of one claim in any order."
  @spec group([map()]) :: [run()]
  def group(events) do
    events
    |> Enum.sort_by(&{unix(&1), not started?(&1)})
    |> Enum.reduce([], &add_event/2)
    |> Enum.reverse()
    |> Enum.map(&with_order/1)
    |> in_order()
  end

  # `runs` is newest first.
  defp add_event(event, runs) do
    case Enum.find_index(runs, &belongs?(event, &1, runs)) do
      nil -> [add_to(event, new_run(event)) | runs]
      index -> List.update_at(runs, index, &add_to(event, &1))
    end
  end

  defp new_run(event), do: %{attempt: Map.get(event, :attempt), start: nil, terminal: nil}

  defp belongs?(%{attempt: attempt}, run, _runs) when is_integer(attempt),
    do: run.attempt == attempt

  defp belongs?(%{state: "started"}, run, _runs), do: is_nil(run.attempt) and open?(run)

  defp belongs?(_outcome, run, runs) do
    if Enum.any?(runs, &open?/1), do: open?(run), else: run == hd(runs) and is_nil(run.attempt)
  end

  defp open?(run), do: is_nil(run.terminal)

  # Events come in time order, so the first start and the last end are kept.
  defp add_to(event, run) do
    if started?(event),
      do: %{run | start: run.start || event},
      else: %{run | terminal: event}
  end

  # A numbered run is listed no earlier than the attempt before it.
  defp in_order(runs) do
    {numbered, unnumbered} = Enum.split_with(runs, & &1.attempt)
    by_attempt = Enum.sort_by(numbered, & &1.attempt)
    {numbered, _latest} = Enum.map_reduce(by_attempt, 0, &not_before/2)

    Enum.sort_by(unnumbered ++ numbered, & &1.order)
  end

  defp with_order(run), do: Map.put(run, :order, unix(run.start || run.terminal))

  defp not_before(%{order: order} = run, earliest) do
    order = max(order, earliest)
    {%{run | order: order}, order}
  end

  defp started?(event), do: Map.get(event, :state) == "started"

  defp unix(event), do: DateTime.to_unix(event.occurred_at, :microsecond)
end
