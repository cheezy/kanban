defmodule KanbanWeb.API.Me.TargetJSON do
  @moduledoc """
  JSON rendering for the app's Targets list and Target screen (W2763,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §6.16, §6.17, §7.10): `GET
  /api/me/targets` and `GET /api/me/targets/:id`.

  The keys are a contract with every supported app version: add fields, never
  remove or rename one (design §7.2). `priv/openapi/stride-api.json` documents
  the same keys, and
  `test/kanban_web/controllers/api/open_api_contract_test.exs` checks they
  agree.

  `status` is an enum (`on_track`, `at_risk`, `missed`, `complete`), never
  translated text, so the app draws its own words. A goal row is the app's
  Goals list row (`KanbanWeb.API.Me.GoalJSON.goal/1`). A stalled agent is
  named by its agent name, never a person's email. `archived_at` is `nil`
  for a live target, so the app can tell an archived one apart. `can_open`
  (W2975) says whether `GET /api/me/targets/:id` opens the target for the
  person; `owner` says whether they own it, so a viewer is never offered an
  owner's action.

  `depends_on`, `hidden_dependency_count` and the risk's `waiting_on` (W3165)
  come from `Kanban.Targets.AppTargets`, which leaves out any predecessor the
  person cannot view: a hidden one is only counted, and `waiting_on` names it
  with a `null` id and name.
  """

  alias KanbanWeb.API.Me.GoalJSON

  @doc "The person's targets."
  def index(%{targets: targets}), do: %{data: %{targets: Enum.map(targets, &target/1)}}

  @doc "A target, its goal rows and its risk."
  def show(%{detail: detail}) do
    %{
      data: %{
        target: target(detail.target),
        goals: Enum.map(detail.goals, &GoalJSON.goal/1),
        risk: risk(detail.risk)
      }
    }
  end

  @doc "One target row."
  def target(%{target: target} = row) do
    %{
      id: target.id,
      name: target.name,
      status: row.status,
      target_date: target.target_date,
      estimated_completion_date: row.estimated_completion_date,
      goal_count: row.goal_count,
      completed: row.completed,
      total: row.total,
      owner: row.owner,
      archived_at: target.archived_at
    }
    |> put_can_open(row)
    |> put_dependencies(row)
  end

  # `can_open` is on every row of both target reads. A program's member-target
  # rows (`KanbanWeb.API.Me.ProgramJSON`) render through target/1 without it,
  # which is why the contract does not require it.
  defp put_can_open(json, %{can_open: can_open}), do: Map.put(json, :can_open, can_open)
  defp put_can_open(json, _row), do: json

  # Likewise `depends_on` and `hidden_dependency_count`: on every row of both
  # target reads, left out of a program's member-target rows.
  defp put_dependencies(json, %{depends_on: depends_on, hidden_dependency_count: hidden}) do
    Map.merge(json, %{
      depends_on: Enum.map(depends_on, &dependency/1),
      hidden_dependency_count: hidden
    })
  end

  defp put_dependencies(json, _row), do: json

  defp dependency(%{target: target, status: status, estimated_completion_date: estimate}) do
    %{id: target.id, name: target.name, status: status, estimated_completion_date: estimate}
  end

  @doc "A target's risk reason, or `nil` when it has none."
  def risk(nil), do: nil

  def risk(%{slipped: slipped, stalled: stalled} = risk) do
    %{
      slipped: slipped(slipped),
      stalled: Enum.map(stalled, &stalled_goal/1),
      waiting_on: waiting_on(Map.get(risk, :waiting_on))
    }
  end

  defp waiting_on(nil), do: nil

  defp waiting_on(%{target_id: target_id, name: name, estimate: estimate}),
    do: %{target_id: target_id, name: name, estimate: estimate}

  defp slipped(nil), do: nil

  defp slipped(%{estimate: estimate, target_date: target_date}),
    do: %{estimate: estimate, target_date: target_date}

  defp stalled_goal(%{goal: goal, agents: agents}) do
    %{
      id: goal.id,
      identifier: goal.identifier,
      title: goal.title,
      agents: Enum.map(agents, &Map.take(&1, [:name, :reasons]))
    }
  end
end
