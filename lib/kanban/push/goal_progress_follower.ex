defmodule Kanban.Push.GoalProgressFollower do
  @moduledoc """
  A goal whose progress a device keeps outside the app: a Live Activity on an
  iPhone, a progress notification on Android. `Kanban.Push.GoalProgress` holds
  the rules.

  `activity_token` is the push token of the iPhone's Live Activity and
  `environment` the APNs environment it belongs to. It is kept as the device's
  own `push_token` is: redacted when inspected, never logged, returned or
  emitted, and cleared when the follow ends. An Android row holds neither,
  because Android is reached with the device's push token.

  `started_at` is when the device last started following the goal, `ended_at`
  when it stopped, and `last_state` the progress it was last sent.
  """
  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.ChangesetText
  alias Kanban.Devices.Device
  alias Kanban.Tasks.Task

  # A text column, with the limit of the device's own push token.
  @activity_token_max 4096

  @type t :: %__MODULE__{}

  schema "goal_progress_followers" do
    field :activity_token, :string, redact: true
    field :environment, Ecto.Enum, values: [:sandbox, :production]
    field :last_state, :map
    field :started_at, :utc_datetime
    field :ended_at, :utc_datetime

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
    |> foreign_key_constraint(:goal_id)
  end

  @doc "A changeset for an Android device's follow, which holds no token."
  @spec tokenless_changeset(t()) :: Ecto.Changeset.t()
  def tokenless_changeset(follower) do
    follower
    |> change(activity_token: nil, environment: nil)
    |> foreign_key_constraint(:goal_id)
  end
end
