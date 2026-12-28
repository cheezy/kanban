defmodule Kanban.Imports.Rewrites do
  @moduledoc """
  The rewrites of an imported run, as the run page lists and acts on them
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4, 6A.2, 18 and 21.2).

  `list_rewrites/3` lists a run's rewrites with what the page shows: the
  state, whether the mapping has changed since its bundle was built
  (`Kanban.Imports.Rewrite.rebuild_needed?/3`), whether **Rebuild bundle** and
  **Discard draft** are offered, the version of the draft and bundle they would
  act on, the board, the epic, and the not-started keys a Leave in Jira
  confirmation names. It reads only those columns, never the bundle, the
  draft or a reason, and reads the run's staging only for groups the caller
  does not already hold.

  `leave_rewrite_in_jira/5` leaves a `pending` or `drafted` rewrite's epic in
  Jira. It re-reads the caller's org-admin role at call time
  (`Kanban.Imports.reload/2`, then `Kanban.Imports.authorize/4` as
  `:sign_off`, the action `Kanban.Imports.Rewrite.edge/2` names for the move),
  so `created_by_id` on the run grants nothing and someone demoted since the
  page opened is refused with an `import_action_refused` audit row. The move
  is the compare-and-set of `Kanban.Imports.Queries.transition_rewrite/3`,
  which clears the bundle, the draft and the coverage in the same update. The
  same transaction locks the files' uploaders before the move
  (`Kanban.Imports.AccountLocks`), writes the `import_rewrite_left_in_jira`
  audit row, whose `left_in_jira_reason` stays in the row and never reaches
  telemetry (`Kanban.AuditLog`), deletes the source files the rewrite holds,
  whose blobs go with them (`Kanban.Attachments.BlobDeletion`), and once it
  commits emits `[:kanban, :import, :rewrite_decided]`
  (`Kanban.Imports.RewriteEvents`) and tells the open pages of the run
  (`Kanban.Imports.Review.broadcast_updated/1`).

  The epic keys and titles come from untrusted Jira text: they are shown,
  compared as strings and never turned into atoms.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.Boards.Board
  alias Kanban.Imports
  alias Kanban.Imports.AccountLocks
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rebuild
  alias Kanban.Imports.Review
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.KeptDraft
  alias Kanban.Imports.RewriteEvents
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Run
  alias Kanban.Imports.Staging
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @typedoc """
  What the run page shows of one rewrite. `rebuildable` and `discardable` say
  whether **Rebuild bundle** and **Discard draft** are offered; the two hashes
  are the version of the draft and bundle an action on the row is about.
  """
  @type view :: %{
          id: integer(),
          status: Rewrite.status(),
          rebuild_needed: boolean(),
          rebuildable: boolean(),
          discardable: boolean(),
          stale: boolean(),
          draft_sha256: String.t() | nil,
          bundle_sha256: String.t() | nil,
          group_key: String.t(),
          epic_key: String.t() | nil,
          epic_title: String.t() | nil,
          project: String.t() | nil,
          board_id: integer(),
          board_name: String.t(),
          not_started: [String.t()]
        }

  @typedoc """
  Why a rewrite was not left in Jira: a run error (`t:Kanban.Imports.run_error/0`:
  a refusal, `:invalid_transition` for a rewrite that is `preparing` or
  final, `:stale` when it moved first), a reason that is blank or too long,
  a reason that cannot be stored, or a rewrite that is not this run's.
  """
  @type error ::
          Imports.run_error()
          | :reason_required
          | :reason_too_long
          | :invalid_changes
          | :not_found

  @typedoc """
  What the run's staging says of one group: the epic's title, the project
  and the not-started keys, as the run's mapping of `mapping_version` places
  them. Staging does not change once the run is fetched, so a caller keeps
  these and passes them back.
  """
  @type group :: %{
          epic_title: String.t() | nil,
          project: String.t() | nil,
          not_started: [String.t()],
          mapping_version: non_neg_integer()
        }

  @doc """
  The rewrites of the run `run_id`, by board and then in creation order,
  with the `groups` their details came from. `known` holds groups a caller
  already has (from an earlier call): the run's staging is read only when a
  rewrite's group is not among them, so a page that reloads its rewrites on
  every run broadcast reads staging once, and again only when a new group
  appears or the run's mapping has changed, which can move an issue from one
  list to another. A group no longer in staging (purged) gets its project from its
  key and no keys. `{:error, :not_found}` for anyone who cannot import into
  the scope's destination workspace (`Kanban.Imports.get_run/2`). Writes
  nothing.
  """
  @spec list_rewrites(Scope.t() | nil, integer(), %{String.t() => group()}) ::
          {:ok, %{rewrites: [view()], groups: %{String.t() => group()}}} | {:error, :not_found}
  def list_rewrites(scope, run_id, known \\ %{}) when is_integer(run_id) and is_map(known) do
    with {:ok, run} <- Imports.get_run(scope, run_id) do
      rewrites = rewrites(run)
      groups = groups(rewrites, run, known)
      {:ok, %{rewrites: Enum.map(rewrites, &Map.merge(&1, groups[&1.group_key])), groups: groups}}
    end
  end

  defp rewrites(%Run{id: run_id} = run) do
    from(r in Rewrite,
      join: b in Board,
      on: b.id == r.board_id,
      where: r.run_id == ^run_id,
      order_by: [asc: r.board_id, asc: r.id],
      select: %{
        id: r.id,
        status: r.status,
        bundle_mapping_version: r.bundle_mapping_version,
        stale: r.stale,
        draft_sha256: r.draft_sha256,
        bundle_sha256: r.bundle_sha256,
        group_key: r.group_key,
        epic_key: r.epic_external_key,
        board_id: r.board_id,
        board_name: b.name
      }
    )
    |> Repo.all()
    |> Enum.map(&put_offers(&1, run))
  end

  # A bundle is built again only for a changed mapping, and both actions are
  # offered only in a run that has not failed or been undone.
  defp put_offers(rewrite, %Run{status: status, mapping_version: run_version}) do
    {bundle_version, rewrite} = Map.pop!(rewrite, :bundle_mapping_version)
    needed? = Rewrite.rebuild_needed?(rewrite.status, bundle_version, run_version)
    open? = Rebuild.run_open?(status)

    Map.merge(rewrite, %{
      rebuild_needed: needed?,
      rebuildable: needed? and open?,
      discardable: rewrite.status == :drafted and is_binary(rewrite.draft_sha256) and open?
    })
  end

  # Every rewrite's group: from `known` when it is there and of the run's
  # mapping, the others from the run's staging, read once.
  defp groups(rewrites, %Run{mapping_version: version} = run, known) do
    known = Map.filter(known, fn {_key, group} -> group.mapping_version == version end)

    case Enum.reject(rewrites, &Map.has_key?(known, &1.group_key)) do
      [] -> known
      missing -> Map.merge(known, staged_groups(missing, run))
    end
  end

  defp staged_groups(rewrites, run) do
    rows = run |> Paths.split_rows(Staging.split_items(run)) |> Map.new(&{&1.id, &1})

    Map.new(rewrites, fn %{group_key: key} = rewrite ->
      group = rows |> Map.get(key) |> group(rewrite)
      {key, Map.put(group, :mapping_version, run.mapping_version)}
    end)
  end

  defp group(nil, rewrite), do: %{epic_title: nil, project: project(rewrite), not_started: []}

  defp group(row, _rewrite),
    do: %{epic_title: row.epic_title, project: row.project, not_started: row.rewrite}

  defp project(%{group_key: "no_epic:" <> project}), do: project
  defp project(%{epic_key: key}) when is_binary(key), do: key |> String.split("-") |> hd()
  defp project(_rewrite), do: nil

  @doc """
  Leaves the epic of the rewrite `rewrite_id` of `run` in Jira, with
  `reason`; see the moduledoc.

  Checked in this order: the caller's role (`:sign_off`), the reason
  (trimmed; blank gives `:reason_required`, over
  `Kanban.Imports.Paths.reason_max/0` characters `:reason_too_long`), then,
  in one transaction, the rewrite (`:not_found` unless it is this run's, in
  the caller's workspace) and the move (`:invalid_transition` from
  `preparing`, `signed_off` or `left_in_jira`; `:stale` when it moved
  first). Options: `:surface` (default `:context`).
  """
  @spec leave_rewrite_in_jira(Scope.t() | nil, Run.t(), integer(), String.t() | nil, keyword()) ::
          {:ok, Rewrite.t()} | {:error, error()}
  def leave_rewrite_in_jira(scope, %Run{} = run, rewrite_id, reason, opts \\ [])
      when is_integer(rewrite_id) do
    with {:ok, actor, workspace} <- rights(scope, run, opts),
         {:ok, reason} <- Paths.validate_reason(reason) do
      in_transaction(fn -> leave(run, workspace, rewrite_id, reason, actor) end)
    end
  end

  defp leave(run, workspace, rewrite_id, reason, actor) do
    with {:ok, rewrite} <- fetch_rewrite(run, workspace, rewrite_id),
         :ok <- AccountLocks.lock(workspace, from(r in Rewrite, where: r.id == ^rewrite.id)),
         {:ok, left} <- to_left(rewrite, reason, actor) do
      :ok = audit_left(left, run, workspace, actor)
      :ok = delete_files(left)
      :ok = RewriteEvents.decided(rewrite, :left_in_jira)
      :ok = Review.broadcast_updated(left)
      {:ok, left}
    end
  end

  # The bundle goes in the move, so the keys it held out are kept apart from it.
  defp to_left(rewrite, reason, actor) do
    Queries.transition_rewrite(rewrite, :left_in_jira,
      left_in_jira_reason: reason,
      held_out_keys: KeptDraft.ever_held_out(rewrite),
      by: actor
    )
  end

  # The rewrite takes no more files, because its bundle was frozen before it
  # could be left. The trigger on the table queues each blob for removal
  # (Kanban.Attachments.BlobDeletion), in this transaction, so a rolled-back
  # move keeps the files.
  defp delete_files(%Rewrite{id: rewrite_id}) do
    from(f in RewriteFile, where: f.rewrite_id == ^rewrite_id) |> Repo.delete_all()
    :ok
  end

  defp audit_left(left, run, workspace, actor) do
    AuditLog.event(:import_rewrite_left_in_jira,
      user_id: actor.id,
      organization_id: workspace.organization_id,
      workspace_id: workspace.id,
      run_id: run.id,
      rewrite_id: left.id,
      left_in_jira_reason: left.left_in_jira_reason
    )
  end

  defp fetch_rewrite(%Run{id: run_id}, workspace, rewrite_id) do
    from(r in Rewrite,
      join: run in Run,
      on: run.id == r.run_id,
      where: r.id == ^rewrite_id and r.run_id == ^run_id and run.workspace_id == ^workspace.id
    )
    |> Repo.one()
    |> case do
      %Rewrite{} = rewrite -> {:ok, rewrite}
      nil -> {:error, :not_found}
    end
  end

  defp rights(scope, run, opts) do
    with {:ok, fresh, workspace} <- Imports.reload(scope, run.workspace_id),
         :ok <-
           Imports.authorize(fresh, workspace, :sign_off,
             surface: Keyword.get(opts, :surface, :context),
             run_id: run.id
           ) do
      {:ok, fresh.user, workspace}
    end
  end

  # Audit telemetry waits for the commit, so a rolled-back move emits nothing.
  defp in_transaction(fun), do: AfterCommit.after_commit(fn -> Repo.transact(fun) end)
end
