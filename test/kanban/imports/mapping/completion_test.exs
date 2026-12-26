defmodule Kanban.Imports.Mapping.CompletionTest do
  # Pure functions over hand-built items: no Repo. `completed_at/1` uses an empty
  # mapping, so only the categories on the changelog say what each status is; the
  # tests that change a status's column build their own.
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

    test "counts a status as done by the column the mapping puts it in" do
      item = jira_item("PROJ-1", transitions: @reclosed)

      # In Progress is mapped to Done and Done to Review, so the last time it was
      # finished is the move back to In Progress.
      mapping = %Mapping{
        statuses: %{
          "3" => %{"category" => "in_progress", "status" => "completed"},
          "5" => %{"category" => "done", "status" => "in_progress"}
        }
      }

      assert {:repaired, @reopened, _message} = Completion.completed_at(item, mapping)
    end

    test "sees a reopening from a done status that is mapped to another column" do
      in_review = %{"category" => "done", "status" => "in_progress"}
      mapping = %Mapping{statuses: %{"8" => in_review, "9" => in_review}}

      [resolved, reopened, closed] = @reclosed
      resolved = %{resolved | to_id: "8", to: "Resolved"}
      reopened = %{reopened | from_id: "8", from: "Resolved"}

      item =
        jira_item("PROJ-1",
          resolved_at: @first_done,
          transitions: [resolved, reopened, closed]
        )

      assert {:repaired, @last_done, _message} = Completion.completed_at(item, mapping)

      # From one done status to another is not one, whatever their columns are.
      rejected = %{reopened | to_id: "9", to: "Rejected", to_category: :done}
      item = %{item | transitions: [resolved, rejected, closed]}
      assert Completion.completed_at(item, mapping) == {:resolved, @first_done}
    end

    test "is the move out of Jira's Done into a status only the mapping counts as Done" do
      mapping = %Mapping{
        statuses: %{"6" => %{"category" => "in_progress", "status" => "completed"}}
      }

      moves = [
        jira_move(:in_progress, :done, @first_done),
        jira_move(:done, :in_development, @reopened)
      ]

      item = jira_item("PROJ-1", resolved_at: @first_done, transitions: moves)

      assert Completion.completed_at(item, mapping) ==
               {:repaired, @reopened, "moved to Done after its resolution date, that move used"}

      # Without the mapping that move is a reopening, and nothing closed it again.
      assert Completion.completed_at(item, %Mapping{}) == {:resolved, @first_done}
      # A move from before Jira's date finished nothing after it.
      later = %{item | resolved_at: @last_done}
      assert Completion.completed_at(later, mapping) == {:resolved, @last_done}
    end

    test "is the move out of a done status the mapping puts in another column" do
      mapping = %Mapping{statuses: %{"8" => %{"category" => "done", "status" => "in_progress"}}}

      resolved = %{jira_move(:in_progress, :done, @first_done) | to_id: "8", to: "Resolved"}
      finished = %{jira_move(:done, :done, @last_done) | from_id: "8", from: "Resolved"}

      item =
        jira_item("PROJ-1", resolved_at: @first_done, transitions: [resolved, finished])

      assert {:repaired, @last_done, "moved to Done after" <> _rest} =
               Completion.completed_at(item, mapping)

      # Both are Done here, so the work was finished when Jira says.
      assert Completion.completed_at(item, %Mapping{}) == {:resolved, @first_done}
    end
  end
end
