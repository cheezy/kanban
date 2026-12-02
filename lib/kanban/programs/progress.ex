defmodule Kanban.Programs.Progress do
  @moduledoc """
  Pooled progress, status and estimated completion date for programs.

  A `Kanban.Programs.Program` has no goals of its own. Its numbers come from
  all the goals of all its member targets, pooled, exactly the way a target's
  come from its goals:

    * `completed` / `total` / `percentage` sum every member target's credited
      child tasks.
    * The estimate is all remaining child tasks across the member targets
      times the median lead time over the boards backing every one of their
      goals — never the latest member target's own estimate.
    * The status is `Kanban.Targets.Status.derive/4` applied to the program's
      own `target_date` and `inserted_at` over the pooled goal progress.

  None of that math lives here. Each member target's goals are assembled by
  `Kanban.Targets.Progress.member_goal_progress/2`, and the summary is built by
  `Kanban.Targets.Progress.summarize_paced_batch/3`, the same function every
  target badge goes through, so a program with one member target reports
  exactly that target's numbers.

  ## Queries

  Every read is scope-filtered: `member_goal_progress/2` drops goals on boards
  the caller cannot access, so no other board's work reaches a program's
  counts. The historical lead-time sample is fetched ONCE for a whole list of
  programs and their member rows, and not at all when nothing is left to
  estimate.

  ## Time

  This module never reads the clock. `now` (or, for the archive gate,
  `today`) is injected by `Kanban.Programs` at its boundary.
  """

  alias Kanban.Accounts.Scope
  alias Kanban.Programs.Program
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Targets.Status

  @typedoc """
  One program summary: the program, its derived status, the pooled child-task
  progress, and the pooled estimated completion date (`nil` when nothing
  remains or there is no history). The same keys as
  `t:Kanban.Targets.Progress.target_summary/0`, with `:program` in place of
  `:target`.
  """
  @type program_summary :: %{
          program: Program.t(),
          status: Status.status(),
          completed: non_neg_integer(),
          total: non_neg_integer(),
          percentage: 0..100,
          estimated_completion_date: Date.t() | nil
        }

  @typedoc """
  A program's summary plus one target summary per visible member target, in
  the order given.
  """
  @type program_progress :: %{
          summary: program_summary(),
          targets: [Targets.Progress.target_summary()]
        }

  @doc """
  Summarizes `{program, member_targets}` pairs, in the order given, returning
  each program's pooled `program_progress/0`.

  Each member target's goals are fetched once, and the lead-time sample once
  for the whole list. The member rows are the summaries
  `Kanban.Targets.list_targets_with_status/2` gives those targets.
  """
  @spec summarize_programs(
          Scope.t() | nil,
          [{Program.t(), [DeliveryTarget.t()]}],
          DateTime.t()
        ) :: [program_progress()]
  def summarize_programs(scope, programs, now) do
    {program_paced, member_paced} = pace_programs(scope, programs)

    sample =
      Targets.Progress.batched_lead_times(program_paced ++ List.flatten(member_paced), now)

    program_paced
    |> summaries(sample, now)
    |> Enum.zip_with(member_paced, fn summary, members ->
      %{summary: rekey(summary), targets: summaries(members, sample, now)}
    end)
  end

  @doc """
  A program's status from its member targets' pooled goals as of `today`,
  without an estimate, for the archive gate.

  The gate reads only `:complete`, which `Status.derive/4` decides before any
  date or estimate branch, so neither can change whether a program is
  archivable.
  """
  @spec derive_program_status(Scope.t() | nil, Program.t(), [DeliveryTarget.t()], Date.t()) ::
          Status.status()
  def derive_program_status(scope, %Program{} = program, members, %Date{} = today) do
    {_program, progress, _goals, _remaining} = pooled_paced(scope, program, members)

    Status.derive(program, progress, today)
  end

  @doc """
  `program`'s pooled paced tuple `{program, progress, goals, remaining}`: every
  member target's goal progress and goals concatenated, with the remaining
  child-task count to pace (`nil` when nothing is left), exactly as
  `summarize_programs/3` pools them. One member-goal read per member target.

  `Kanban.Forecasts` reads it with a `nil` scope to forecast the whole
  program. A board shared by two member targets appears in `goals` once per
  goal, so callers that want distinct boards must de-duplicate.
  """
  @spec pooled_paced(Scope.t() | nil, Program.t(), [DeliveryTarget.t()]) ::
          Targets.Progress.paced()
  def pooled_paced(scope, %Program{} = program, members) do
    {_program, fetched} = fetch_members(scope, {program, members})

    pool(program, fetched)
  end

  # Each program's pooled paced tuple, and its member targets' own.
  defp pace_programs(scope, programs) do
    programs
    |> Enum.map(&fetch_members(scope, &1))
    |> Enum.map(fn {program, members} -> {pool(program, members), pace_all(members)} end)
    |> Enum.unzip()
  end

  defp fetch_members(scope, {%Program{} = program, members}) do
    {program,
     Enum.map(members, fn %DeliveryTarget{} = target ->
       {progress, goals} = Targets.Progress.member_goal_progress(scope, target)
       {target, progress, goals}
     end)}
  end

  # Pooling is concatenation: the program's goal progress and goals are every
  # member target's, so the remaining count and the boards that pace it are
  # the union of theirs.
  defp pool(program, members) do
    progress = Enum.flat_map(members, fn {_target, progress, _goals} -> progress end)
    goals = Enum.flat_map(members, fn {_target, _progress, goals} -> goals end)

    Targets.Progress.pace({program, progress, goals})
  end

  defp pace_all(members), do: Enum.map(members, &Targets.Progress.pace/1)

  # Summaries only: the goals each summary is returned with are not needed.
  defp summaries(paced, sample, now) do
    paced
    |> Targets.Progress.summarize_paced_batch(sample, now)
    |> Enum.map(fn {summary, _goals} -> summary end)
  end

  defp rekey(%{target: program} = summary) do
    summary |> Map.delete(:target) |> Map.put(:program, program)
  end
end
