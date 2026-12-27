defmodule Kanban.Imports.Writer do
  @moduledoc """
  Writes one destination board of a Jira import run in one transaction
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 13.1, 16.3, 16.4 and
  16.5): the board lands whole or not at all, and quietly.

  `write_board/3` maps the run exactly as the preview did
  (`Kanban.Imports.Planner.map_run/2`), keeps what goes on the board
  (`Kanban.Imports.Writer.BoardPlan`), then writes, in this order:

    1. nothing at all when the run already wrote this container: an
       `import_run_boards` row for `(run_id, container_key)` means an earlier
       attempt committed, so a retry returns `{:ok, :already_written}`;
    2. the board, its owner and its five columns
       (`Kanban.Boards.build_ai_optimized_silently/3`), refused with
       `:workspace_refused` when the destination workspace was archived or
       left since the run started;
    3. the `import_run_boards` row, unique on `(run_id, container_key)`, so a
       second write of the same container that got past step 1 (a
       concurrent one) fails here, rolls back and also returns
       `{:ok, :already_written}` (`board_id` is required, so the row cannot
       come before the board);
    4. each matched assignee as a member of the board, checked again
       (`Kanban.Imports.Writer.Assignees`), and on the row of step 3 the issues
       whose Jira assignee is nobody here; then the column locks, then the
       board's identifier lock, the order `Kanban.Tasks.GoalCreation` takes them
       in;
    5. labels; then every goal and task's identifier, pre-generated (`G`,
       `W`, `D`) before any is inserted, so each task's dependencies are
       known as identifiers once the run's cycles are broken as the preview
       said; goals in the column their children place them in, with their
       own status; tasks under their goal, with those dependencies; each
       assigned to its Jira assignee when that person was added in step 4;
       `:blocked` where an open task waits on unfinished work; every row
       validated by the task changeset, dependencies included, then
       inserted in chunks of 500 (`Kanban.Imports.Writer.Rows`), an issue
       closed as won't do or cancelled already archived; then each duplicate
       of another task on this board archived as one, now that both have an
       id (`Kanban.Imports.Writer.Duplicates`);
    6. the task labels, each validated by `Kanban.Labels.TaskLabel.changeset/2`;
    7. the comments, oldest first, restricted ones skipped and counted
       (`Kanban.Imports.Writer.Comments`);
    8. the history rows, with no actor (decision 20): each creation, each
       status change that crosses a column and each priority change that
       maps to another Stride priority (`Kanban.Imports.Writer.History`);
    9. one import link per goal and task, with its field snapshot
       (`Kanban.Imports.Writer.Links`);
   10. one `import_rewrites` row per epic or no-epic group of the board's
       project with not-started work (`BoardPlan` `rewrites`): in
       `preparing`, under the goal this board wrote for the epic when there
       is one; or in `left_in_jira` for a group left in Jira on the
       **Rewrite or import** page, with its reason, who chose it and when,
       and its `import_rewrite_left_in_jira` audit row, written with the
       user who chose it (section 21.2). The bundles are built after
       commit, by `Kanban.Imports.Rewrite.Freeze`.

  Every goal and task is created by the importing user with
  `created_via: :import`. Tasks, comments and history rows keep their Jira
  times as `inserted_at` (section 14.6), and a done goal or task its Jira
  completion time as `completed_at`. One written archived gets the import time
  as `archived_at`, which archived task retention counts from. A task in
  progress or done gets `claimed_at` from the issue's first move into an
  *In Progress* status, and none when it never moved into one; no task gets a
  `claim_expires_at` (decision 23). A task in Review gets
  `review_requested_at` at the import time.
  `Kanban.Tasks.GoalPlacement` is not called, and no
  broadcaster, notification, email, push, webhook, WIP-limit or review
  decision code runs inside the transaction. After commit,
  `announce_written_board/2` sends the board and column telemetry, the
  access signal and one board reload, and the audit rows' telemetry goes
  out (`Kanban.Telemetry.AfterCommit`). A rollback announces nothing.

  Attachments are copied after commit, by
  `Kanban.Imports.Workers.AttachmentWorker`.
  """

  import Ecto.Query, only: [from: 2]

  alias Ecto.Multi
  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Boards
  alias Kanban.Boards.Board
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.RunBoard
  alias Kanban.Imports.Staging
  alias Kanban.Imports.Writer.Assignees
  alias Kanban.Imports.Writer.BoardPlan
  alias Kanban.Imports.Writer.Comments
  alias Kanban.Imports.Writer.Duplicates
  alias Kanban.Imports.Writer.History
  alias Kanban.Imports.Writer.Links
  alias Kanban.Imports.Writer.Rows
  alias Kanban.Repo
  alias Kanban.Tasks.ColumnLocks
  alias Kanban.Tasks.Identifiers
  alias Kanban.Telemetry.AfterCommit

  @typedoc "What a board's write wrote."
  @type summary :: %{
          board: Board.t(),
          run_board: RunBoard.t(),
          goals: non_neg_integer(),
          tasks: non_neg_integer(),
          labels: non_neg_integer(),
          dependencies: non_neg_integer(),
          comments: non_neg_integer(),
          skipped_comments: %{restricted: non_neg_integer(), empty: non_neg_integer()},
          shortened_comments: non_neg_integer(),
          history: non_neg_integer(),
          links: non_neg_integer(),
          rewrites: non_neg_integer()
        }

  @typedoc """
  Why a board was not written. An `:invalid_row` carries the step, the
  issue key or label name, and the changeset, which can hold Jira text:
  keep only the step in a stored error.
  """
  @type reason ::
          :workspace_refused
          | :connection_missing
          | :not_importable
          | :nothing_to_write
          | {:invalid_row, atom(), String.t() | nil, Ecto.Changeset.t()}

  @typedoc "The connection's source and site, all a link needs of it."
  @type source :: %{source: atom(), site_url: String.t()}

  @doc """
  Writes the board for `container_key` (a Jira project key) of `run`, as
  `actor`, the user who imports. See the module documentation for what is
  written and in what order.

  Returns `{:ok, summary}`, `{:ok, :already_written}` when this run already
  wrote the container, or `{:error, reason}` with nothing written.
  """
  @spec write_board(Run.t(), String.t(), User.t()) ::
          {:ok, summary()} | {:ok, :already_written} | {:error, reason()}
  def write_board(%Run{} = run, container_key, %User{} = actor) when is_binary(container_key) do
    if written?(Repo, run, container_key),
      do: {:ok, :already_written},
      else: plan_and_write(run, container_key, actor)
  end

  defp plan_and_write(run, container_key, actor) do
    staged = Staging.plan_items(run)
    mapped = Planner.map_run(run, staged)

    with {:ok, source} <- source(run),
         {:ok, plan} <- BoardPlan.build(mapped, container_key, epic_ids(staged)) do
      write_plan(run, plan, source, actor)
    end
  end

  @doc """
  Writes a board `plan` of `run` in one transaction, as `write_board/3`
  does once it has the plan, and announces it after commit. `source` is
  the run's connection source and site.
  """
  @spec write_plan(Run.t(), BoardPlan.t(), source(), User.t()) ::
          {:ok, summary()} | {:ok, :already_written} | {:error, reason()}
  def write_plan(%Run{} = run, %BoardPlan{} = plan, source, %User{} = actor) do
    # Matched before the transaction, checked again inside it.
    matches = Assignees.match(plan, run, actor)
    multi = multi(run, Duplicates.name_originals(plan, run), source, {actor, matches})

    # The audit rows' telemetry waits for the commit.
    fn -> Repo.transact(multi, timeout: :infinity) end
    |> AfterCommit.after_commit()
    |> finish(plan, actor)
  end

  @doc """
  Announces a board `write_plan/4` wrote, once its transaction has
  committed: the board and column telemetry and the access signal
  (`Kanban.Boards.announce_silently_built_board/2`), then one reload of the
  board, `{Kanban.Columns, :columns_changed, board_id}` on `"board:<id>"`.
  Returns `:ok`.
  """
  @spec announce_written_board(%{board: Board.t(), columns: list()}, User.t()) :: :ok
  def announce_written_board(%{board: board, columns: columns}, %User{} = actor) do
    Boards.announce_silently_built_board(%{board: board, columns: columns}, actor)

    Phoenix.PubSub.broadcast(
      Kanban.PubSub,
      "board:#{board.id}",
      {Kanban.Columns, :columns_changed, board.id}
    )
  end

  # -- before the transaction ------------------------------------------------

  defp written?(repo, %Run{id: run_id}, container_key) do
    from(b in RunBoard, where: b.run_id == ^run_id and b.container_key == ^container_key)
    |> repo.exists?()
  end

  # The connection's source and site only; its credential is never loaded.
  defp source(%Run{connection_id: nil}), do: {:error, :connection_missing}

  defp source(%Run{connection_id: id}) do
    from(c in Connection, where: c.id == ^id, select: %{source: c.source, site_url: c.site_url})
    |> Repo.one()
    |> case do
      %{site_url: site} = source when is_binary(site) -> {:ok, source}
      _missing -> {:error, :connection_missing}
    end
  end

  # Each staged epic's key to its Jira id.
  defp epic_ids(staged) do
    for %{key: key, external_id: id, data: %{"kind" => "epic"}} <- staged,
        is_binary(key) and is_binary(id),
        into: %{},
        do: {key, id}
  end

  # -- the transaction -------------------------------------------------------

  # The steps after the board, in the order they run.
  @steps [:run_board, :assignees, :unassigned, :locks, :labels, :identifiers, :goals, :tasks] ++
           [:duplicates, :task_labels, :comments, :history, :links, :rewrites]

  # The steps share `ctx`: the run, the plan, the connection source, the
  # actor, the matched assignees and the time of the write.
  defp multi(run, plan, source, {actor, matches}) do
    now = DateTime.utc_now(:second)
    ctx = %{run: run, plan: plan, source: source, actor: actor, matches: matches, now: now}
    board = Boards.build_ai_optimized_silently(actor, run.workspace_id, %{name: plan.board_name})

    Enum.reduce(@steps, board, fn step, multi ->
      Multi.run(multi, step, &run_step(step, &1, &2, ctx))
    end)
  end

  defp run_step(:run_board, repo, changes, ctx), do: insert_run_board(repo, changes, ctx)

  defp run_step(:assignees, repo, %{board: board}, ctx),
    do: Assignees.add_to_board(repo, board.id, ctx.matches, ctx.actor.id)

  defp run_step(:unassigned, repo, %{run_board: run_board, assignees: user_ids}, ctx),
    do: Assignees.record_unassigned(repo, run_board, entries(ctx.plan), user_ids)

  defp run_step(:locks, _repo, changes, _ctx), do: lock_columns(changes)
  defp run_step(:labels, repo, changes, ctx), do: insert_labels(repo, changes, ctx)
  defp run_step(:identifiers, _repo, changes, ctx), do: identifiers(changes, ctx)

  defp run_step(:goals, repo, changes, ctx),
    do: insert_entries(repo, changes, ctx.plan.goals, ctx)

  defp run_step(:tasks, repo, changes, ctx),
    do: insert_entries(repo, changes, ctx.plan.tasks, ctx)

  defp run_step(:duplicates, repo, changes, ctx),
    do: Duplicates.archive_duplicates(repo, entries(ctx.plan), task_ids(changes, ctx), ctx.now)

  defp run_step(:task_labels, repo, changes, ctx), do: insert_task_labels(repo, changes, ctx)

  defp run_step(:comments, repo, changes, ctx),
    do: Comments.insert_comments(repo, entries(ctx.plan), task_ids(changes, ctx), ctx.now)

  defp run_step(:history, repo, changes, ctx),
    do: History.insert_history(repo, entries(ctx.plan), task_ids(changes, ctx), ctx.now)

  defp run_step(:links, repo, changes, ctx), do: insert_links(repo, changes, ctx)
  defp run_step(:rewrites, repo, changes, ctx), do: insert_rewrites(repo, changes, ctx)

  defp insert_run_board(repo, %{board: board}, ctx) do
    %RunBoard{run_id: ctx.run.id, board_id: board.id}
    |> RunBoard.changeset(%{container_key: ctx.plan.container_key, status: :written})
    |> repo.insert()
  end

  # The column locks first, then (in identifiers/3) the board's identifier
  # lock: the order Kanban.Tasks.GoalCreation takes them in.
  defp lock_columns(%{board: board}), do: {:ok, ColumnLocks.lock_board_columns(board.id)}

  defp insert_labels(repo, %{board: board}, ctx),
    do: Rows.insert_labels(repo, board.id, ctx.plan.labels)

  # One call for every goal and task, so W, D and G each run on from the
  # board's highest, in plan order, under the board's identifier lock.
  defp identifiers(%{board: board}, ctx) do
    entries = entries(ctx.plan)
    types = Enum.map(entries, &%{type: &1.attrs.type})
    ids = Identifiers.pregenerate_task_identifiers(board.id, types)

    {:ok, entries |> Enum.map(& &1.external_id) |> Enum.zip(ids) |> Map.new()}
  end

  defp insert_entries(repo, changes, entries, ctx) do
    columns = Map.new(changes.columns, &{&1.name, &1})

    Rows.insert_tasks(
      repo,
      entries,
      &Map.fetch!(columns, &1.column),
      &row_context(&1, changes, ctx)
    )
  end

  defp row_context(entry, changes, ctx) do
    %{
      identifier: Map.fetch!(changes.identifiers, entry.external_id),
      parent_id: parent_id(entry, changes.identifiers, Map.get(changes, :goals, %{})),
      dependencies: dependencies(entry, changes.identifiers, ctx.plan),
      actor_id: ctx.actor.id,
      assignee_id: Assignees.user_id(entry, changes.assignees),
      now: ctx.now
    }
  end

  # The identifiers of the tasks `entry` waits on.
  defp dependencies(entry, identifiers, plan) do
    plan.dependencies
    |> Map.get(entry.external_id, [])
    |> Enum.map(&Map.fetch!(identifiers, &1))
  end

  defp entries(plan), do: plan.goals ++ plan.tasks

  defp parent_id(%{goal_external_id: nil}, _identifiers, _goal_ids), do: nil

  defp parent_id(%{goal_external_id: goal_id}, identifiers, goal_ids),
    do: Map.fetch!(goal_ids, Map.fetch!(identifiers, goal_id))

  defp insert_task_labels(repo, changes, ctx) do
    pairs =
      for entry <- entries(ctx.plan),
          task_id = task_id(changes, entry.external_id),
          key <- entry.label_keys,
          do: {task_id, Map.fetch!(changes.labels, key)}

    Rows.insert_task_labels(repo, pairs, ctx.now)
  end

  defp insert_links(repo, changes, ctx) do
    entries = entries(ctx.plan)

    Links.insert_links(repo, entries, %{
      board_id: changes.board.id,
      run_id: ctx.run.id,
      source: ctx.source.source,
      source_site: ctx.source.site_url,
      task_ids: task_ids(changes, ctx),
      label_names: label_names(entries, ctx.plan.labels),
      comment_ids: changes.comments.ids,
      now: ctx.now
    })
  end

  # One rewrite row per group; see the moduledoc (step 10).
  defp insert_rewrites(repo, changes, ctx) do
    choosers = existing_users(repo, ctx.plan.rewrites)

    Enum.reduce_while(ctx.plan.rewrites, {:ok, 0}, fn spec, {:ok, count} ->
      case insert_rewrite(repo, spec, changes, Map.put(ctx, :choosers, choosers)) do
        {:ok, _rewrite} -> {:cont, {:ok, count + 1}}
        {:error, changeset} -> {:halt, {:error, {:invalid_row, spec.group_key, changeset}}}
      end
    end)
  end

  defp insert_rewrite(repo, %{left_in_jira: nil} = spec, changes, ctx) do
    %Rewrite{
      run_id: ctx.run.id,
      board_id: changes.board.id,
      goal_id: goal_id(changes, spec.epic_external_id)
    }
    |> Rewrite.create_changeset(group_attrs(spec))
    |> repo.insert()
  end

  defp insert_rewrite(repo, %{left_in_jira: left} = spec, changes, ctx) do
    by_id = if MapSet.member?(ctx.choosers, left.by_id), do: left.by_id

    attrs =
      spec
      |> group_attrs()
      |> Map.merge(%{left_in_jira_reason: left.reason, left_in_jira_at: left.at || ctx.now})

    with {:ok, rewrite} <-
           %Rewrite{run_id: ctx.run.id, board_id: changes.board.id, left_in_jira_by_id: by_id}
           |> Rewrite.left_in_jira_changeset(attrs)
           |> repo.insert() do
      :ok = audit_left(rewrite, changes.workspace)
      {:ok, rewrite}
    end
  end

  # Written with the user who chose Leave in Jira on the Rewrite or import page.
  defp audit_left(%Rewrite{} = rewrite, workspace) do
    AuditLog.event(:import_rewrite_left_in_jira,
      user_id: rewrite.left_in_jira_by_id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: rewrite.run_id,
      rewrite_id: rewrite.id,
      left_in_jira_reason: rewrite.left_in_jira_reason
    )
  end

  defp group_attrs(spec) do
    %{
      group_key: spec.group_key,
      round: 1,
      epic_external_id: spec.epic_external_id,
      epic_external_key: spec.epic_key
    }
  end

  # The goal this board wrote for the epic, or nil: a no-epic group, an
  # epic with nothing imported, or a goal placed on another board.
  defp goal_id(_changes, nil), do: nil

  defp goal_id(changes, epic_external_id) do
    case Map.fetch(changes.identifiers, epic_external_id) do
      {:ok, identifier} -> Map.get(changes.goals, identifier)
      :error -> nil
    end
  end

  # The ids of the people who chose Leave in Jira that still exist: one
  # deleted since is recorded as nobody, rather than failing the board.
  defp existing_users(repo, rewrites) do
    ids = for %{left_in_jira: %{by_id: id}} <- rewrites, is_integer(id), uniq: true, do: id

    case ids do
      [] -> MapSet.new()
      ids -> from(u in User, where: u.id in ^ids, select: u.id) |> repo.all() |> MapSet.new()
    end
  end

  # Each goal and task's external id to the id of the task written for it.
  defp task_ids(changes, ctx),
    do: ctx.plan |> entries() |> Map.new(&{&1.external_id, task_id(changes, &1.external_id)})

  # Each entry's external id to the label names it was written with.
  defp label_names(entries, labels) do
    names = Map.new(labels, &{&1.key, &1.name})
    Map.new(entries, &{&1.external_id, Enum.map(&1.label_keys, fn key -> names[key] end)})
  end

  defp task_id(changes, external_id) do
    identifier = Map.fetch!(changes.identifiers, external_id)
    Map.get(changes.goals, identifier) || Map.fetch!(changes.tasks, identifier)
  end

  # -- after the transaction -------------------------------------------------

  defp finish({:ok, changes}, plan, actor) do
    announce_written_board(changes, actor)

    {:ok,
     %{
       board: changes.board,
       run_board: changes.unassigned,
       goals: map_size(changes.goals),
       tasks: map_size(changes.tasks),
       labels: map_size(changes.labels),
       dependencies: map_size(plan.dependencies),
       comments: changes.comments.written,
       skipped_comments: Map.take(changes.comments, [:restricted, :empty]),
       shortened_comments: changes.comments.shortened,
       history: changes.history,
       links: changes.links,
       rewrites: changes.rewrites
     }}
  end

  # Another write of the same container committed first.
  defp finish({:error, :run_board, %Ecto.Changeset{errors: [{:container_key, _} | _]}, _}, _, _),
    do: {:ok, :already_written}

  defp finish({:error, :workspace, :workspace_refused, _changes}, _plan, _actor),
    do: {:error, :workspace_refused}

  defp finish({:error, step, {:invalid_row, key, changeset}, _changes}, _plan, _actor),
    do: {:error, {:invalid_row, step, key, changeset}}

  defp finish({:error, step, %Ecto.Changeset{} = changeset, _changes}, _plan, _actor),
    do: {:error, {:invalid_row, step, nil, changeset}}
end
