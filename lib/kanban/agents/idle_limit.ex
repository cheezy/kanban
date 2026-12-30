defmodule Kanban.Agents.IdleLimit do
  @moduledoc """
  How long an idle agent counts as current (W3358, W3365), called through
  `Kanban.Agents`: `idle_hours/0`, `idle_until/1` and `fold_idle/2`.

  The web `/agents` page folds an idle agent once its hours have run out. The
  apps get every agent with the time its hours run out and fold it themselves
  (`GET /api/me/agents`), so a roster they saved stays right offline.

  An agent is idle here as `Kanban.Agents.Metrics.idle?/1` says. This is not
  `Kanban.Agents.Idle`, which finds the idle agents of one board.
  """

  alias Kanban.Agents
  alias Kanban.Agents.Agent
  alias Kanban.Agents.Metrics

  @default_idle_hours 24

  # What an idle agent whose last activity is not known gets: a time long past,
  # so it is folded.
  @never_active ~U[1970-01-01 00:00:00Z]

  @doc false
  @spec idle_hours() :: pos_integer()
  def idle_hours do
    case Application.get_env(:kanban, Agents, [])[:idle_hours] do
      hours when is_integer(hours) and hours > 0 -> hours
      _missing_or_bad -> @default_idle_hours
    end
  end

  @doc false
  @spec idle_until(Agent.t()) :: DateTime.t() | nil
  def idle_until(agent) do
    if Metrics.idle?(agent), do: runs_out(agent.last_active_at)
  end

  defp runs_out(nil), do: @never_active

  defp runs_out(at),
    do: at |> DateTime.from_naive!("Etc/UTC") |> DateTime.add(idle_hours(), :hour)

  @doc false
  @spec fold_idle([Agent.t()], DateTime.t()) :: {[Agent.t()], [Agent.t()]}
  def fold_idle(agents, now) do
    now = DateTime.truncate(now, :second)
    Enum.split_with(agents, &shown?(idle_until(&1), now))
  end

  # Both times are cut to their second, so an agent leaves on a whole second.
  # `DateTime.diff/3` rounds the difference instead, and would keep some longer.
  defp shown?(nil, _now), do: true
  defp shown?(until, now), do: not DateTime.after?(now, DateTime.truncate(until, :second))
end
