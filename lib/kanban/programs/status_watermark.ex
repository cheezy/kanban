defmodule Kanban.Programs.StatusWatermark do
  @moduledoc """
  The program-status sweeper's watermark: the last status
  `Kanban.Notifications.TargetStatusWorker` observed for each program, so a
  change is noticed (and its owner notified) once.

  It mirrors `Kanban.Targets.StatusWatermark`, and the sweeper decides what
  to do with that module's functions, for a changed status and for a changed time
  zone, so programs and targets notify on the same moves. The watermark is not a
  status source: every read path keeps deriving a program's status with
  `Kanban.Programs.list_programs_with_status/2`, and only the sweeper reads
  `last_notified_status`.

  Exposed through the `Kanban.Programs` facade via `defdelegate` for
  `list_active_program_owners/0`, `list_active_programs_owned_by/2`,
  `record_observed_status/3` and `confirm_observed_status/2`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets
  alias Kanban.Targets.Status

  @doc """
  Returns the owners of every active (unarchived) program, ordered by id.
  Reads across all users without a scope, so it is for the sweeper only.
  """
  @spec list_active_program_owners() :: [User.t()]
  def list_active_program_owners do
    owner_ids =
      from p in Program,
        where: is_nil(p.archived_at) and not is_nil(p.owner_id),
        select: p.owner_id

    User
    |> where([u], u.id in subquery(owner_ids))
    |> order_by([u], asc: u.id)
    |> Repo.all()
  end

  @doc """
  Returns the active programs `owner` owns whose ids are not in
  `except_ids`, ordered by id. The sweeper passes the ids its scoped list
  already covered, so what is left is every owned program with no member goal
  the owner can see. Reads without a scope, so it is for the sweeper only.
  """
  @spec list_active_programs_owned_by(User.t(), [integer()]) :: [Program.t()]
  def list_active_programs_owned_by(%User{id: owner_id}, except_ids) when is_list(except_ids) do
    Program
    |> where([p], p.owner_id == ^owner_id and is_nil(p.archived_at))
    |> where([p], p.id not in ^except_ids)
    |> order_by([p], asc: p.id)
    |> Repo.all()
  end

  @doc """
  Records `status` as `program`'s watermark, changed at `observed_at`, the moment
  the status was worked out at in its owner's time zone. The moment is stored in
  UTC, beside that zone and the target date.

  The write only lands if the stored watermark still equals the one on
  `program`, so when two sweeps overlap only one of them records (and
  notifies about) a given change; the other gets `{:error, :stale}`.
  """
  @spec record_observed_status(Program.t(), Status.status(), DateTime.t()) ::
          {:ok, Program.t()} | {:error, :stale | Ecto.Changeset.t()}
  def record_observed_status(%Program{} = program, status, %DateTime{} = observed_at)
      when is_atom(status) do
    program
    |> Program.status_changeset(Targets.StatusWatermark.watermark(program, status, observed_at))
    |> Ecto.Changeset.apply_action(:update)
    |> case do
      {:ok, updated} -> compare_and_set(program, updated)
      {:error, _changeset} = error -> error
    end
  end

  @doc """
  Records that `program`'s watermark also holds at `observed_at`, in that
  moment's time zone and for the current target date. The status and when it
  changed stay as they are. Returns `{:error, :stale}` when the stored status is
  no longer the one on `program`.
  """
  @spec confirm_observed_status(Program.t(), DateTime.t()) :: :ok | {:error, :stale}
  def confirm_observed_status(%Program{} = program, %DateTime{} = observed_at) do
    Program
    |> where([p], p.id == ^program.id)
    |> where_watermark(program.last_notified_status)
    |> Repo.update_all(
      set: [status_time_zone: observed_at.time_zone, status_target_date: program.target_date]
    )
    |> case do
      {1, _} -> :ok
      {0, _} -> {:error, :stale}
    end
  end

  # update_all also leaves updated_at alone: this is not an edit of the program.
  defp compare_and_set(%Program{id: id, last_notified_status: previous}, updated) do
    Program
    |> where([p], p.id == ^id)
    |> where_watermark(previous)
    |> select([p], p)
    |> Repo.update_all(
      set: [
        last_notified_status: updated.last_notified_status,
        status_changed_at: updated.status_changed_at,
        status_time_zone: updated.status_time_zone,
        status_target_date: updated.status_target_date
      ]
    )
    |> case do
      {1, [recorded]} -> {:ok, recorded}
      {0, _} -> {:error, :stale}
    end
  end

  defp where_watermark(query, nil), do: where(query, [p], is_nil(p.last_notified_status))

  defp where_watermark(query, previous),
    do: where(query, [p], p.last_notified_status == ^previous)
end
