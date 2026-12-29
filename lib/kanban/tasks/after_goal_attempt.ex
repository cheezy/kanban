defmodule Kanban.Tasks.AfterGoalAttempt do
  @moduledoc """
  Reads a goal's last `after_goal` attempt for the Stride app (W2761,
  docs/plans/NATIVE-MOBILE-APPS-PHASE-1-DESIGN.md §6.10, §7.10, decision 9).

  The last attempt is the goal's `after_goal_result`: the latest report an
  agent made (`Kanban.Tasks.report_after_goal/2`), or a person's close (below).
  Every earlier one stays in `after_goal_attempts` and is not read here.

  Only the exit code, the duration and the time of the report are read. The
  hook's output is never read: decision 9 shows it on the phone only where the
  web goal page shows it, and no web page shows it, because it can hold
  secrets or internal paths. A value of the wrong type reads as `nil` rather
  than reaching the app.

  ## The output

  The output is kept in the database for the audit log and nowhere else.
  `clean/1` redacts a reported one with `Kanban.AgentActivity.Redactor` and then
  cuts it to its first 2,000 characters (`max_output_length/0`), before
  `Kanban.Tasks.Goals` stores it. Reports stored before that rule keep the text
  they had. `exported/1` is what a workspace export or import carries of an
  attempt: named keys only, so the output, and any key added later, stays out.

  A goal's hook has failed when the goal still waits on `after_goal`
  (`after_goal_status: :pending`) and its last attempt has an exit code other
  than `0`, a missing or non-integer one included. `failed?/1` is the one place that
  reads that from a goal, and `Kanban.AfterGoal.GraceWorker` leaves a goal whose hook
  has failed open (D519). `Kanban.Tasks.report_after_goal/2`, which decides about the
  attempt it is given, matches the exit code `0` itself.

  The decision list's `hook_failed` items (`Kanban.Decisions.Sources.hook_failed/1`)
  and the Agents page (`Kanban.Agents.FailedGoals`) both read the goals of
  `reported_query/0` and keep the ones that rule says have failed.

  ## A goal a person closed

  A person can close a goal whose hook failed (`Kanban.Tasks.FailedGoalFinish`).
  The attempt stored then (`by_person/1`) names the person's user id and has the
  time in `closed_at`. No hook ran, so it has no exit code, duration or
  `reported_at`, and `last/1` reads all three as `nil`: the goal has succeeded
  with nothing reported. `person_id/1` tells such an attempt from a report.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AgentActivity.Redactor
  alias Kanban.Tasks.Task

  @person_source "person"
  @max_output_length 2_000
  @exported_keys ~w(exit_code duration_ms reported_at source user_id closed_at)

  @type t :: %{
          status: :pending | :succeeded | nil,
          exit_code: integer() | nil,
          duration_ms: integer() | nil,
          reported_at: DateTime.t() | nil,
          failed: boolean()
        }

  @doc """
  The goal's last `after_goal` attempt as `t:t/0`. A goal no agent has
  reported an attempt for has `nil` for the exit code, the duration and the
  report time, and `failed: false`.
  """
  @spec last(Task.t()) :: t()
  def last(%Task{after_goal_status: status, after_goal_result: result} = goal) do
    attempt = attempt_map(result)

    %{
      status: status,
      exit_code: integer_or_nil(attempt["exit_code"]),
      duration_ms: integer_or_nil(attempt["duration_ms"]),
      reported_at: reported_at(attempt["reported_at"]),
      failed: failed?(goal)
    }
  end

  @doc """
  The unarchived goals that wait on `after_goal` with an attempt reported, on
  every board: the ones `failed?/1` can be true for. The goal is bound as
  `:goal` and its column as `:column`, so narrow it to the boards the caller may
  read, and choose what to select: the whole goal holds the hook's output.
  """
  @spec reported_query() :: Ecto.Query.t()
  def reported_query do
    from(t in Task,
      as: :goal,
      join: c in assoc(t, :column),
      as: :column,
      where: t.type == :goal and t.after_goal_status == :pending,
      where: not is_nil(t.after_goal_result) and is_nil(t.archived_at)
    )
  end

  @doc """
  Whether the goal's hook has failed: it still waits on `after_goal` and its
  last attempt's exit code is not `0`.
  """
  @spec failed?(Task.t()) :: boolean()
  def failed?(%Task{after_goal_status: :pending, after_goal_result: %{} = result}),
    do: Map.get(result, "exit_code") !== 0

  def failed?(%Task{}), do: false

  @doc "The most characters of a reported output that are stored."
  @spec max_output_length() :: pos_integer()
  def max_output_length, do: @max_output_length

  @doc """
  The reported `attempt` as it is stored: its output redacted, then cut to
  `max_output_length/0` characters. The order matters, since half a secret no
  longer looks like one. An attempt without an output is returned as it is.
  """
  @spec clean(map()) :: map()
  def clean(%{"output" => output} = attempt) when is_binary(output) do
    {clean, _kinds} = Redactor.redact(output, @max_output_length)
    %{attempt | "output" => clean}
  end

  def clean(attempt), do: attempt

  @doc """
  What a workspace export carries of a stored `attempt`: its exit code, duration
  and report time, or a person's close, and never the output. An attempt that is
  not a map carries nothing.
  """
  @spec exported(term()) :: map()
  def exported(%{} = attempt), do: Map.take(attempt, @exported_keys)
  def exported(_attempt), do: %{}

  @doc """
  Where the current run of failures in a goal's `attempts` starts: the index right
  after the last successful one (exit code 0, the grace worker's own included) or
  after a person closed the goal, and 0 with neither.
  """
  @spec streak_start([map()] | nil) :: non_neg_integer()
  def streak_start(nil), do: 0

  def streak_start(attempts) do
    attempts
    |> Enum.with_index()
    |> Enum.reduce(0, fn {attempt, index}, start ->
      if ends_streak?(attempt), do: index + 1, else: start
    end)
  end

  defp ends_streak?(%{"exit_code" => 0}), do: true
  defp ends_streak?(attempt), do: match?({:ok, _user_id}, person_id(attempt))

  @doc "The attempt to store when the user `user_id` closes the goal now."
  @spec by_person(integer()) :: map()
  def by_person(user_id) when is_integer(user_id) do
    %{
      "source" => @person_source,
      "user_id" => user_id,
      "closed_at" => DateTime.to_iso8601(DateTime.utc_now())
    }
  end

  @doc """
  The user who closed the goal, for an attempt `by_person/1` made, or `:error` for
  a report. The id is nil when an import could not match the user.
  """
  @spec person_id(term()) :: {:ok, integer() | nil} | :error
  def person_id(%{"source" => @person_source} = attempt), do: {:ok, attempt["user_id"]}
  def person_id(_attempt), do: :error

  defp attempt_map(%{} = result), do: result
  defp attempt_map(_result), do: %{}

  defp integer_or_nil(value) when is_integer(value), do: value
  defp integer_or_nil(_value), do: nil

  defp reported_at(at) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, datetime, _offset} -> datetime
      _error -> nil
    end
  end

  defp reported_at(_at), do: nil
end
