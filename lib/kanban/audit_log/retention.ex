defmodule Kanban.AuditLog.Retention do
  @moduledoc """
  The Organization-scoped audit purge behind
  `Kanban.AuditLog.purge_organization_before/3`, and the site-wide purge
  behind `Kanban.AuditLog.purge_before/1`.

  It calls the database function `audit_events_purge_organization` (see
  `Kanban.AuditLog.Hardening.OrganizationPurge`), which removes at most one
  batch of rows inserted strictly before the cutoff for one Organization, or,
  for `nil`, only rows that have no Organization, and refuses a cutoff inside
  the 90-day floor. The database functions are left as they are: they are
  operator tools and know nothing of legal holds.

  While an active Organization-wide legal hold pauses an Organization's audit
  retention (`Kanban.LegalHolds.audit_retention_paused?/1`, design §6.8),
  `purge_organization_before/3` deletes nothing for it, so its stream
  destinations record no gap. `purge_unpaused_before/2` is what
  `Kanban.AuditLog.purge_before/1` falls back to while any Organization is
  paused: it purges Organization by Organization, events with no
  Organization included, and skips the paused ones.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.AuditLog.Hardening.OrganizationPurge
  alias Kanban.AuditLog.Hardening.Purge
  alias Kanban.LegalHolds
  alias Kanban.Repo

  @unpaused_batch_size 1_000

  @purge_refused_code Purge.cutoff_too_recent_code()

  @doc """
  Removes up to `batch_limit` events of Organization `organization_id` (or,
  for `nil`, events with no Organization) inserted strictly before `cutoff`,
  returning `{:ok, removed_count}`. A caller wanting everything older than the
  cutoff calls again until fewer than `batch_limit` rows come back.

  Returns `{:error, :cutoff_too_recent}` when the database refuses a cutoff
  newer than the 90-day floor. Every argument is a bound parameter. Any other
  failure raises, as `Kanban.AuditLog.purge_before/1` does. Inside an open
  transaction the call runs under a savepoint, so a refusal does not abort the
  caller's transaction. Returns `{:ok, 0}` without touching a row while a
  legal hold pauses the Organization's audit retention; `nil` is never
  paused.
  """
  @spec purge_organization_before(pos_integer() | nil, DateTime.t(), pos_integer()) ::
          {:ok, non_neg_integer()} | {:error, :cutoff_too_recent}
  def purge_organization_before(organization_id, %DateTime{} = cutoff, batch_limit)
      when (is_nil(organization_id) or (is_integer(organization_id) and organization_id > 0)) and
             is_integer(batch_limit) and batch_limit > 0 do
    if LegalHolds.audit_retention_paused?(organization_id),
      do: {:ok, 0},
      else: purge_batch(organization_id, cutoff, batch_limit)
  end

  defp purge_batch(organization_id, cutoff, batch_limit) do
    sql =
      "SELECT #{OrganizationPurge.function_name()}" <>
        "($1::bigint, $2::timestamptz, $3::integer)"

    case Repo.query(sql, [organization_id, cutoff, batch_limit], statement_opts()) do
      {:ok, %{rows: [[removed]]}} ->
        {:ok, removed}

      {:error, %Postgrex.Error{postgres: %{pg_code: @purge_refused_code}}} ->
        {:error, :cutoff_too_recent}

      {:error, error} ->
        raise error
    end
  end

  @doc """
  The site-wide purge behind `Kanban.AuditLog.purge_before/1`, which documents
  it: `audit_events_purge` while no legal hold pauses audit retention, and
  `purge_unpaused_before/2` while one does.
  """
  @spec purge_before(DateTime.t()) :: {:ok, non_neg_integer()} | {:error, :cutoff_too_recent}
  def purge_before(%DateTime{} = cutoff) do
    case LegalHolds.audit_paused_organization_ids() do
      [] -> purge_site_wide(cutoff)
      paused -> purge_unpaused_before(cutoff, paused)
    end
  end

  defp purge_site_wide(cutoff) do
    case Repo.query("SELECT audit_events_purge($1)", [cutoff], statement_opts()) do
      {:ok, %{rows: [[removed]]}} ->
        {:ok, removed}

      {:error, %Postgrex.Error{postgres: %{pg_code: @purge_refused_code}}} ->
        {:error, :cutoff_too_recent}

      {:error, error} ->
        raise error
    end
  end

  @doc """
  Removes every event inserted strictly before `cutoff` except those of
  Organizations whose audit retention a legal hold pauses (`paused_ids`):
  each other Organization's, then those with no Organization, through
  `purge_organization_before/3` until a batch comes back short. Returns
  `{:ok, removed_count}`, or `{:error, :cutoff_too_recent}` at the first
  refusal, which comes before any delete since every call uses one cutoff.
  """
  @spec purge_unpaused_before(DateTime.t(), [pos_integer()]) ::
          {:ok, non_neg_integer()} | {:error, :cutoff_too_recent}
  def purge_unpaused_before(%DateTime{} = cutoff, paused_ids) when is_list(paused_ids) do
    paused = MapSet.new(paused_ids)

    # audit_events.organization_id references organizations, so this names
    # every Organization that can have events.
    from(o in "organizations", order_by: o.id, select: o.id)
    |> Repo.all()
    |> Enum.reject(&MapSet.member?(paused, &1))
    |> Kernel.++([nil])
    |> Enum.reduce_while({:ok, 0}, fn organization_id, {:ok, total} ->
      case purge_all(organization_id, cutoff, 0) do
        {:ok, removed} -> {:cont, {:ok, total + removed}}
        refused -> {:halt, refused}
      end
    end)
  end

  defp purge_all(organization_id, cutoff, removed) do
    case purge_organization_before(organization_id, cutoff, @unpaused_batch_size) do
      {:ok, count} when count < @unpaused_batch_size -> {:ok, removed + count}
      {:ok, count} -> purge_all(organization_id, cutoff, removed + count)
      refused -> refused
    end
  end

  defp statement_opts do
    if Repo.in_transaction?(), do: [mode: :savepoint], else: []
  end
end
