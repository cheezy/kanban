defmodule Kanban.Forecasts do
  @moduledoc """
  Stored Monte Carlo completion forecasts for delivery targets and programs.

  Forecasting is kept off the request path: `recompute_target/2` and
  `recompute_program/2` simulate one subject's forecast with
  `Kanban.Targets.MonteCarlo` and upsert it into `target_forecasts` or
  `program_forecasts`, and readers fetch the stored rows in one query with
  `list_target_forecasts/1` or `list_program_forecasts/1`. Nothing here
  schedules a recompute: `Kanban.Forecasts.Worker` does, after a completion,
  a dependency change, a Jira import or its undo, and from the hourly sweep,
  reading which subjects to recompute through
  `subjects_for_task/1`, `subjects_for_target/1`, `subjects_for_boards/1` and
  `list_sweep_ids/1`.

  ## What is forecast

  The remaining work and its boards come from the same assembly the current
  estimate uses: `Kanban.Targets.Progress.member_goal_progress/2` and
  `Kanban.Targets.Progress.pace/1` for a target, and
  `Kanban.Programs.Progress.pooled_paced/3` for a program, which pools every
  member target's goals. The sample is the daily completed counts of the
  distinct boards backing those goals, from
  `Kanban.Metrics.Throughput.daily_counts_by_board/3`, summed across boards
  day by day over the #{Kanban.Forecasts.Compute.sample_days()} complete UTC
  days ending yesterday. A board shared by two member targets of a program is
  counted once per day.

  ## Dependencies

  A target that depends on other targets cannot start until they finish, so
  each trial of its forecast starts on the latest finish day of its direct
  predecessors in that trial (`Kanban.Forecasts.Chain`). Every incomplete,
  unarchived ancestor is simulated inside the same recompute from its own
  boards, remaining work and seed — never from its stored row, which can be
  an hour stale. The recompute reads the closure's edges in one query
  (`Kanban.Targets.predecessor_edges/1`) plus one progress read and one
  throughput read per incomplete ancestor; a complete ancestor costs only its
  progress read, which is how it is found complete, and an archived one costs
  nothing. The target's row also stores
  `start_p50_date`, the median start when it is after today. A target with
  no predecessors stores exactly the forecast it stored before dependencies
  existed.

  A program's trials are chained too (`Kanban.Forecasts.ProgramChain`): each
  finishes on the later of the pooled finish and the chained finish of every
  unarchived member target that waits on an incomplete predecessor, in or out
  of the program. The predecessor's work is never added to the pool. The
  recompute reads the members' edges in one query plus one progress read and
  one throughput read per incomplete predecessor and waiting member, and a
  program with no waiting member stores exactly the pooled forecast.

  ## Scope

  Every read here is unscoped (`nil` scope): a forecast is computed once per
  target or program over all of its member goals, and every viewer who can see
  the subject sees the same stored row. The rows are aggregate dates and counts
  only — no titles, no task data. **The read path must still decide who may see
  a target or program before it shows its forecast;** never expose
  `list_target_forecasts/1` or `list_program_forecasts/1` output without that
  gate.

  ## Time

  This module never reads the clock. `now` is injected, shifted to UTC, and is
  both the day the simulation counts from and the stored `computed_at`.

  ## Telemetry

  Every recompute that stores a row emits
  `[:kanban, :target, :forecast_computed]` with the target and program ids
  and the outcome only — never a name. A recompute that deletes a row (the
  subject is missing or archived) emits nothing.
  """

  import Ecto.Query, warn: false

  alias Kanban.Forecasts.Chain
  alias Kanban.Forecasts.Compute
  alias Kanban.Forecasts.ProgramChain
  alias Kanban.Forecasts.ProgramForecast
  alias Kanban.Forecasts.TargetForecast
  alias Kanban.Metrics.Throughput
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task

  @event [:kanban, :target, :forecast_computed]

  @doc """
  Recomputes and stores the forecast of the delivery target with `id` as of
  `now`.

  Returns `{:ok, forecast}`, or `:ok` after deleting any stored row when the
  target is missing or archived. Returns `{:error, changeset}` when the upsert
  is refused, such as when the target is deleted between the read and the
  insert; a later recompute then finds it missing.
  """
  @spec recompute_target(pos_integer(), DateTime.t()) ::
          {:ok, TargetForecast.t()} | :ok | {:error, Ecto.Changeset.t()}
  def recompute_target(id, %DateTime{} = now) do
    case Repo.get(DeliveryTarget, id) do
      %DeliveryTarget{archived_at: nil} = target ->
        {progress, goals} = Targets.Progress.member_goal_progress(nil, target)
        paced = Targets.Progress.pace({target, progress, goals})

        store(%TargetForecast{target_id: target.id}, paced, ids(target), now)

      _missing_or_archived ->
        delete_row(TargetForecast, :target_id, id)
    end
  end

  @doc """
  Recomputes and stores the forecast of the program with `id` as of `now`,
  from the pooled goals and boards of every member target.

  Returns `{:ok, forecast}`, or `:ok` after deleting any stored row when the
  program is missing or archived. Returns `{:error, changeset}` when the
  upsert is refused, as `recompute_target/2` does.
  """
  @spec recompute_program(pos_integer(), DateTime.t()) ::
          {:ok, ProgramForecast.t()} | :ok | {:error, Ecto.Changeset.t()}
  def recompute_program(id, %DateTime{} = now) do
    case Repo.get(Program, id) do
      %Program{archived_at: nil} = program ->
        members = Programs.list_member_targets(nil, program)
        paced = Programs.Progress.pooled_paced(nil, program, members)
        # Archived members stay in the pool but never wait on a predecessor.
        active_ids = for %DeliveryTarget{archived_at: nil, id: id} <- members, do: id

        store(%ProgramForecast{program_id: program.id}, paced, ids(program), now, active_ids)

      _missing_or_archived ->
        delete_row(ProgramForecast, :program_id, id)
    end
  end

  @doc """
  The stored forecasts of the targets in `target_ids`, keyed by target id, in
  one query. Targets with no stored row are absent. An empty list returns
  `%{}` without a query. Unscoped: gate visibility before showing them.
  """
  @spec list_target_forecasts([pos_integer()]) :: %{pos_integer() => TargetForecast.t()}
  def list_target_forecasts(target_ids), do: list_rows(TargetForecast, :target_id, target_ids)

  @doc """
  The stored forecasts of the programs in `program_ids`, keyed by program id,
  in one query. Programs with no stored row are absent. An empty list returns
  `%{}` without a query. Unscoped: gate visibility before showing them.
  """
  @spec list_program_forecasts([pos_integer()]) :: %{pos_integer() => ProgramForecast.t()}
  def list_program_forecasts(program_ids),
    do: list_rows(ProgramForecast, :program_id, program_ids)

  @doc """
  The forecast subjects a change to `task` moves: the target of the task's
  goal (the task itself when it is a goal, else its parent) and its dependents,
  as listed by `subjects_for_target/1`. A task with no parent goal or a goal
  with no target gives `[]`. Never the other targets of the task's board: a
  completion changes only its own target's remaining count, and through the
  dependency chain the forecasts of the targets that wait on it.
  """
  @spec subjects_for_task(Task.t()) :: [{:target | :program, pos_integer()}]
  def subjects_for_task(%Task{} = task) do
    case goal_id(task) do
      nil -> []
      goal_id -> goal_id |> goal_target_query() |> Repo.one() |> subjects_for_target()
    end
  end

  defp goal_id(%Task{type: :goal, id: id}), do: id
  defp goal_id(%Task{parent_id: parent_id}), do: parent_id

  defp goal_target_query(goal_id),
    do: from(g in Task, where: g.id == ^goal_id, select: g.target_id)

  @doc """
  The forecast subjects a change to the target `target_id` moves, as
  `{:target, id}` and `{:program, id}`, targets first, each once and in id
  order: the target itself, every active target that depends on it directly
  or through a chain (`Kanban.Targets.dependent_closure/1`, one query), and
  the active program of each. Never its predecessors: a dependent's forecast
  waits on theirs, not the other way round. An archived target gives its
  active program only: a program pools the goals of its archived members, while
  the target has no forecast and its dependents already skip it. A missing
  target, or `nil`, gives `[]`; a target outside any active program adds no
  program.
  """
  @spec subjects_for_target(pos_integer() | nil) :: [{:target | :program, pos_integer()}]
  def subjects_for_target(nil), do: []

  def subjects_for_target(target_id) do
    rows =
      [target_id | Targets.dependent_closure([target_id])]
      |> Enum.uniq()
      |> subjects_query()
      |> Repo.all()

    rows |> List.keyfind(target_id, 0) |> subjects(rows)
  end

  @doc """
  The forecast subjects a change to the throughput of the boards in
  `board_ids` moves: every target with a goal on one of them, the targets that
  depend on it and their programs, as listed by `subjects_for_target/1`, each
  once. Boards with no such goal give `[]`. Unscoped: for enqueueing a
  recompute, never for display.
  """
  @spec subjects_for_boards([pos_integer()]) :: [{:target | :program, pos_integer()}]
  def subjects_for_boards(board_ids) when is_list(board_ids) do
    from(g in Task,
      join: c in assoc(g, :column),
      where: g.type == ^:goal and not is_nil(g.target_id),
      where: c.board_id in ^board_ids,
      distinct: true,
      order_by: g.target_id,
      select: g.target_id
    )
    |> Repo.all()
    |> Enum.flat_map(&subjects_for_target/1)
    |> Enum.uniq()
  end

  # Each target with its active program, if any, and whether it is active.
  defp subjects_query(target_ids) do
    from(t in DeliveryTarget,
      left_join: p in Program,
      on: p.id == t.program_id and is_nil(p.archived_at),
      where: t.id in ^target_ids,
      select: {t.id, p.id, is_nil(t.archived_at)}
    )
  end

  # By the row of the target the change is to.
  defp subjects(nil, _rows), do: []
  defp subjects({_id, program_id, false = _active?}, _rows), do: tagged(:program, [program_id])

  defp subjects({_id, _program_id, true = _active?}, rows) do
    {target_ids, program_ids} =
      Enum.unzip(for {id, program_id, true} <- rows, do: {id, program_id})

    tagged(:target, target_ids) ++ tagged(:program, program_ids)
  end

  # Sorted, each once, without the nil of a target outside any active program.
  defp tagged(kind, ids) do
    for id <- ids |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort(), do: {kind, id}
  end

  @doc """
  The ids the hourly forecast sweep recomputes for delivery targets
  (`:target`) or programs (`:program`), in id order: every active (unarchived)
  subject, plus every archived one that still has a stored row, so its
  recompute deletes that row. Unscoped: for the hourly forecast sweep only.
  """
  @spec list_sweep_ids(:target | :program) :: [pos_integer()]
  def list_sweep_ids(:target), do: sweep_ids(DeliveryTarget, TargetForecast, :target_id)
  def list_sweep_ids(:program), do: sweep_ids(Program, ProgramForecast, :program_id)

  defp sweep_ids(schema, row_schema, key) do
    stored = from(f in row_schema, select: field(f, ^key))

    from(s in schema,
      where: is_nil(s.archived_at) or s.id in subquery(stored),
      order_by: s.id,
      select: s.id
    )
    |> Repo.all()
  end

  defp list_rows(_schema, _key, []), do: %{}

  defp list_rows(schema, key, ids) when is_list(ids) do
    from(f in schema, where: field(f, ^key) in ^ids)
    |> Repo.all()
    |> Map.new(&{Map.fetch!(&1, key), &1})
  end

  defp store(
         row,
         {_subject, _progress, goals, remaining},
         {kind, id, metadata},
         now,
         member_ids \\ []
       ) do
    started = System.monotonic_time()
    now = DateTime.shift_zone!(now, "Etc/UTC")
    seed = Compute.seed(kind, id, now)
    daily = sample(remaining, goals, now)

    attrs = forecast_attrs(row, {remaining, daily}, now, seed, member_ids)

    with {:ok, forecast} <- upsert(row, attrs) do
      emit(forecast, metadata, started)
      {:ok, forecast}
    end
  end

  # A program forecast pools its members' goals, and each trial finishes no
  # earlier than the chained finish of every unarchived member that waits on an
  # incomplete predecessor.
  defp forecast_attrs(%ProgramForecast{}, {remaining, daily}, now, seed, member_ids),
    do:
      Compute.program_attrs(
        remaining,
        daily,
        now,
        seed,
        critical_path(member_ids, remaining, now)
      )

  defp forecast_attrs(%TargetForecast{target_id: id}, {remaining, daily}, now, seed, _members) do
    start_days = start_days(id, remaining, now)

    remaining
    |> Compute.attrs(daily, now, seed, start_days)
    |> Map.put(:start_p50_date, Chain.start_p50_date(start_days, DateTime.to_date(now)))
  end

  # Nothing remaining is nothing_remaining whatever the predecessors do, so
  # the edges are not even read.
  defp start_days(_id, nil, _now), do: nil

  defp start_days(id, _remaining, now),
    do: Chain.start_days(id, Targets.predecessor_edges([id]), &load_ancestor(&1, now))

  # Nothing remaining, or no unarchived member, reads no edges.
  defp critical_path(_member_ids, nil, _now), do: nil
  defp critical_path([], _remaining, _now), do: nil

  defp critical_path(member_ids, _remaining, now) do
    ProgramChain.finish_days(
      member_ids,
      Targets.predecessor_edges(member_ids),
      &load_ancestor(&1, now)
    )
  end

  # One progress read and, when work remains, one throughput read of the
  # ancestor's own boards — never pooled with the dependent's — plus the seed
  # its own recompute uses, so its finish days match its own stored row.
  defp load_ancestor(id, now) do
    target = %DeliveryTarget{id: id}
    {progress, goals} = Targets.Progress.member_goal_progress(nil, target)

    case Targets.Progress.pace({target, progress, goals}) do
      {_target, _progress, _goals, nil} ->
        :finished

      {_target, _progress, goals, remaining} ->
        {remaining, sample(remaining, goals, now), Compute.seed(:target, id, now)}
    end
  end

  # No rollup read when there is nothing to forecast.
  defp sample(nil, _goals, _now), do: []

  defp sample(_remaining, goals, now) do
    {from, to} = Compute.window(now)

    goals
    |> board_ids()
    |> Throughput.daily_counts_by_board(from, to)
    |> Compute.sum_daily()
  end

  # The distinct boards backing the goals, the same derivation
  # Kanban.Targets.Progress paces its estimate from. `:column` is preloaded by
  # member_goal_progress/2, so this costs no query. A board shared by two
  # member targets is counted once per day because daily_counts_by_board/3
  # returns one list per board id; de-duplicating here only keeps repeated
  # ids out of the query parameters.
  defp board_ids(goals), do: goals |> Enum.map(& &1.column.board_id) |> Enum.uniq()

  defp upsert(%TargetForecast{} = row, attrs),
    do: do_upsert(row, attrs, TargetForecast, :target_id)

  defp upsert(%ProgramForecast{} = row, attrs),
    do: do_upsert(row, attrs, ProgramForecast, :program_id)

  defp do_upsert(row, attrs, schema, conflict_target) do
    row
    |> schema.changeset(attrs)
    |> Repo.insert(
      on_conflict: {:replace_all_except, [:id, :inserted_at]},
      conflict_target: conflict_target,
      returning: true
    )
  end

  defp delete_row(schema, key, id) do
    from(f in schema, where: field(f, ^key) == ^id) |> Repo.delete_all()
    :ok
  end

  defp ids(%DeliveryTarget{id: id, program_id: program_id}),
    do: {:target, id, %{target_id: id, program_id: program_id}}

  defp ids(%Program{id: id}), do: {:program, id, %{target_id: nil, program_id: id}}

  defp emit(forecast, metadata, started) do
    duration_ms =
      System.convert_time_unit(System.monotonic_time() - started, :native, :millisecond)

    Kanban.Telemetry.emit(
      @event,
      %{count: 1, duration_ms: duration_ms, trials: forecast.trials || 0},
      %{
        target_id: metadata.target_id,
        program_id: metadata.program_id,
        outcome: outcome_atom(forecast.outcome)
      }
    )
  end

  defp outcome_atom("forecast"), do: :forecast
  defp outcome_atom("beyond_horizon"), do: :beyond_horizon
  defp outcome_atom("nothing_remaining"), do: :nothing_remaining
  defp outcome_atom("no_throughput"), do: :no_throughput
end
