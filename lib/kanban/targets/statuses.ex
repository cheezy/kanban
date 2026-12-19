defmodule Kanban.Targets.Statuses do
  @moduledoc """
  The status of a few delivery targets at once, for a page that names targets
  without listing them all, as the live agent panel does
  (`Kanban.Agents.LivePanel`).

  Each status is the one `Kanban.Targets.list_targets_with_status/2` gives the
  same viewer: same visible member goals, same estimate, same
  `Kanban.Targets.Progress.summarize_batch/2`. What differs is the cost:
  member goals and their children are read for all the targets together, so
  the number of queries does not grow with the number of targets.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Targets.Progress
  alias Kanban.Targets.Queries
  alias Kanban.Targets.Status

  @doc """
  The status of each target in `target_ids` that `scope`'s user can see, as
  `%{target_id => status}`. A target that is archived, gone or on no board the
  user can access has no key. `now` is in the viewer's time zone
  (`Kanban.Timezone.local_now/1`), since a status depends on the viewer's
  date. No query runs for an empty list or a scope with no user.
  """
  @spec for_ids(Scope.t() | nil, [integer()], DateTime.t()) :: %{integer() => Status.status()}
  def for_ids(%Scope{user: %User{}} = scope, [_ | _] = target_ids, %DateTime{} = now) do
    scope
    |> Queries.list_visible_targets(Enum.uniq(target_ids))
    |> with_progress(scope)
    |> Progress.summarize_batch(now)
    |> Map.new(fn {summary, _goals} -> {summary.target.id, summary.status} end)
  end

  def for_ids(_scope, target_ids, _now) when is_list(target_ids), do: %{}

  # Each target with the progress of its visible member goals, all of them
  # read together.
  defp with_progress(targets, scope) do
    goals = Queries.list_visible_member_goals_by_target(scope, Enum.map(targets, & &1.id))
    children = goals |> goal_ids() |> Queries.list_goal_children_including_archived()

    for target <- targets do
      target_goals = Map.get(goals, target.id, [])
      {target, Progress.progress_of(target_goals, children), target_goals}
    end
  end

  defp goal_ids(goals), do: for({_target_id, list} <- goals, goal <- list, do: goal.id)
end
