defmodule Kanban.Release.AppReviewDemo.Review do
  @moduledoc """
  The attributes of a task waiting in Review on the App Review demo board
  (`Kanban.Release.AppReviewDemo`): what an agent's completion would have
  written, so the app's Review screen has a written summary, acceptance
  criteria, a structured review and a diff for each changed file to show.

  `attrs/3` builds them from a Review spec in
  `Kanban.Release.AppReviewDemo.Content`. The server-only
  `review_requested_at` is set by the caller.
  """

  alias Kanban.Accounts.User

  @doc """
  The create attributes for the Review spec `spec`, completed `spec.minutes_ago`
  minutes before `now` by the agent `spec.agent`, on behalf of `user`.
  """
  @spec attrs(map(), User.t(), DateTime.t()) :: map()
  def attrs(spec, %User{id: user_id}, %DateTime{} = now) do
    %{
      status: :in_progress,
      needs_review: true,
      review_status: :pending,
      claimed_at: DateTime.add(now, -(spec.minutes_ago + 90) * 60, :second),
      completed_at: DateTime.add(now, -spec.minutes_ago * 60, :second),
      completed_by_agent: spec.agent,
      completed_by_id: user_id,
      assigned_to_id: user_id,
      completion_summary: spec.summary,
      completion_notes: spec.notes,
      acceptance_criteria: Enum.join(spec.criteria, "\n"),
      testing_strategy: %{
        "unit_tests" => ["The change is covered by a test that fails without it"],
        "manual_tests" => ["Tried the change by hand in the store"]
      },
      pitfalls: ["Don't change behaviour the acceptance criteria don't mention"],
      security_considerations: ["Uses only data the shopper can already see"],
      actual_files_changed: Enum.map_join(spec.files, ", ", & &1["path"]),
      changed_files: spec.files,
      review_report: report(spec),
      reviewer_result: reviewer_result(spec)
    }
  end

  defp report(spec) do
    statuses =
      spec.criteria
      |> Enum.with_index(1)
      |> Enum.map_join("\n", fn {criterion, number} -> "#{number}. #{criterion} — Met" end)

    """
    ## Summary

    #{spec.summary}

    ## Acceptance criteria status

    #{statuses}

    ## Notes

    - Minor: #{spec.issue}
    - #{spec.notes}
    """
  end

  defp reviewer_result(spec) do
    [%{"path" => path} | _] = spec.files

    %{
      "dispatched" => true,
      "schema_version" => "1.0",
      "status" => "approved",
      "summary" => "All #{length(spec.criteria)} acceptance criteria are met; one minor note.",
      "duration_ms" => 48_000,
      "acceptance_criteria_checked" => length(spec.criteria),
      "issues_found" => 1,
      "issue_counts" => %{"critical" => 0, "important" => 0, "minor" => 1},
      "issues" => [
        %{
          "severity" => "minor",
          "category" => "code_quality",
          "description" => spec.issue,
          "file" => path,
          "line" => 12
        }
      ],
      "acceptance_criteria" =>
        Enum.map(spec.criteria, fn criterion ->
          %{"criterion" => criterion, "status" => "met", "evidence" => path}
        end),
      "project_checks" => [],
      "testing_strategy" => %{"status" => "passed"},
      "patterns" => %{"status" => "passed"},
      "pitfalls" => %{"status" => "passed"},
      "security_considerations" => %{"status" => "passed"}
    }
  end
end
