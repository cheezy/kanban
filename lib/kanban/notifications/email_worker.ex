defmodule Kanban.Notifications.EmailWorker do
  @moduledoc """
  Delivers the email for one notification.

  `Kanban.Notifications.notify/3` calls `enqueue/1` inside its insert
  transaction, passing only the rows whose recipient wants email, so a
  rolled-back notification never leaves a job behind. Jobs are unique per
  `notification_id` for as long as Oban keeps them, and `emailed_at` is the
  durable guard: once it is set, a later perform sends nothing.

  `perform/1` re-reads the notification and the recipient's current user row
  and returns `:ok` without sending when the notification is gone or already
  emailed, the user is disabled or unconfirmed, the user no longer belongs
  to the notification's board, or the user has turned email off for the
  event type since the job was enqueued (an unsubscribe link, for example).

  While paid plans are enforced it also skips, with reason `:plan_locked`, a
  notification whose recipient has no paid access, and one on a board that
  is not paid. The follow types
  (`Kanban.Notifications.Preference.follow_event_types/0`) are free on every
  plan, so for them only the recipient is checked. A free user gets no
  notification email even from a paid board, where their bell and
  preferences are locked too. The check runs at
  send time, so a job queued before enforcement was switched on, before a
  board left its Organization or before the user left theirs, delivers
  nothing; the notification row itself is kept.

  The email, subject and body alike, renders in the recipient's stored
  `locale`, mapped by `Kanban.Locales.resolve/1` (the exact translated
  locale, else its base language, else English), or English when they never
  chose one. The locale is set with `Gettext.with_locale/3` around the build
  only, so it never outlives the job or leaks into the next one.

  Delivery is at-least-once: the email is sent before `emailed_at` is
  stamped, so a crash between the two can resend on retry (the stable
  `Message-ID` lets mail clients collapse the duplicate). Stamping first
  would instead drop emails whenever SMTP fails.

  Failures are logged — and returned to Oban — as a bounded failure kind
  (`:permanent_failure`, `:temporary_failure`, `:retries_exceeded` or
  `:delivery_failed`) plus the notification id. The raw adapter reason is
  never logged: SMTP replies often echo the recipient address.
  """

  use Oban.Worker,
    queue: :notifications,
    max_attempts: 5,
    unique: [period: :infinity, fields: [:worker, :args], keys: [:notification_id]]

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Boards.BoardUser
  alias Kanban.Locales
  alias Kanban.Mailer
  alias Kanban.Notifications
  alias Kanban.Notifications.Notification
  alias Kanban.Notifications.NotificationTelemetry
  alias Kanban.Notifications.Preference
  alias Kanban.Plans
  alias Kanban.Repo
  alias KanbanWeb.Emails.NotificationEmail

  require Logger

  @follow_types Preference.follow_event_types()

  @doc """
  Enqueues one delivery job per notification.

  Returns `:ok`, or `{:error, changeset}` for the first job that could not be
  inserted so the caller can roll back.
  """
  @spec enqueue([Notification.t()]) :: :ok | {:error, Ecto.Changeset.t()}
  def enqueue(notifications) when is_list(notifications) do
    Enum.reduce_while(notifications, :ok, &insert_job/2)
  end

  # Oban.insert_all ignores `unique` on the Basic engine, so insert one by one.
  defp insert_job(%Notification{id: id}, :ok) do
    case %{notification_id: id} |> new() |> Oban.insert() do
      {:ok, _job} -> {:cont, :ok}
      {:error, changeset} -> {:halt, {:error, changeset}}
    end
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"notification_id" => id}}) do
    case fetch_deliverable(id) do
      {:ok, notification} ->
        deliver(notification, notification.user)

      {:skip, reason} ->
        Logger.info("notification email #{id} skipped: #{reason}")
        NotificationTelemetry.email_skipped(id, reason)
    end
  end

  # Returns the notification when its email should be sent now, or
  # {:skip, reason} for every reason it should not.
  defp fetch_deliverable(id) do
    with {:ok, notification} <- fetch_pending(id),
         :ok <- check_recipient(notification.user),
         :ok <- check_membership(notification, notification.user),
         :ok <- check_plan(notification),
         :ok <- check_preference(notification) do
      {:ok, notification}
    end
  end

  # The user is preloaded fresh with the notification, so a changed address is
  # honoured. user_id is a non-null cascading foreign key, so it is always
  # present.
  defp fetch_pending(id) do
    case Repo.get(Notification, id) do
      nil -> {:skip, :not_found}
      %Notification{emailed_at: %DateTime{}} -> {:skip, :already_emailed}
      notification -> {:ok, Repo.preload(notification, [:board, :user])}
    end
  end

  defp check_recipient(%User{disabled_at: %DateTime{}}), do: {:skip, :user_disabled}
  defp check_recipient(%User{confirmed_at: nil}), do: {:skip, :user_unconfirmed}
  defp check_recipient(%User{}), do: :ok

  defp check_membership(%Notification{board_id: nil}, _user), do: :ok

  defp check_membership(%Notification{board_id: board_id}, %User{id: user_id}) do
    if BoardUser |> where(board_id: ^board_id, user_id: ^user_id) |> Repo.exists?() do
      :ok
    else
      {:skip, :not_a_member}
    end
  end

  # The recipient first, then the board. The board id, not the preloaded
  # board, so its workspace is read fresh.
  defp check_plan(%Notification{board_id: nil, user: user}),
    do: plan_verdict(Plans.user_unlocked?(user))

  # Following an agent is free on every board; the recipient still needs paid
  # access for the email.
  defp check_plan(%Notification{event_type: type, user: user}) when type in @follow_types,
    do: plan_verdict(Plans.user_unlocked?(user))

  defp check_plan(%Notification{board_id: board_id, user: user}),
    do: plan_verdict(Plans.user_unlocked?(user) and Plans.board_unlocked?(board_id))

  defp plan_verdict(true), do: :ok
  defp plan_verdict(false), do: {:skip, :plan_locked}

  # notify/3 enqueues only for recipients who want email, but the preference
  # can change before the job runs, so the current one is read again.
  defp check_preference(%Notification{user_id: user_id, event_type: event_type}) do
    preference =
      Repo.get_by(Preference, user_id: user_id, event_type: event_type) ||
        Notifications.default_preference(event_type)

    if preference.email, do: :ok, else: {:skip, :unsubscribed}
  end

  defp deliver(notification, user) do
    email =
      Gettext.with_locale(KanbanWeb.Gettext, Locales.resolve(user.locale), fn ->
        NotificationEmail.build(notification, user)
      end)

    case Mailer.deliver(email) do
      {:ok, _metadata} ->
        stamp_emailed(notification)
        NotificationTelemetry.email_sent(notification)

      {:error, reason} ->
        kind = failure_kind(reason)

        Logger.warning(
          "notification email delivery failed (notification_id=#{notification.id}): #{kind}"
        )

        NotificationTelemetry.email_failed(notification, kind)
        {:error, kind}
    end
  end

  @doc """
  Maps a mailer error to a bounded failure kind that is safe to log and to
  return to Oban. The raw reason is dropped because SMTP replies often echo
  the recipient address. `Kanban.Notifications.DigestWorker` shares it.
  """
  @spec failure_kind(term()) ::
          :permanent_failure | :temporary_failure | :retries_exceeded | :delivery_failed
  def failure_kind({:permanent_failure, _host, _reply}), do: :permanent_failure
  def failure_kind({:temporary_failure, _host, _reply}), do: :temporary_failure
  def failure_kind({:retries_exceeded, _detail}), do: :retries_exceeded
  def failure_kind(_reason), do: :delivery_failed

  defp stamp_emailed(%Notification{id: id}) do
    Notification
    |> where([n], n.id == ^id and is_nil(n.emailed_at))
    |> Repo.update_all(set: [emailed_at: DateTime.utc_now()])
  end
end
