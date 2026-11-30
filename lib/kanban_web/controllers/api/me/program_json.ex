defmodule KanbanWeb.API.Me.ProgramJSON do
  @moduledoc """
  JSON rendering for the app's Programs list and Program screen (W2941):
  `GET /api/me/programs` and `GET /api/me/programs/:id`.

  The keys are a contract with every supported app version: add fields, never
  remove or rename one (docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §7.2).
  `priv/openapi/stride-api.json` documents the same keys, and
  `test/kanban_web/controllers/api/open_api_contract_test.exs` checks they
  agree.

  `status` is an enum (`on_track`, `at_risk`, `missed`, `complete`), never
  translated text, so the app draws its own words. A member target row is
  the app's Targets list row (`KanbanWeb.API.Me.TargetJSON.target/1`).
  `archived_at` is `nil` for a live program, so the app can tell an archived
  one it owns apart.
  """

  alias KanbanWeb.API.Me.TargetJSON

  @doc "The person's programs."
  def index(%{programs: programs}), do: %{data: %{programs: Enum.map(programs, &program/1)}}

  @doc "A program and its member-target rows."
  def show(%{detail: detail}) do
    %{
      data: %{
        program: program(detail.program),
        targets: Enum.map(detail.targets, &TargetJSON.target/1)
      }
    }
  end

  @doc "One program row."
  def program(%{program: program} = row) do
    %{
      id: program.id,
      name: program.name,
      status: row.status,
      target_date: program.target_date,
      estimated_completion_date: row.estimated_completion_date,
      target_count: row.target_count,
      completed: row.completed,
      total: row.total,
      owner: row.owner,
      archived_at: program.archived_at
    }
  end
end
