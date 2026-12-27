defmodule Kanban.Imports.Review do
  @moduledoc """
  The Rewrite page's reads and the person's marks on a drafted rewrite
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.6, 6A.7, 19 and
  21.2): the page view (`rewrite_page/3`, built by
  `Kanban.Imports.Review.View`), a **Reviewed** tick per Jira issue
  (`tick/5`), **Mark dropped** for an uncovered key or source id with a
  reason (`mark_dropped/6`), **Leave out** a task (`leave_out_task/5`),
  **Send back** with a note (`send_back/4`) and **Discard draft**
  (`discard_draft/3`). **Leave in Jira** is
  `Kanban.Imports.leave_rewrite_in_jira/5` and **Rebuild bundle**
  `Kanban.Imports.rebuild_rewrite/3`. Once the rewrite is signed off,
  **Retry files** (`retry_files/3`) copies the files still waiting for their
  tasks now rather than at the daily attempt.

  Only an org-admin acts: every action re-reads the caller's role at call
  time (`Kanban.Imports.reload/2`, then `Kanban.Imports.authorize/4` as
  `:sign_off`, the action `Kanban.Imports.Rewrite.edge/2` names for the
  decision), so `created_by_id` on a run grants nothing and someone demoted
  since the page opened is refused with an `import_action_refused` audit row.

  A mark is stored in the rewrite's `coverage` under `"review"`
  (`Kanban.Imports.Review.View.review/1`), so it belongs to the draft it was
  made on: a redraft replaces the coverage. Each action takes the rewrite
  the page loaded and, in one transaction, locks the row and refuses with
  `{:error, :stale}` unless it is still `drafted` with the same
  `draft_sha256` and `bundle_sha256`, so a mark is never put on a draft, or
  on the text of an issue, the person did not see
  (`retry_files/3`, which marks nothing, needs a signed-off one instead).
  Under the lock the marks are read again and the change is applied to
  them, so two org-admins ticking at once both keep their ticks. A change
  is broadcast on the run's topic (`Kanban.Imports.subscribe_run/2`) as
  `{:import_rewrite_updated, %{id: rewrite_id}}` once it commits.

  Send back moves the rewrite to `pending` with the note
  (`Kanban.Imports.Queries.transition_rewrite/3`, which keeps the draft) and
  writes the `import_rewrite_sent_back` audit row, whose `dropped_issues`
  (the Jira keys the person marked dropped) stays in the row and the log
  line and never reaches telemetry (`Kanban.AuditLog`), and emits
  `[:kanban, :import, :rewrite_decided]` (`Kanban.Imports.RewriteEvents`)
  once it commits. Discard draft makes the same move without the draft,
  writes `import_rewrite_draft_discarded` and emits the same event.

  Every key, id and reason is untrusted text: compared as strings and
  stored, never turned into an atom.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.ChangesetText
  alias Kanban.Imports
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Review.View
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.TaskFiles
  alias Kanban.Imports.RewriteEvents
  alias Kanban.Imports.Run
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @typedoc """
  Why an action was refused: a run error (`t:Kanban.Imports.run_error/0`:
  a refusal, `:invalid_transition`, or `:stale` when the rewrite moved, was
  redrafted or had its bundle built again since the page loaded it), a reason
  or note that is blank,
  too long or cannot be stored, or a key, id or task index the draft does
  not hold (`:unknown_target`).
  """
  @type error ::
          Imports.run_error()
          | :reason_required
          | :reason_too_long
          | :invalid_changes
          | :unknown_target

  @doc """
  The view of the rewrite `rewrite_id` of the run `run_id`
  (`Kanban.Imports.Review.View`), with the files a signed-off one has still
  to put on its tasks (`Kanban.Imports.Rewrite.TaskFiles.waiting/1`).
  `{:error, :not_found}` for anyone who
  cannot import into the scope's destination workspace
  (`Kanban.Imports.get_run/2`), or a rewrite that is not this run's. Writes
  nothing.
  """
  @spec rewrite_page(Scope.t() | nil, integer(), integer()) ::
          {:ok, View.t()} | {:error, :not_found}
  def rewrite_page(scope, run_id, rewrite_id)
      when is_integer(run_id) and is_integer(rewrite_id) do
    with {:ok, run} <- Imports.get_run(scope, run_id) do
      from(r in Rewrite, where: r.id == ^rewrite_id and r.run_id == ^run.id, preload: :board)
      |> Repo.one()
      |> case do
        %Rewrite{} = rewrite ->
          {:ok, %{View.build(rewrite, run) | waiting_files: TaskFiles.waiting(rewrite.id)}}

        nil ->
          {:error, :not_found}
      end
    end
  end

  @doc """
  Ticks the Jira issue `key` as reviewed (`reviewed?` true) or clears its
  tick, on the draft of `seen` (the view's rewrite). `key` must be an issue
  of the bundle (`:unknown_target`). Options: `:surface` (default
  `:context`).
  """
  @spec tick(Scope.t() | nil, Rewrite.t(), String.t(), boolean(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def tick(scope, %Rewrite{} = seen, key, reviewed?, opts \\ [])
      when is_binary(key) and is_boolean(reviewed?) do
    act(scope, seen, opts, fn locked, _actor, _workspace ->
      if key in item_keys(locked),
        do: put_review(locked, &toggle(&1, "ticks", key, reviewed?)),
        else: {:error, :unknown_target}
    end)
  end

  @doc """
  Marks the Jira issue `key` dropped (`id` nil), or one of its source ids
  (`id`), with `reason`, on the draft of `seen`. A dropped key or id counts
  as accounted for; marking the same key or id again replaces its reason.

  The reason is trimmed: blank gives `:reason_required`, over
  `Kanban.Imports.Paths.reason_max/0` characters `:reason_too_long`, text
  that cannot be stored `:invalid_changes`. `key` must be an issue of the
  bundle or one held out of it, and `id` one of that issue's source ids
  (`:unknown_target`). Options: `:surface` (default `:context`).
  """
  @spec mark_dropped(
          Scope.t() | nil,
          Rewrite.t(),
          String.t(),
          String.t() | nil,
          String.t() | nil,
          keyword()
        ) :: {:ok, Rewrite.t()} | {:error, error()}
  def mark_dropped(scope, %Rewrite{} = seen, key, id, reason, opts \\ [])
      when is_binary(key) and (is_binary(id) or is_nil(id)) do
    with {:ok, reason} <- text(reason) do
      act(scope, seen, opts, fn locked, _actor, _workspace ->
        if drop_target?(locked, key, id),
          do: put_review(locked, &put_drop(&1, key, id, reason)),
          else: {:error, :unknown_target}
      end)
    end
  end

  @doc """
  Leaves the task at `index` out of the draft (`left_out?` true) or puts it
  back, on the draft of `seen`. The draft itself is never changed, so its
  hash keeps naming what the agent sent; sign-off skips a task left out.
  `index` must be one of the draft's tasks (`:unknown_target`). Options:
  `:surface` (default `:context`).
  """
  @spec leave_out_task(Scope.t() | nil, Rewrite.t(), integer(), boolean(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def leave_out_task(scope, %Rewrite{} = seen, index, left_out?, opts \\ [])
      when is_integer(index) and is_boolean(left_out?) do
    act(scope, seen, opts, fn locked, _actor, _workspace ->
      if index in 0..(task_count(locked) - 1)//1,
        do: put_review(locked, &toggle(&1, "left_out", index, left_out?)),
        else: {:error, :unknown_target}
    end)
  end

  @doc """
  Sends the draft of `seen` back to the agent with `note`: the rewrite
  returns to `pending`, the draft and the person's marks are kept, and the
  next run of the command receives the note. The note is checked like a
  drop's reason. Writes the `import_rewrite_sent_back` audit row. Options:
  `:surface` (default `:context`).
  """
  @spec send_back(Scope.t() | nil, Rewrite.t(), String.t() | nil, keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def send_back(scope, %Rewrite{} = seen, note, opts \\ []) do
    with {:ok, note} <- text(note) do
      act(scope, seen, opts, fn locked, actor, workspace ->
        with {:ok, moved} <- Queries.transition_rewrite(locked, :pending, send_back_note: note) do
          :ok = audit_sent_back(moved, locked, workspace, actor)
          :ok = RewriteEvents.decided(locked, :sent_back)
          :ok = broadcast_updated(moved)
          {:ok, moved}
        end
      end)
    end
  end

  @doc """
  Deletes the draft of `seen`, with its coverage, the person's marks and the
  note of an earlier Send back: the rewrite returns to `pending` with its
  bundle as it is, for the agent to draft from the start. Writes the
  `import_rewrite_draft_discarded` audit row. Options: `:surface` (default
  `:context`).
  """
  @spec discard_draft(Scope.t() | nil, Rewrite.t(), keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def discard_draft(scope, %Rewrite{} = seen, opts \\ []) do
    act(scope, seen, opts, fn locked, actor, workspace ->
      with {:ok, moved} <- Queries.transition_rewrite(locked, :pending, discard_draft: true) do
        :ok = audit_discarded(moved, workspace, actor)
        :ok = RewriteEvents.decided(locked, :discarded)
        :ok = broadcast_updated(moved)
        {:ok, moved}
      end
    end)
  end

  @doc """
  Copies the files of `seen` that are not on all their tasks yet now
  (`Kanban.Imports.Rewrite.TaskFiles.retry/3`): those the board's plan or a
  limit refused are tried again under the plan and limits as they are then.
  The copying is a job's; a rewrite whose job still waits gets no second one.

  Returns `{:ok, count}` with how many files wait, 0 when none does, or a
  refusal, or `:stale` when the rewrite is not signed off, is gone, or its
  run was undone. Options: `:surface` (default `:context`).
  """
  @spec retry_files(Scope.t() | nil, Rewrite.t(), keyword()) ::
          {:ok, non_neg_integer()} | {:error, Imports.run_error()}
  def retry_files(scope, %Rewrite{id: id, run: %Run{} = run}, opts \\ []) do
    with {:ok, _actor, workspace} <- rights(scope, run, opts) do
      Repo.transact(fn -> TaskFiles.retry(workspace.id, run.id, id) end)
    end
  end

  # -- the shared steps ----------------------------------------------------------

  defp act(scope, %Rewrite{run: %Run{} = run} = seen, opts, fun) do
    with {:ok, actor, workspace} <- rights(scope, run, opts) do
      in_transaction(fn ->
        with {:ok, locked} <- lock(run, seen), do: fun.(locked, actor, workspace)
      end)
    end
  end

  @doc """
  The caller's rights to decide on a rewrite of `run`: the role is read again
  now (`Kanban.Imports.reload/2`) and checked as `:sign_off`, so someone
  demoted since the page opened is refused with an `import_action_refused`
  audit row. Returns `{:ok, user, workspace}` or `{:error, run_error}`.
  Options: `:surface` (default `:context`). Used here and by
  `Kanban.Imports.Rewrite.Writer`.
  """
  @spec rights(Scope.t() | nil, Run.t(), keyword()) ::
          {:ok, Kanban.Accounts.User.t(), Kanban.Workspaces.Workspace.t()}
          | {:error, Imports.run_error()}
  def rights(scope, %Run{} = run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :sign_off,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, fresh.user, workspace}
    end
  end

  @doc """
  The rewrite `seen` of `run` as it is now, locked `FOR UPDATE`, inside the
  caller's transaction: `{:ok, locked}` while it is still `drafted` with the
  `draft_sha256` and the `bundle_sha256` the person saw, else
  `{:error, :stale}` (it moved, was redrafted, its bundle was built again, or
  it is gone with its board). Used here and by
  `Kanban.Imports.Rewrite.Writer`.
  """
  @spec lock(Run.t(), Rewrite.t()) :: {:ok, Rewrite.t()} | {:error, :stale}
  def lock(%Run{id: run_id}, %Rewrite{id: id} = seen) do
    %Rewrite{draft_sha256: seen_draft, bundle_sha256: seen_bundle} = seen

    from(r in Rewrite, where: r.id == ^id and r.run_id == ^run_id, lock: "FOR UPDATE")
    |> Repo.one()
    |> case do
      %Rewrite{status: :drafted, draft_sha256: ^seen_draft, bundle_sha256: ^seen_bundle} = locked
      when is_binary(seen_draft) ->
        {:ok, locked}

      _moved ->
        {:error, :stale}
    end
  end

  defp put_review(%Rewrite{} = locked, fun) do
    coverage = if is_map(locked.coverage), do: locked.coverage, else: %{}
    coverage = Map.put(coverage, "review", fun.(View.review(coverage)))
    now = DateTime.utc_now(:second)

    {1, [updated]} =
      from(r in Rewrite, where: r.id == ^locked.id, select: r)
      |> Repo.update_all(set: [coverage: coverage, updated_at: now])

    :ok = broadcast_updated(updated)
    {:ok, updated}
  end

  defp toggle(review, list, value, true),
    do: Map.put(review, list, Enum.uniq(review[list] ++ [value]))

  defp toggle(review, list, value, false),
    do: Map.put(review, list, List.delete(review[list], value))

  defp put_drop(review, key, id, reason) do
    kept = Enum.reject(review["dropped"], &(is_map(&1) and &1["key"] == key and &1["id"] == id))
    Map.put(review, "dropped", kept ++ [%{"key" => key, "id" => id, "reason" => reason}])
  end

  defp text(value) when is_binary(value) do
    cond do
      not ChangesetText.storable?(value) -> {:error, :invalid_changes}
      not ChangesetText.visible?(value) -> {:error, :reason_required}
      true -> Paths.validate_reason(value)
    end
  end

  defp text(_value), do: {:error, :reason_required}

  # -- the draft and the bundle, under the lock ----------------------------------

  defp items(%Rewrite{bundle_json: json}) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, %{"items" => items} = bundle} when is_list(items) ->
        {Enum.filter(items, &is_map/1), held_out(bundle["held_out"])}

      _invalid ->
        {[], []}
    end
  end

  defp items(_rewrite), do: {[], []}

  defp held_out(keys) when is_list(keys), do: Enum.filter(keys, &is_binary/1)
  defp held_out(_keys), do: []

  defp item_keys(rewrite) do
    {items, _held_out} = items(rewrite)
    for %{"key" => key} <- items, is_binary(key), do: key
  end

  defp drop_target?(rewrite, key, nil) do
    {items, held_out} = items(rewrite)
    key in held_out or Enum.any?(items, &(&1["key"] == key))
  end

  defp drop_target?(rewrite, key, id) do
    {items, _held_out} = items(rewrite)

    case Enum.find(items, &(&1["key"] == key)) do
      nil -> false
      item -> id in source_ids(item)
    end
  end

  # The ids of an issue's description and comment paragraphs.
  defp source_ids(item) do
    description = for %{"id" => id} <- List.wrap(item["description"]), do: id

    comments =
      for %{"paragraphs" => paragraphs} <- List.wrap(item["comments"]),
          %{"id" => id} <- List.wrap(paragraphs),
          do: id

    description ++ comments
  end

  defp task_count(%Rewrite{draft: %{"tasks" => tasks}}) when is_list(tasks), do: length(tasks)
  defp task_count(_rewrite), do: 0

  # -- audit and broadcast -------------------------------------------------------

  defp audit_sent_back(moved, locked, workspace, actor) do
    dropped = View.review(locked.coverage)["dropped"]

    AuditLog.event(:import_rewrite_sent_back,
      user_id: actor.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: moved.run_id,
      rewrite_id: moved.id,
      dropped_count: length(dropped),
      dropped_issues: dropped |> Enum.map(& &1["key"]) |> Enum.uniq()
    )
  end

  defp audit_discarded(moved, workspace, actor) do
    AuditLog.event(:import_rewrite_draft_discarded,
      user_id: actor.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: moved.run_id,
      rewrite_id: moved.id
    )
  end

  @doc """
  Broadcasts `{:import_rewrite_updated, %{id: id}}` for `rewrite` on its
  run's topic, held back until the enclosing `Kanban.Telemetry.AfterCommit`
  transaction commits. Called here, when an agent's draft is stored
  (`Kanban.Imports.RewriteDrafts`) and when a bundle is built again
  (`Kanban.Imports.Rebuild`), so an open Rewrite page loads it again.
  """
  @spec broadcast_updated(Rewrite.t()) :: :ok
  def broadcast_updated(%Rewrite{id: id, run_id: run_id}) do
    AfterCommit.defer(fn ->
      Phoenix.PubSub.broadcast(
        Kanban.PubSub,
        Fetch.topic(run_id),
        {:import_rewrite_updated, %{id: id}}
      )
    end)
  end

  # Audit telemetry and broadcasts wait for the commit, so a rolled-back
  # action emits nothing.
  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)
end
