defmodule Kanban.AgentActivity.ClaimLimits do
  @moduledoc """
  What one claim can cause at most: how many of its events are stored, and how
  many alerts a follower gets for one of its hooks.

  Both are counted from the claim's stored rows, never from the attempt number or
  the time the agent sends. A row belongs to the claim when the server stored it
  after the claim was made, so a new claim starts from zero. A report past a limit
  is answered as any other and still keeps the claim alive.
  """

  import Ecto.Query, only: [from: 2, where: 3]

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.AgentActivity.EventRows
  alias Kanban.Repo
  alias Kanban.Tasks.TaskClaim

  # A claim that runs all day with every hook retried many times stores a few
  # hundred events. One token may send 2,400 a minute (120 reports of 20), so
  # without a limit one looping agent fills the table and every page that reads it.
  @max_stored_events 2_000

  # An alert can be an email. After five failures of one hook a follower knows the
  # agent is stuck on it, and the agent chooses the attempt number that tells one
  # failure from the next.
  @max_hook_alerts 5

  @doc "The most events stored for one claim."
  @spec max_stored_events() :: pos_integer()
  def max_stored_events, do: @max_stored_events

  @doc "The most alerts a follower gets for one hook of one claim."
  @spec max_hook_alerts() :: pos_integer()
  def max_hook_alerts, do: @max_hook_alerts

  @doc """
  The first of `rows` that still fit under the claim's event limit, in order.
  Call it in the transaction that inserts them, once it holds the task's row lock,
  so that two reports cannot both take the last place.
  """
  @spec fitting([map()], integer()) :: [map()]
  def fitting([], _claim_id), do: []
  def fitting(rows, claim_id), do: Enum.take(rows, max(@max_stored_events - stored(claim_id), 0))

  @doc """
  Whether the claim has reached its event limit. Never for a task that was never
  claimed. Call it under the task's row lock, as `fitting/2`.
  """
  @spec full?(integer() | nil) :: boolean()
  def full?(nil), do: false
  def full?(claim_id), do: stored(claim_id) >= @max_stored_events

  @doc """
  Whether the failed hook outcome `event` is within the alert limit of its hook and
  claim: at most the limit's number of different attempts of that hook have failed
  up to and including it. No attempt counts as the first.

  Events are stored under the task's row lock, so of two reports sent at once each
  gets the same answer whichever asks first. An outcome that is no stored event has
  no id, and is within the limit.
  """
  @spec alert?(integer(), map()) :: boolean()
  def alert?(claim_id, %{id: id, step: step}) when is_integer(id) do
    attempts =
      from(e in claim_events(claim_id),
        where: e.step == ^step and e.state == "failed" and e.id <= ^id,
        select: count(coalesce(e.attempt, 1), :distinct)
      )
      |> Repo.one()

    attempts <= @max_hook_alerts
  end

  def alert?(_claim_id, _outcome), do: true

  defp stored(claim_id), do: claim_id |> claim_events() |> Repo.aggregate(:count)

  # `inserted_at` is the server's own time and decides. `occurred_at` may come from
  # the agent but is never further from it than the allowed clock skew, so that bound
  # leaves no row out and lets the index on the task and `occurred_at` serve the read.
  defp claim_events(claim_id) do
    from(e in ActivityEvent,
      join: c in TaskClaim,
      on: c.task_id == e.task_id and e.inserted_at >= c.claimed_at,
      where: c.id == ^claim_id
    )
    |> where(
      [e, c],
      e.occurred_at >=
        datetime_add(c.claimed_at, ^(-EventRows.max_clock_skew_seconds()), "second")
    )
  end
end
