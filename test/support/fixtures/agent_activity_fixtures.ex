defmodule Kanban.AgentActivityFixtures do
  @moduledoc """
  Activity events (`Kanban.AgentActivity.ActivityEvent`) for the schema, Steps
  and export tests: stored rows on a real task, and plain event maps for the
  pure `Kanban.AgentActivity.Steps` tests.
  """

  alias Kanban.AgentActivity.ActivityEvent
  alias Kanban.Repo

  @doc """
  Inserts an activity event on `task` and returns it. The board comes from the
  task's column; `owner` (a user, or nil) sets `owner_id`. `attrs` override the
  default skipped explorer event.
  """
  def activity_event_fixture(task, attrs \\ %{}, owner \\ nil) do
    %ActivityEvent{
      task_id: task.id,
      board_id: board_id(task),
      owner_id: owner && owner.id
    }
    |> ActivityEvent.changeset(Enum.into(attrs, default_attrs()))
    |> Repo.insert!()
  end

  @doc "A plain event map for `Kanban.AgentActivity.Steps`, `seconds` after `base`."
  def step_event(base, seconds, step, state, extra \\ %{}) do
    Map.merge(
      %{step: step, state: state, occurred_at: DateTime.add(base, seconds, :second)},
      extra
    )
  end

  defp default_attrs do
    %{
      step: "explorer",
      state: "skipped",
      reason: "small task",
      reason_code: "decision_matrix_skip",
      occurred_at: DateTime.utc_now()
    }
  end

  defp board_id(task) do
    task
    |> Repo.preload(:column)
    |> Map.fetch!(:column)
    |> Map.fetch!(:board_id)
  end
end
