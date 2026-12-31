defmodule Kanban.Push.GoalProgressFollower do
  @moduledoc """
  A goal whose progress a device keeps outside the app: a Live Activity on an
  iPhone, a progress notification on Android. `Kanban.Push.GoalProgress` holds
  the rules.

  `activity_token` is the push token of the iPhone's Live Activity and
  `environment` the APNs environment it belongs to. It is kept as the device's
  own `push_token` is: redacted when inspected, never logged, returned or
  emitted, and cleared when the follow has ended. An Android row holds neither,
  because Android is reached with the device's push token.

  `started_at` is when the device last started following the goal, `ended_at`
  when it stopped, and `last_state` the counts it was last sent.

  `message_due_at` is when the follow's waiting message is due, and
  `last_turn_at` when a message last had its turn
  (`Kanban.Push.GoalProgressQueue`). Together with `ended_at` it says where the
  follow is:

    * running: `ended_at` is nil, and `message_due_at` nil when nothing waits;
    * ending: both are set. The end message is still to be sent, so the token
      is kept (`Kanban.Push.GoalProgressEnding`);
    * ended: `message_due_at` is nil again, and the token is cleared.

  Only a running follow counts as one: an ending row is not live, gives up its
  place on the device and takes no new token.

  A row outlives its goal, so that the device can still be told that a deleted
  goal's progress is over. That is why `goal_id` has no foreign key, and why
  `goal` can be nil once it is loaded.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.ChangesetText
  alias Kanban.Devices.Device
  alias Kanban.Tasks.Task

  # A text column, with the limit of the device's own push token.
  @activity_token_max 4096

  @lifetime_hours 12

  @type t :: %__MODULE__{}

  schema "goal_progress_followers" do
    field :activity_token, :string, redact: true
    field :environment, Ecto.Enum, values: [:sandbox, :production]
    field :last_state, :map
    field :started_at, :utc_datetime
    field :ended_at, :utc_datetime
    field :message_due_at, :utc_datetime_usec
    field :last_turn_at, :utc_datetime_usec

    belongs_to :device, Device
    belongs_to :goal, Task

    timestamps(type: :utc_datetime)
  end

  @doc """
  A changeset for an iPhone's follow: the Live Activity's push token and its
  environment, both required. The ones `follower` holds are left out, so they
  never stand in for one that was not sent.
  """
  @spec activity_changeset(t(), map()) :: Ecto.Changeset.t()
  def activity_changeset(%__MODULE__{} = follower, attrs) do
    %{follower | activity_token: nil, environment: nil}
    |> cast(attrs, [:activity_token, :environment])
    |> ChangesetText.validate_storable([:activity_token])
    |> validate_required([:activity_token, :environment])
    |> validate_length(:activity_token, max: @activity_token_max, count: :codepoints)
  end

  @doc "A changeset for an Android device's follow, which holds no token."
  @spec tokenless_changeset(t()) :: Ecto.Changeset.t()
  def tokenless_changeset(follower), do: change(follower, activity_token: nil, environment: nil)

  @doc "When the follow is over if nothing ends it before: 12 hours after it started."
  @spec ends_at(t()) :: DateTime.t()
  def ends_at(%__MODULE__{started_at: started_at}),
    do: DateTime.add(started_at, @lifetime_hours, :hour)

  @doc "A follow that started at this time or before it is over at `now`."
  @spec earliest_start(DateTime.t()) :: DateTime.t()
  def earliest_start(now), do: DateTime.add(now, -@lifetime_hours, :hour)
end
