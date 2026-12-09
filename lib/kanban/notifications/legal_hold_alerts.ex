defmodule Kanban.Notifications.LegalHoldAlerts do
  @moduledoc """
  The retention and legal hold security emails every enabled org-admin of an
  Organization receives (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md`
  §12.3, D15), through `Kanban.Notifications.enqueue_legal_hold_email/4`.

  `enqueue/4` inserts one `Kanban.Notifications.LegalHoldEmailWorker` job per
  enabled org-admin, the one who acted included, on the `:notifications`
  queue. Call it inside the transaction that makes the change, so a change
  that rolls back emails nobody: it returns `{:error, changeset}` for the
  first job it could not insert, for the caller to roll back. They are
  security emails, so no notification preference or plan gates them.

  The kinds today are the archived task retention changes:
  `:retention_change_scheduled`, `:retention_change_replaced`,
  `:retention_change_cancelled`, and `:retention_change_applied`, which the
  nightly run sends with no actor when a waiting change takes effect; and the
  legal hold steps: `:hold_placed`, `:release_requested`,
  `:release_cancelled` (queued by `Kanban.LegalHolds`) and `:release_applied`
  (queued by the nightly release with no actor). Each hold email names its
  hold by `:hold_id` and, but for `:hold_placed`, its release request by
  `:release_request_id`.

  The job args are ids, periods, dates and counts only: the kind, a `ref`
  shared by the occurrence's jobs, the Organization, recipient and actor ids,
  when it happened, the change's periods (`"site"`, `"forever"` or the
  number of days), its date and its estimated count, and the hold and release
  request ids. They never hold a name, a matter name, a reason, a release
  note, an email address or free text; the worker reads the actor, the
  matter name and the note by id when it sends. Nothing here logs an
  address.
  """

  alias Ecto.Changeset
  alias Kanban.Accounts.User
  alias Kanban.Notifications.LegalHoldEmailWorker
  alias Kanban.Organizations

  require Logger

  @kinds [
    :retention_change_scheduled,
    :retention_change_replaced,
    :retention_change_cancelled,
    :retention_change_applied,
    :hold_placed,
    :release_requested,
    :release_cancelled,
    :release_applied
  ]

  @id_keys [:hold_id, :release_request_id]

  @period_keys [:from_period, :to_period, :replaced_period]

  @typedoc """
  A retention period: `{:site, _}`, `{:forever, _}` or `{:days, days}`, as
  `Kanban.Organizations.ArchivedTaskRetention` passes it.
  """
  @type period :: {:site | :forever, term()} | {:days, pos_integer()}

  @doc "The email kinds `enqueue/4` takes."
  @spec kinds() :: [atom()]
  def kinds, do: @kinds

  @doc """
  Enqueues the `kind` email about `organization_id` for every enabled
  org-admin of it. `actor` is the user who acted, or `nil` when Stride did.
  `details` may carry `:from_period`, `:to_period`, `:replaced_period` (each a
  `t:period/0`), `:effective_at` (a `DateTime`), `:estimated_count`,
  `:hold_id` and `:release_request_id` (positive integers); any other key is
  dropped.

  Returns `:ok` — also when the Organization has no enabled org-admin — or
  `{:error, changeset}` for the first job it could not insert.
  """
  @spec enqueue(atom(), pos_integer(), User.t() | nil, map()) :: :ok | {:error, Changeset.t()}
  def enqueue(kind, organization_id, actor, details)
      when kind in @kinds and is_integer(organization_id) and is_map(details) do
    base = base_args(kind, organization_id, actor, details)
    recipients = Organizations.list_enabled_org_admins(organization_id)
    result = Enum.reduce_while(recipients, :ok, &insert_job(base, &1, &2))
    log_enqueued(result, kind, organization_id, length(recipients))
    result
  end

  defp base_args(kind, organization_id, actor, details) do
    %{
      kind: to_string(kind),
      ref: Ecto.UUID.generate(),
      organization_id: organization_id,
      actor_id: actor_id(actor),
      occurred_at: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
      details: email_details(details)
    }
  end

  @doc """
  Writes a period as the job args and audit events carry it: `"site"`,
  `"forever"` or the number of days.
  """
  @spec period_value(period()) :: String.t() | pos_integer()
  def period_value({:site, _days}), do: "site"
  def period_value({:forever, _days}), do: "forever"
  def period_value({:days, days}) when is_integer(days), do: days

  defp actor_id(%User{id: id}), do: id
  defp actor_id(nil), do: nil

  # An allow-list, so nothing but periods, a date, a count and ids gets through.
  defp email_details(details) do
    periods =
      for key <- @period_keys,
          period = details[key],
          period != nil,
          into: %{},
          do: {key, period_value(period)}

    periods
    |> put_effective_at(details[:effective_at])
    |> put_count(details[:estimated_count])
    |> put_ids(details)
  end

  defp put_ids(map, details) do
    for key <- @id_keys,
        id = details[key],
        is_integer(id) and id > 0,
        into: map,
        do: {key, id}
  end

  defp put_effective_at(map, %DateTime{} = at),
    do: Map.put(map, :effective_at, at |> DateTime.truncate(:second) |> DateTime.to_iso8601())

  defp put_effective_at(map, _none), do: map

  defp put_count(map, count) when is_integer(count) and count >= 0,
    do: Map.put(map, :estimated_count, count)

  defp put_count(map, _none), do: map

  defp insert_job(base, %User{id: user_id}, :ok) do
    case base |> Map.put(:user_id, user_id) |> LegalHoldEmailWorker.new() |> Oban.insert() do
      {:ok, _job} -> {:cont, :ok}
      {:error, changeset} -> {:halt, {:error, changeset}}
    end
  end

  defp log_enqueued(:ok, kind, organization_id, count),
    do:
      Logger.info(
        "legal hold #{kind} email organization_id=#{organization_id}: #{count} enqueued"
      )

  defp log_enqueued(_error, kind, organization_id, _count),
    do:
      Logger.warning("legal hold #{kind} email organization_id=#{organization_id}: not enqueued")
end
