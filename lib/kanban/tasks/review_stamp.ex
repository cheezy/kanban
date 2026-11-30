defmodule Kanban.Tasks.ReviewStamp do
  @moduledoc """
  The `review_requested_at` a task gets each time it enters the Review
  column: when an agent completes it
  (`Kanban.Tasks.AgentWorkflow.Completion`) and when it is moved into Review
  from another column (`Kanban.Tasks.Positioning`).

  The column stores whole seconds, and an app review decision names the round
  it decides by that stamp (`Kanban.Reviews.DecisionChecks`). So a task's
  stamp only ever moves forward: a round that starts in the same second as
  the one it replaces, or earlier by the clock, is stamped one second after
  it. Otherwise a request for changes sent from a screen that still shows the
  previous round would match the new round and be applied to work its sender
  never saw.
  """

  @doc """
  The stamp for a review round starting now on a task whose previous stamp is
  `previous` (`nil` for none): `now`, truncated to the second, unless that is
  not after `previous`, in which case `previous` plus one second.
  """
  @spec next(DateTime.t() | nil, DateTime.t()) :: DateTime.t()
  def next(previous, now \\ DateTime.utc_now()) do
    now = DateTime.truncate(now, :second)

    case previous do
      %DateTime{} = previous -> later_than(previous, now)
      nil -> now
    end
  end

  defp later_than(previous, now) do
    previous = DateTime.truncate(previous, :second)

    if DateTime.compare(now, previous) == :gt,
      do: now,
      else: DateTime.add(previous, 1, :second)
  end
end
