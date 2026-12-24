defmodule Kanban.Imports.Mapping.CompletionTest do
  # Pure functions over hand-built items: no Repo. The rules under a run's own
  # mapping are in `Kanban.Imports.ScopeDoneTest`; here the mapping is empty,
  # so only the categories on the changelog say what each status is.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Completion

  @first_done ~U[2026-10-05 10:00:00Z]
  @reopened ~U[2026-10-06 10:00:00Z]
  @last_done ~U[2026-10-07 10:00:00Z]

  @reclosed [
    jira_move(:in_progress, :done, @first_done),
    jira_move(:done, :in_progress, @reopened),
    jira_move(:in_progress, :done, @last_done)
  ]

  defp completed_at(overrides),
    do: "PROJ-1" |> jira_item(overrides) |> Completion.completed_at(%Mapping{})

  describe "completed_at/2" do
    test "is the resolution date, when nothing was reopened after it" do
      assert completed_at(resolved_at: @last_done, transitions: @reclosed) ==
               {:resolved, @last_done}

      assert completed_at(resolved_at: @last_done, transitions: nil) == {:resolved, @last_done}
    end

    test "is the last close of an issue reopened after its resolution date" do
      assert {:repaired, @last_done, message} =
               completed_at(resolved_at: @first_done, transitions: @reclosed)

      assert message == "reopened after its resolution date, the last move to Done used"
    end

    test "with no resolution date is the last move to Done, then the update, then the creation" do
      assert {:repaired, @last_done, "no resolution date, the last move to Done used"} =
               completed_at(transitions: @reclosed)

      assert {:repaired, @reopened, "no resolution date, the last update time used"} =
               completed_at(updated_at: @reopened)

      assert {:repaired, @first_done, "no resolution date, the creation time used"} =
               completed_at(created_at: @first_done)

      assert completed_at(created_at: nil) == nil
    end
  end
end
