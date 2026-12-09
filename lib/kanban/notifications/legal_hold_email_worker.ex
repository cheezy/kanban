defmodule Kanban.Notifications.LegalHoldEmailWorker do
  @moduledoc """
  Sends one org-admin one retention or legal hold security email
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §12.3), enqueued by
  `Kanban.Notifications.LegalHoldAlerts.enqueue/4`.

  Each job is one occurrence for one recipient: its `ref` is shared by the
  occurrence's jobs and names the email's Message-ID.

  `perform/1` re-checks that the recipient is still an enabled org-admin of
  the Organization, so one removed, demoted or disabled after the change is
  skipped. It reads the actor by id when it sends, showing an actor whose
  account is gone as a deleted account. For a legal hold email it reads the
  matter name and scope from the hold, and the note, requester and date from
  the release request the job names (`Kanban.LegalHolds.email_facts/3`), since
  the args carry ids only; a hold or request not found in the Organization is
  skipped. The requested email shows the request's own requester. The email
  renders in the
  recipient's stored locale, or English
  (`Kanban.Notifications.AnnouncementWorker.locale_for/1`). It is a security
  email: no preference gates it and it has no unsubscribe link.

  Failures are logged — and returned to Oban, which retries — as a bounded
  failure kind plus the user id, never the address or the raw adapter reason.
  """

  use Oban.Worker, queue: :notifications, max_attempts: 3

  alias Kanban.Accounts
  alias Kanban.Accounts.User
  alias Kanban.LegalHolds
  alias Kanban.Mailer
  alias Kanban.Notifications.AnnouncementWorker
  alias Kanban.Notifications.EmailWorker
  alias Kanban.Notifications.LegalHoldAlerts
  alias Kanban.Organizations
  alias KanbanWeb.Emails.LegalHoldEmail

  require Logger

  # The details each kind must carry; a replaced change that applied at once
  # has no date or count.
  @required %{
    retention_change_scheduled: [:from_period, :to_period, :effective_at, :estimated_count],
    retention_change_replaced: [:from_period, :replaced_period, :to_period],
    retention_change_cancelled: [:from_period, :to_period],
    retention_change_applied: [:from_period, :to_period, :estimated_count],
    hold_placed: [:hold_id],
    release_requested: [:hold_id, :release_request_id],
    release_cancelled: [:hold_id, :release_request_id],
    release_applied: [:hold_id, :release_request_id]
  }

  # The kinds about one hold, whose matter name and release request are read
  # when the email is sent.
  @hold_kinds [:hold_placed, :release_requested, :release_cancelled, :release_applied]

  # Every detail the args may carry, and how each is read.
  @detail_fields [
    from_period: :period,
    to_period: :period,
    replaced_period: :period,
    effective_at: :time,
    estimated_count: :count,
    hold_id: :id,
    release_request_id: :id
  ]

  @impl Oban.Worker
  def perform(%Oban.Job{
        args: %{"user_id" => user_id, "organization_id" => organization_id} = args
      })
      when is_integer(user_id) and is_integer(organization_id) do
    case prepare(args, user_id, organization_id) do
      {:ok, user, alert} ->
        deliver(user, put_actor(alert, args["actor_id"]))

      {:skip, reason} ->
        Logger.info("legal hold email for user_id=#{user_id} skipped: #{reason}")
        :ok
    end
  end

  def perform(%Oban.Job{}) do
    Logger.info("legal hold email skipped: invalid_args")
    :ok
  end

  defp prepare(args, user_id, organization_id) do
    with {:ok, alert} <- parse(args),
         {:ok, user} <- fetch_recipient(user_id, organization_id),
         {:ok, alert} <- put_hold_facts(alert, organization_id) do
      {:ok, user, alert}
    end
  end

  defp fetch_recipient(user_id, organization_id) do
    with %User{} = user <- Accounts.get_user(user_id),
         true <- Organizations.org_admin?(user, organization_id) do
      {:ok, user}
    else
      _not_a_recipient -> {:skip, :not_a_recipient}
    end
  end

  # The matter name, scope and release request, read now: the args carry ids
  # only (§11.2). A hold or request that is not the Organization's is skipped.
  defp put_hold_facts(%{kind: kind} = alert, organization_id) when kind in @hold_kinds do
    case LegalHolds.email_facts(organization_id, alert.hold_id, alert.release_request_id) do
      {:ok, facts} -> {:ok, Map.merge(alert, facts)}
      {:error, :not_found} -> {:skip, :hold_not_found}
    end
  end

  defp put_hold_facts(alert, _organization_id), do: {:ok, alert}

  # A release request names its own requester, so the requested email reads
  # who asked from it; a requester whose account is gone is a deleted
  # account, never Stride.
  defp put_actor(%{kind: :release_requested, request: %{requested_by_id: id}} = alert, _id),
    do: Map.put(alert, :actor, requester(id))

  defp put_actor(alert, actor_id), do: Map.put(alert, :actor, actor(actor_id))

  defp requester(nil), do: :deleted_account
  defp requester(id), do: actor(id)

  defp actor(nil), do: :stride

  defp actor(id) when is_integer(id) do
    case Accounts.get_user(id) do
      %User{email: email} -> {:user, email}
      nil -> :deleted_account
    end
  end

  # Never Stride: an id that is not one could only have named a person.
  defp actor(_invalid), do: :deleted_account

  defp deliver(user, alert) do
    email =
      Gettext.with_locale(KanbanWeb.Gettext, AnnouncementWorker.locale_for(user), fn ->
        LegalHoldEmail.build(user, alert)
      end)

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        :ok

      {:error, reason} ->
        kind = EmailWorker.failure_kind(reason)

        Logger.warning(
          "legal hold #{alert.kind} email delivery failed (user_id=#{user.id}): #{kind}"
        )

        {:error, kind}
    end
  end

  # --- args -------------------------------------------------------------------

  # Every string that becomes an atom is matched against a known list, so a
  # job's args never create one.
  defp parse(%{"kind" => kind, "ref" => ref} = args) when is_binary(ref) do
    with {:ok, kind} <- known_kind(kind),
         {:ok, parsed} <- parse_details(details_map(args["details"])),
         :ok <- complete(kind, parsed) do
      {:ok, Map.merge(parsed, %{kind: kind, ref: ref})}
    end
  end

  defp parse(_args), do: {:skip, :invalid_args}

  defp details_map(details) when is_map(details), do: details
  defp details_map(_not_a_map), do: %{}

  defp known_kind(kind) when is_binary(kind) do
    case Enum.find(LegalHoldAlerts.kinds(), &(Atom.to_string(&1) == kind)) do
      nil -> {:skip, :unknown_kind}
      atom -> {:ok, atom}
    end
  end

  defp known_kind(_kind), do: {:skip, :unknown_kind}

  defp parse_details(details) do
    Enum.reduce_while(@detail_fields, {:ok, %{}}, fn {key, type}, {:ok, parsed} ->
      case parse_field(type, details[Atom.to_string(key)]) do
        {:ok, value} -> {:cont, {:ok, Map.put(parsed, key, value)}}
        skip -> {:halt, skip}
      end
    end)
  end

  defp parse_field(:period, value), do: parse_period(value)
  defp parse_field(:time, value), do: parse_time(value)
  defp parse_field(:count, value), do: parse_count(value)
  defp parse_field(:id, value), do: parse_id(value)

  defp parse_period(nil), do: {:ok, nil}
  defp parse_period("site"), do: {:ok, :site}
  defp parse_period("forever"), do: {:ok, :forever}
  defp parse_period(days) when is_integer(days) and days > 0, do: {:ok, {:days, days}}
  defp parse_period(_invalid), do: {:skip, :invalid_args}

  defp parse_time(nil), do: {:ok, nil}

  defp parse_time(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, at, _offset} -> {:ok, at}
      {:error, _invalid} -> {:skip, :invalid_args}
    end
  end

  defp parse_time(_invalid), do: {:skip, :invalid_args}

  defp parse_count(nil), do: {:ok, nil}
  defp parse_count(count) when is_integer(count) and count >= 0, do: {:ok, count}
  defp parse_count(_invalid), do: {:skip, :invalid_args}

  defp parse_id(nil), do: {:ok, nil}
  defp parse_id(id) when is_integer(id) and id > 0, do: {:ok, id}
  defp parse_id(_invalid), do: {:skip, :invalid_args}

  defp complete(kind, parsed) do
    if @required |> Map.fetch!(kind) |> Enum.all?(&(parsed[&1] != nil)),
      do: :ok,
      else: {:skip, :invalid_args}
  end
end
