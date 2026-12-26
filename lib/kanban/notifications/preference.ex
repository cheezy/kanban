defmodule Kanban.Notifications.Preference do
  @moduledoc """
  A user's delivery preference for one notification event type.

  Rows exist only for preferences a user has changed. Missing rows fall back
  to the in-code defaults in `Kanban.Notifications.default_preference/1`, so
  no backfill is needed for existing users.

  This module owns the canonical event type list (`event_types/0`), which
  `Kanban.Notifications.Notification` shares so the two enums never drift.

  `push` is the per-event push switch. `changeset/2` never casts it: only
  `Kanban.Notifications.PushSettingsStore` writes it, so a web change to
  in-app or email cannot reach it, and an event that never pushes
  (`Kanban.Notifications.PushSettings.never_push_events/0`) cannot turn it on.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @event_types [
    :review_requested,
    :task_assigned,
    :claim_expired,
    :goal_completed,
    :weekly_digest,
    :comment_added,
    :mentioned,
    :task_reviewed,
    :task_unclaimed,
    :board_access_changed,
    :after_goal_failed,
    :target_status_changed,
    :program_status_changed,
    :agent_hook_failed,
    :agent_silent,
    :agent_task_completed,
    :agent_waiting
  ]

  # What a followed agent does. Free on every plan (Live Agent View design,
  # decision 1), so these alone pass the board plan gate.
  @follow_event_types [:agent_hook_failed, :agent_silent, :agent_task_completed, :agent_waiting]

  @type t :: %__MODULE__{}

  schema "notification_preferences" do
    belongs_to :user, Kanban.Accounts.User

    field :event_type, Ecto.Enum, values: @event_types
    field :in_app, :boolean, default: true
    field :email, :boolean, default: false
    field :push, :boolean, default: false

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Returns every notification event type, in display order.
  """
  def event_types, do: @event_types

  @doc """
  Returns the event types a followed agent raises
  (`Kanban.Notifications.FollowEvents`). They are delivered and listed on a
  board with no paid plan; every other type is not.
  """
  def follow_event_types, do: @follow_event_types

  @doc """
  Casts only the delivery flags. `user_id` and `event_type` are set on the
  struct by the context so callers cannot redirect a preference to another
  user or forge an event type.
  """
  def changeset(preference, attrs) do
    preference
    |> cast(attrs, [:in_app, :email])
    |> validate_required([:user_id, :event_type, :in_app, :email])
    |> validate_inclusion(:event_type, @event_types)
    |> foreign_key_constraint(:user_id)
    |> unique_constraint([:user_id, :event_type])
  end
end
