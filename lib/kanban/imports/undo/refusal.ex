defmodule Kanban.Imports.Undo.Refusal do
  @moduledoc """
  Refuses `Kanban.Imports.Undo` while a board it would delete is under an
  active legal hold, and keeps what was refused
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 13.7).

    * `check_holds/2` runs inside the undo's transaction, before it cancels a
      job, asks for a name or deletes anything. A hold placed after it is
      refused by the guard on each board's delete
      (`Kanban.LegalHolds.Enforcement.guard/2`), and by the database's own.
    * `refuse/4` runs once that transaction has rolled back, or what it
      writes would roll back too. It writes the `import_undo_refused` audit
      row and puts the refusal in the run's progress map, under
      `"undo_refused"`, with a fixed reason code and the time. The run stays
      `imported`, so the import can be undone once the hold is released. Like
      every refused delete, the undo also leaves
      `legal_hold_deletion_refused`, which names the board and its holds:
      `refuse/4` writes it for the check, with the holds the check found, as
      the guard does for a delete.
    * `last/1` reads the refusal back for the run's page. It says what
      happened then, not whether a hold is active now.
  """

  alias Kanban.Accounts.User
  alias Kanban.AuditLog
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Queries
  alias Kanban.Imports.Run
  alias Kanban.Imports.Undo.Changes
  alias Kanban.LegalHolds.Coverage
  alias Kanban.LegalHolds.Enforcement
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  @key "undo_refused"
  @legal_hold "legal_hold"

  @typedoc """
  What stopped the undo: `check_holds/2` found a board held, or the guard on a
  delete refused, and recorded, it.
  """
  @type reason :: {:held, Enforcement.refusal()} | :legal_hold

  @typedoc "Why the last refused undo of a run was refused, and when."
  @type t :: %{reason: :legal_hold, at: DateTime.t()}

  @doc """
  Refuses with `{:error, {:held, refusal}}` when a hold covers one of the
  boards `actor`'s undo of `run` deletes, whichever of the board, its
  workspace or its Organization the hold names. `refusal`, for `refuse/4`,
  names the first such board: see the moduledoc.
  """
  @spec check_holds(Run.t(), User.t()) :: :ok | {:error, {:held, Enforcement.refusal()}}
  def check_holds(%Run{} = run, %User{} = actor) do
    held = run |> Changes.boards() |> Enum.map(& &1.id) |> Coverage.held_board_ids()

    case Enum.sort(held) do
      [] -> :ok
      [board_id | _rest] -> {:error, {:held, board_id |> context(actor) |> Enforcement.refusal()}}
    end
  end

  @doc "What a refused delete of the board `board_id` by `actor` names."
  @spec context(pos_integer(), User.t()) :: Enforcement.context()
  def context(board_id, %User{id: user_id}),
    do: %{user_id: user_id, entity_type: :board, entity_id: board_id, board_id: board_id}

  @doc """
  Records that a legal hold refused `actor`'s undo of `run`, tells the run's
  page and returns `{:error, :legal_hold}`: see the moduledoc. A run that is
  no longer `imported` keeps its progress as it is; the audit rows are written
  all the same.
  """
  @spec refuse(reason(), Run.t(), User.t(), Workspace.t()) :: {:error, :legal_hold}
  def refuse({:held, refusal}, run, actor, workspace) do
    {:error, reason} = Enforcement.refuse_as(refusal)
    refuse(reason, run, actor, workspace)
  end

  def refuse(:legal_hold, %Run{} = run, %User{} = actor, %Workspace{} = workspace) do
    :ok =
      AuditLog.event(:import_undo_refused,
        user_id: actor.id,
        organization_id: workspace.organization_id,
        workspace_id: workspace.id,
        run_id: run.id,
        reason: @legal_hold
      )

    with {:ok, refused} <- Repo.transact(fn -> put_refusal(run) end), do: Fetch.broadcast(refused)

    {:error, :legal_hold}
  end

  @doc "The last refused undo of `run`, or nil when none was refused."
  @spec last(%{progress: map() | nil}) :: t() | nil
  def last(%{progress: %{@key => %{"reason" => @legal_hold, "at" => at}}}) when is_binary(at) do
    case DateTime.from_iso8601(at) do
      {:ok, refused_at, _offset} -> %{reason: :legal_hold, at: refused_at}
      {:error, _reason} -> nil
    end
  end

  def last(_run), do: nil

  # Under the run's lock, so no board's result written meanwhile is lost.
  defp put_refusal(run) do
    case Queries.lock_run(run.workspace_id, run.id) do
      %Run{status: :imported} = locked ->
        at = :second |> DateTime.utc_now() |> DateTime.to_iso8601()
        refusal = %{"reason" => @legal_hold, "at" => at}
        Queries.put_progress(locked, Map.put(locked.progress || %{}, @key, refusal))

      _moved_or_gone ->
        {:error, :stale}
    end
  end
end
