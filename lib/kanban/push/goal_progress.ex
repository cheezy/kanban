defmodule Kanban.Push.GoalProgress do
  @moduledoc """
  Which device keeps which goal's progress outside the app
  (docs/plans/NATIVE-MOBILE-APPS-1.1-PLAN.md §2.2): a Live Activity on an
  iPhone, a progress notification on Android.

  This is not `Kanban.AgentFollows`, a person's list of agents on the web. A
  follow here belongs to one device, names one goal and lasts 12 hours at
  most.

  ## When a follow is live

  A follow is live while all of these hold, so a row nothing has ended yet is
  never counted or listed once one of them stops being true:

    * it was not ended, and started less than 12 hours ago;
    * its device is not revoked and its user is not disabled;
    * its goal is not completed or archived;
    * its user still holds access to the goal's board
      (`Kanban.Workspaces.Policy`).

  A device has at most five live follows (`max_goals/0`). Following a goal
  again, live or not, keeps the one row, restarts the 12 hours and takes the
  newer token.

  A follow whose goal was finished or archived is live again when the goal is
  reopened or unarchived, unless a new follow took its place: following
  another goal ends as many of those follows, the oldest first, as would not
  fit beside it.

  ## What ends a follow

  Ending a follow sets `ended_at` and clears its activity token, as revoking a
  device clears the device's push token. A follow ends when the app stops it
  (`stop/4`), when its device is revoked, signed out by a refused refresh or
  loses its push token to another device (`end_for_devices/2`), and when its
  user is removed from the board (`end_for_former_member/3`,
  `end_on_boards/3`). Being added to the board again does not bring it back.
  Deleting the goal or the device deletes the row.

  A follow and a removal from a board take the same lock, one per person, so a
  follow stored while its person is being removed is ended too.

  ## The token

  The activity token is treated as the device's push token is. No function
  here logs or emits it, and it is returned only inside a
  `Kanban.Push.GoalProgressFollower`, whose field is redacted when inspected.
  Every write goes by the signed-in device it is given, never by a device id
  a request sent.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Devices.Device
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Repo
  alias Kanban.Tasks
  alias Kanban.Tasks.Task
  alias Kanban.Workspaces.Policy

  @max_goals 5
  @lifetime_hours 12

  @typedoc "Board ids, or a query that selects them."
  @type boards :: [integer()] | Ecto.Query.t()

  @doc "The most goals one device can follow at once."
  @spec max_goals() :: pos_integer()
  def max_goals, do: @max_goals

  @doc "When the follow is over if nothing ends it before."
  @spec ends_at(GoalProgressFollower.t()) :: DateTime.t()
  def ends_at(%GoalProgressFollower{started_at: started_at}),
    do: DateTime.add(started_at, @lifetime_hours, :hour)

  @doc """
  Makes the scope user's `device` follow the goal with `goal_id`.

  `attrs` holds the iPhone's `"activity_token"` and `"environment"`, both
  required there. An Android device needs neither, and any it sends are
  dropped.

  Returns `{:error, :not_found}` for a goal `Kanban.Tasks.get_goal_for_app/2`
  does not find and for another person's device, `{:error, :goal_finished}`
  for a completed goal, `{:error, :too_many_followed_goals}` when the device
  already follows `max_goals/0` others, `{:error, :revoked}` for a device
  revoked while its request was in flight, and a changeset for a token or an
  environment that cannot be kept.
  """
  @spec follow(Scope.t(), Device.t(), integer(), map(), DateTime.t()) ::
          {:ok, GoalProgressFollower.t()}
          | {:error,
             :not_found
             | :goal_finished
             | :too_many_followed_goals
             | :revoked
             | Ecto.Changeset.t()}
  def follow(scope, device, goal_id, attrs, now \\ DateTime.utc_now())

  def follow(
        %Scope{user: %User{id: user_id}} = scope,
        %Device{user_id: user_id} = device,
        goal_id,
        attrs,
        now
      ) do
    now = DateTime.truncate(now, :second)

    fn -> store_follow(scope, device, goal_id, attrs, now) end
    |> Repo.transact()
    |> goal_deleted_to_not_found()
    |> emit_followed(device)
  end

  def follow(%Scope{}, %Device{}, _goal_id, _attrs, _now), do: {:error, :not_found}

  defp store_follow(scope, device, goal_id, attrs, now) do
    lock_follows(device.user_id)

    with {:ok, device} <- lock_device(device),
         {:ok, goal, _board} <- Tasks.get_goal_for_app(scope, goal_id),
         :ok <- check_unfinished(goal),
         :ok <- make_room(device, goal, now) do
      upsert(device, goal, attrs, now)
    end
  end

  @doc """
  Stores the new activity token of the iPhone's Live Activity, which Apple
  changes while it runs. The 12 hours go on from when the follow started.

  Returns `{:error, :not_found}` when the device follows no such goal, the
  follow ended or is 12 hours old, or the device is not an iPhone. A finished
  goal still takes a token, so its last progress can reach the activity.
  """
  @spec replace_token(Scope.t(), Device.t(), integer(), map(), DateTime.t()) ::
          {:ok, GoalProgressFollower.t()}
          | {:error, :not_found | :revoked | Ecto.Changeset.t()}
  def replace_token(scope, device, goal_id, attrs, now \\ DateTime.utc_now())

  def replace_token(
        %Scope{user: %User{id: user_id}} = scope,
        %Device{user_id: user_id, platform: :ios} = device,
        goal_id,
        attrs,
        now
      ) do
    Repo.transact(fn ->
      with {:ok, device} <- lock_device(device),
           {:ok, goal, _board} <- Tasks.get_goal_for_app(scope, goal_id),
           {:ok, follower} <- lock_running(device, goal, now) do
        follower |> GoalProgressFollower.activity_changeset(attrs) |> Repo.update()
      end
    end)
  end

  def replace_token(%Scope{}, %Device{}, _goal_id, _attrs, _now), do: {:error, :not_found}

  @doc """
  Stops the scope user's `device` following the goal with `goal_id`.

  Always `:ok`: stopping twice, or a goal that is gone, that the person can no
  longer see or that was never followed, changes nothing and says nothing.
  """
  @spec stop(Scope.t(), Device.t(), integer(), DateTime.t()) :: :ok
  def stop(scope, device, goal_id, now \\ DateTime.utc_now())

  def stop(%Scope{user: %User{id: user_id}}, %Device{user_id: user_id, id: id}, goal_id, now) do
    GoalProgressFollower
    |> where([f], f.device_id == ^id and f.goal_id == ^goal_id)
    |> end_rows(now)

    :ok
  end

  def stop(%Scope{}, %Device{}, _goal_id, _now), do: :ok

  @doc """
  The live follows of the goal with `goal_id`, oldest first, each with its
  `:device` loaded. A sender still checks the plan, and that an Android device
  has a push token.
  """
  @spec list_live_followers(integer(), DateTime.t()) :: [GoalProgressFollower.t()]
  def list_live_followers(goal_id, now \\ DateTime.utc_now()) when is_integer(goal_id) do
    now
    |> live_query()
    |> where([follower: f], f.goal_id == ^goal_id)
    |> order_by([follower: f], f.id)
    |> preload([device: d], device: d)
    |> select([follower: f, column: c], {f, c.board_id})
    |> Repo.all()
    |> Enum.filter(&reader?/1)
    |> Enum.map(&elem(&1, 0))
  end

  defp reader?({%GoalProgressFollower{device: device}, board_id}),
    do: Policy.effective_board_access(board_id, device.user_id) != nil

  @doc """
  Ends every follow of the devices with `device_ids` and returns how many. Call
  it in the transaction that signs the devices out.
  """
  @spec end_for_devices([integer()], DateTime.t()) :: non_neg_integer()
  def end_for_devices(device_ids, now) when is_list(device_ids) do
    GoalProgressFollower
    |> where([f], f.device_id in ^device_ids)
    |> end_rows(now)
  end

  @doc """
  Ends the follows of the user with `user_id` on those of `boards` they can no
  longer read, and returns how many. An org-admin who keeps access without a
  membership row keeps their follows. Call it after the change that removed the
  access, in the same transaction.
  """
  @spec end_for_former_member(integer(), boards(), DateTime.t()) :: non_neg_integer()
  def end_for_former_member(user_id, boards, now \\ DateTime.utc_now()) do
    lock_follows(user_id)

    lost_board_ids =
      user_id
      |> unended_on(boards)
      |> distinct(true)
      |> select([column: c], c.board_id)
      |> Repo.all()
      |> Enum.reject(&Policy.effective_board_access(&1, user_id))

    end_on_boards(user_id, lost_board_ids, now)
  end

  @doc """
  Ends every follow of the user with `user_id` on `boards`, whether or not they
  can still read them, and returns how many. For a membership that is about to
  be deleted in the same transaction.
  """
  @spec end_on_boards(integer(), boards(), DateTime.t()) :: non_neg_integer()
  def end_on_boards(user_id, boards, now \\ DateTime.utc_now()) do
    lock_follows(user_id)
    ids = user_id |> unended_on(boards) |> select([follower: f], f.id)

    GoalProgressFollower
    |> where([f], f.id in subquery(ids))
    |> end_rows(now)
  end

  # Held until the transaction ends. A follow reads the person's access under
  # it and a removal ends their follows under it, so neither misses the other.
  # A follow takes it before it locks any row, so waiting for a removal here
  # holds up nothing the removal needs.
  defp lock_follows(user_id) do
    Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
      "goal_progress_followers.user:#{user_id}"
    ])
  end

  # A device that may still use the person API, locked. The lock serialises
  # this device's follows, so two at once cannot both take the last place, and
  # makes them wait for a revocation, which takes the row FOR UPDATE.
  defp lock_device(%Device{id: id}) do
    query =
      from(d in Device,
        join: u in User,
        on: u.id == d.user_id,
        where: d.id == ^id and is_nil(d.revoked_at) and is_nil(u.disabled_at),
        lock: fragment("FOR NO KEY UPDATE OF ?", d)
      )

    case Repo.one(query) do
      %Device{} = device -> {:ok, device}
      nil -> {:error, :revoked}
    end
  end

  defp check_unfinished(%Task{status: :completed}), do: {:error, :goal_finished}
  defp check_unfinished(%Task{}), do: :ok

  # The goal itself is left out, so following it again never needs room. The
  # follows that are not live now could be again (a goal reopened), so those
  # that would then make a sixth are ended, the oldest first.
  defp make_room(%Device{} = device, %Task{} = goal, now) do
    running = running_ids(device, goal, now)
    live = live_ids(device, goal, now)
    places = @max_goals - 1 - length(live)

    if places < 0 do
      {:error, :too_many_followed_goals}
    else
      surplus = Enum.drop(running -- live, places)
      GoalProgressFollower |> where([f], f.id in ^surplus) |> end_rows(now)
      :ok
    end
  end

  # The device's follows of other goals that nothing ended, newest first,
  # whatever became of their goals.
  defp running_ids(device, goal, now) do
    from(f in GoalProgressFollower,
      where: f.device_id == ^device.id and f.goal_id != ^goal.id,
      where: is_nil(f.ended_at) and f.started_at > ^earliest_start(now),
      order_by: [desc: f.started_at, desc: f.id],
      select: f.id
    )
    |> Repo.all()
  end

  defp live_ids(device, goal, now) do
    now
    |> live_query()
    |> join(:inner, [column: c], a in subquery(Policy.accessible_board_ids(device.user_id)),
      on: a.board_id == c.board_id
    )
    |> where([follower: f], f.device_id == ^device.id and f.goal_id != ^goal.id)
    |> select([follower: f], f.id)
    |> Repo.all()
  end

  defp upsert(device, goal, attrs, now) do
    %GoalProgressFollower{device_id: device.id, goal_id: goal.id, started_at: now}
    |> follow_changeset(device, attrs)
    |> Repo.insert(
      on_conflict:
        {:replace,
         [:activity_token, :environment, :last_state, :started_at, :ended_at, :updated_at]},
      conflict_target: [:device_id, :goal_id],
      returning: true
    )
  end

  defp follow_changeset(follower, %Device{platform: :ios}, attrs),
    do: GoalProgressFollower.activity_changeset(follower, attrs)

  defp follow_changeset(follower, %Device{}, _attrs),
    do: GoalProgressFollower.tokenless_changeset(follower)

  # The goal was deleted between its read and the insert.
  defp goal_deleted_to_not_found({:error, %Ecto.Changeset{errors: errors}} = error) do
    if Keyword.has_key?(errors, :goal_id), do: {:error, :not_found}, else: error
  end

  defp goal_deleted_to_not_found(result), do: result

  defp emit_followed({:ok, _follower} = result, %Device{platform: platform}) do
    Kanban.Telemetry.emit([:kanban, :push, :goal_followed], %{count: 1}, %{via: platform})
    result
  end

  defp emit_followed(result, _device), do: result

  defp lock_running(device, goal, now) do
    query =
      from(f in GoalProgressFollower,
        where: f.device_id == ^device.id and f.goal_id == ^goal.id,
        where: is_nil(f.ended_at) and f.started_at > ^earliest_start(now),
        lock: "FOR UPDATE"
      )

    case Repo.one(query) do
      %GoalProgressFollower{} = follower -> {:ok, follower}
      nil -> {:error, :not_found}
    end
  end

  # Every live follow except for the access check, which needs the user.
  defp live_query(now) do
    from(f in GoalProgressFollower,
      as: :follower,
      join: d in assoc(f, :device),
      as: :device,
      join: u in assoc(d, :user),
      join: g in assoc(f, :goal),
      join: c in assoc(g, :column),
      as: :column,
      where: is_nil(f.ended_at) and f.started_at > ^earliest_start(now),
      where: is_nil(d.revoked_at) and is_nil(u.disabled_at),
      where: g.status != :completed and is_nil(g.archived_at)
    )
  end

  defp earliest_start(now), do: DateTime.add(now, -@lifetime_hours, :hour)

  defp unended_on(user_id, boards) do
    from(f in GoalProgressFollower,
      as: :follower,
      join: d in assoc(f, :device),
      join: g in assoc(f, :goal),
      join: c in assoc(g, :column),
      as: :column,
      where: d.user_id == ^user_id and is_nil(f.ended_at)
    )
    |> on_boards(boards)
  end

  defp on_boards(query, ids) when is_list(ids), do: where(query, [column: c], c.board_id in ^ids)

  defp on_boards(query, %Ecto.Query{} = ids),
    do: where(query, [column: c], c.board_id in subquery(ids))

  # The one place a follow ends. The rows are locked by device and then id, so
  # two endings that share rows wait for each other instead of deadlocking.
  defp end_rows(query, now) do
    at = DateTime.truncate(now, :second)

    ids =
      from(f in query,
        where: is_nil(f.ended_at),
        order_by: [f.device_id, f.id],
        select: f.id,
        lock: "FOR UPDATE"
      )

    {count, _rows} =
      from(f in GoalProgressFollower, where: f.id in subquery(ids))
      |> Repo.update_all(
        set: [ended_at: at, activity_token: nil, environment: nil, updated_at: at]
      )

    count
  end
end
