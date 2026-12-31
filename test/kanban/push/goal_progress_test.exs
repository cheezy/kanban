defmodule Kanban.Push.GoalProgressTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.GoalProgressFixtures, only: [live_follows: 2]
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards
  alias Kanban.Boards.BoardUser
  alias Kanban.Devices
  alias Kanban.Organizations
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Tasks.Task

  @followed [:kanban, :push, :goal_followed]

  setup do
    user = user_fixture()
    scope = user_scope_fixture(user)
    board = board_fixture(user)
    column = column_fixture(board)

    %{
      now: DateTime.utc_now(:second),
      user: user,
      scope: scope,
      board: board,
      column: column,
      goal: goal_fixture(column),
      iphone: device_fixture(scope),
      android: android_fixture(scope)
    }
  end

  defp goal_fixture(column), do: task_fixture(column, %{type: :goal})

  defp android_fixture(scope),
    do: device_fixture(scope, %{client_id: "stride-android", platform: :android})

  defp activity(token, environment \\ "production"),
    do: %{"activity_token" => token, "environment" => environment}

  # Follows `count` new goals of `column` and returns them.
  defp follow_goals!(scope, device, column, count, now) do
    for i <- 1..count//1 do
      goal = goal_fixture(column)
      {:ok, _follower} = GoalProgress.follow(scope, device, goal.id, activity("held-#{i}"), now)
      goal
    end
  end

  defp row(device, goal),
    do: Repo.get_by(GoalProgressFollower, device_id: device.id, goal_id: goal.id)

  defp row_count(device),
    do: GoalProgressFollower |> where([f], f.device_id == ^device.id) |> Repo.aggregate(:count)

  defp live_ids(goal, now),
    do: goal |> live_follows(now) |> Enum.map(& &1.device_id)

  defp complete!(goal),
    do:
      goal
      |> change(status: :completed, completed_at: DateTime.utc_now(:second))
      |> Repo.update!()

  defp archive!(goal),
    do: goal |> change(archived_at: DateTime.utc_now(:second)) |> Repo.update!()

  # By id: the caller's struct is from before the goal was finished or archived.
  defp reopen!(goal),
    do: Task |> Repo.get!(goal.id) |> change(status: :open, completed_at: nil) |> Repo.update!()

  defp unarchive!(goal),
    do: Task |> Repo.get!(goal.id) |> change(archived_at: nil) |> Repo.update!()

  defp hours_later(now, hours), do: DateTime.add(now, hours, :hour)

  # A member of a new board of someone else, and a goal there they may follow.
  defp shared_board(member, access \\ :modify) do
    owner = user_fixture()
    board = board_fixture(owner)
    {:ok, _} = Boards.add_user_to_board(board, member, access, owner)
    %{owner: owner, board: board, goal: board |> column_fixture() |> goal_fixture()}
  end

  describe "follow/5" do
    test "follow stores one row per device and goal", ctx do
      other_goal = goal_fixture(ctx.column)

      assert {:ok, follower} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)

      assert {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, other_goal.id, activity("b"), ctx.now)

      assert %GoalProgressFollower{
               activity_token: "a",
               environment: :production,
               last_state: nil,
               ended_at: nil
             } = row(ctx.iphone, ctx.goal)

      assert follower.id == row(ctx.iphone, ctx.goal).id
      assert follower.started_at == ctx.now
      assert row_count(ctx.iphone) == 2
      assert row_count(ctx.android) == 1
    end

    test "a second follow replaces the token", ctx do
      {:ok, first} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("old"), ctx.now)

      later = hours_later(ctx.now, 3)

      {:ok, second} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("new", "sandbox"), later)

      assert second.id == first.id
      assert row_count(ctx.iphone) == 1

      assert %{activity_token: "new", environment: :sandbox, started_at: ^later} =
               row(ctx.iphone, ctx.goal)
    end

    test "following again forgets the progress last sent", ctx do
      {:ok, follower} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)

      follower |> change(last_state: %{"done" => 2}) |> Repo.update!()

      {:ok, again} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now)

      assert is_nil(again.last_state)
      assert is_nil(row(ctx.iphone, ctx.goal).last_state)
    end

    test "following again after stopping starts it again in the same row", ctx do
      {:ok, first} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)

      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now)

      {:ok, again} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now)

      assert again.id == first.id
      assert is_nil(again.ended_at)
      assert live_ids(ctx.goal, ctx.now) == [ctx.iphone.id]
    end

    test "a goal the person cannot read answers not found", ctx do
      hidden = user_fixture() |> board_fixture() |> column_fixture() |> goal_fixture()

      assert GoalProgress.follow(ctx.scope, ctx.iphone, hidden.id, activity("a"), ctx.now) ==
               {:error, :not_found}

      assert row_count(ctx.iphone) == 0
    end

    test "a read-only member of the board can follow its goal", ctx do
      %{goal: goal} = shared_board(ctx.user, :read_only)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)

      assert live_ids(goal, ctx.now) == [ctx.iphone.id]
    end

    test "an id that names no goal answers not found", ctx do
      task = task_fixture(ctx.column)
      gone = goal_fixture(ctx.column)
      Repo.delete!(gone)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, task.id, activity("a"), ctx.now) ==
               {:error, :not_found}

      assert GoalProgress.follow(ctx.scope, ctx.iphone, gone.id, activity("a"), ctx.now) ==
               {:error, :not_found}
    end

    test "a finished goal is refused with its own reason, also when it was followed", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      complete!(ctx.goal)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now) ==
               {:error, :goal_finished}

      assert GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now) ==
               {:error, :goal_finished}

      assert row(ctx.iphone, ctx.goal).activity_token == "a"
    end

    test "an archived goal answers not found", ctx do
      archive!(ctx.goal)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now) ==
               {:error, :not_found}
    end

    test "another person's device is refused, whoever may read the goal", ctx do
      stranger = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, stranger, :modify, ctx.user)
      their_phone = stranger |> user_scope_fixture() |> device_fixture()

      assert GoalProgress.follow(ctx.scope, their_phone, ctx.goal.id, activity("a"), ctx.now) ==
               {:error, :not_found}

      assert row_count(their_phone) == 0
    end

    test "a device revoked while its request was in flight is refused", ctx do
      {:ok, _} = Devices.revoke_device(ctx.scope, ctx.iphone, ctx.now)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now) ==
               {:error, :revoked}

      assert row_count(ctx.iphone) == 0
    end

    test "a device of a person disabled in the meantime is refused", ctx do
      ctx.user |> change(disabled_at: ctx.now) |> Repo.update!()

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now) ==
               {:error, :revoked}
    end
  end

  describe "the five goals of a device" do
    test "a fifth goal is accepted", ctx do
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 4, ctx.now)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("5"), ctx.now)

      assert row_count(ctx.iphone) == 5
    end

    test "a sixth is refused with its own reason", ctx do
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)

      assert GoalProgress.max_goals() == 5

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now) ==
               {:error, :too_many_followed_goals}

      assert is_nil(row(ctx.iphone, ctx.goal))
    end

    test "a sixth is refused on Android too", ctx do
      follow_goals!(ctx.scope, ctx.android, ctx.column, 5, ctx.now)

      assert GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now) ==
               {:error, :too_many_followed_goals}
    end

    test "one of the five can be followed again", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)

      assert {:ok, %{activity_token: "newer"}} =
               GoalProgress.follow(ctx.scope, ctx.iphone, first.id, activity("newer"), ctx.now)

      assert row_count(ctx.iphone) == 5
    end

    test "each of a person's devices has its own five", ctx do
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)

      assert {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)
    end

    test "stopping one makes room", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, first.id, ctx.now)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, first.id, activity("7"), ctx.now) ==
               {:error, :too_many_followed_goals}
    end

    test "follows from 12 hours ago take no place, though nothing has ended them", ctx do
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      almost = ctx.now |> hours_later(12) |> DateTime.add(-1)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), almost) ==
               {:error, :too_many_followed_goals}

      assert {:ok, _} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity("6"),
                 hours_later(ctx.now, 12)
               )
    end

    test "a finished goal takes no place", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      complete!(first)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
    end

    test "an archived goal takes no place", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      archive!(first)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
    end

    test "a goal on a board the person lost takes no place, though its row was not ended", ctx do
      %{board: board, goal: goal} = shared_board(ctx.user)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("0"), ctx.now)
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 4, ctx.now)

      assert GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now) ==
               {:error, :too_many_followed_goals}

      BoardUser |> Repo.get_by!(board_id: board.id, user_id: ctx.user.id) |> Repo.delete!()

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
    end
  end

  # Each goal here is over but its job, which ends its follows, has not run.
  describe "a goal that is reopened or unarchived before its follow is ended" do
    test "a reopened goal whose place was taken is not followed again", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      complete!(first)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
      reopen!(first)

      assert live_ids(first, ctx.now) == []
      assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = row(ctx.iphone, first)
    end

    test "an unarchived goal whose place was taken is not followed again", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.android, ctx.column, 5, ctx.now)
      archive!(first)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)
      unarchive!(first)

      assert live_ids(first, ctx.now) == []
      assert live_ids(ctx.goal, ctx.now) == [ctx.android.id]
    end

    test "a board the person comes back to brings no sixth follow", ctx do
      %{board: board, goal: goal} = shared_board(ctx.user)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("0"), ctx.now)
      follow_goals!(ctx.scope, ctx.iphone, ctx.column, 4, ctx.now)
      membership = Repo.get_by!(BoardUser, board_id: board.id, user_id: ctx.user.id)
      Repo.delete!(membership)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
      Repo.insert!(%BoardUser{board_id: board.id, user_id: ctx.user.id, access: :modify})

      assert live_ids(goal, ctx.now) == []
    end

    test "a reopened goal whose place is still free is followed on", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 4, ctx.now)
      complete!(first)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("5"), ctx.now)
      reopen!(first)

      assert live_ids(first, ctx.now) == [ctx.iphone.id]
      assert row(ctx.iphone, first).activity_token == "held-1"
    end

    test "the oldest of two finished goals gives up its place first", ctx do
      later = DateTime.add(ctx.now, 60)
      [newer] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 1, later)
      [older | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 4, ctx.now)
      complete!(newer)
      complete!(older)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), later)

      assert %DateTime{} = row(ctx.iphone, older).ended_at
      assert is_nil(row(ctx.iphone, newer).ended_at)
    end

    test "following a goal again takes no finished goal's place", ctx do
      [first, second | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      complete!(first)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, second.id, activity("b"), ctx.now)

      assert is_nil(row(ctx.iphone, first).ended_at)
    end

    test "a follow on another device takes no place here", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      complete!(first)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      assert is_nil(row(ctx.iphone, first).ended_at)
    end

    test "a refused token leaves the finished goal its place", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      complete!(first)

      assert {:error, %Ecto.Changeset{}} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, %{}, ctx.now)

      assert is_nil(row(ctx.iphone, first).ended_at)
    end
  end

  describe "the activity token" do
    test "an iPhone follow without a token is refused", ctx do
      assert {:error, %Ecto.Changeset{} = changeset} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 %{"environment" => "production"},
                 ctx.now
               )

      assert errors_on(changeset) == %{activity_token: ["can't be blank"]}
      assert is_nil(row(ctx.iphone, ctx.goal))
    end

    test "an iPhone follow with a blank token is refused", ctx do
      assert {:error, empty} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity(""), ctx.now)

      assert {:error, spaces} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("   "), ctx.now)

      assert errors_on(empty) == %{activity_token: ["can't be blank"]}
      assert errors_on(spaces) == %{activity_token: ["can't be blank"]}
    end

    test "an iPhone follow with nothing is refused for both fields", ctx do
      assert {:error, changeset} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, %{}, ctx.now)

      assert errors_on(changeset) == %{
               activity_token: ["can't be blank"],
               environment: ["can't be blank"]
             }
    end

    test "an unknown or missing environment is refused", ctx do
      assert {:error, unknown} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity("a", "staging"),
                 ctx.now
               )

      assert {:error, missing} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity("a", nil),
                 ctx.now
               )

      assert errors_on(unknown) == %{environment: ["is invalid"]}
      assert errors_on(missing) == %{environment: ["can't be blank"]}
    end

    test "a token of 4096 characters is kept and one more is refused", ctx do
      longest = String.duplicate("a", 4096)

      assert {:ok, %{activity_token: ^longest}} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity(longest), ctx.now)

      assert {:error, changeset} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity(longest <> "a"),
                 ctx.now
               )

      assert errors_on(changeset) == %{activity_token: ["should be at most 4096 character(s)"]}
      assert row(ctx.iphone, ctx.goal).activity_token == longest
    end

    test "a token that is not text, or that cannot be stored, is refused", ctx do
      assert {:error, number} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity(12), ctx.now)

      assert {:error, nul} =
               GoalProgress.follow(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity(<<"a", 0>>),
                 ctx.now
               )

      assert errors_on(number) == %{activity_token: ["is invalid"]}
      assert errors_on(nul) == %{activity_token: ["contains characters that are not allowed"]}
    end

    test "an Android follow stores no token", ctx do
      assert {:ok, bare} =
               GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      assert {:ok, sent} =
               GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, activity("a"), ctx.now)

      assert is_nil(bare.activity_token)
      assert is_nil(sent.activity_token)

      assert %{activity_token: nil, environment: nil, ended_at: nil} = row(ctx.android, ctx.goal)
    end

    test "an Android follow never judges a token it drops", ctx do
      over_long = activity(String.duplicate("a", 4097), "staging")

      assert {:ok, %{activity_token: nil, environment: nil}} =
               GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, over_long, ctx.now)
    end

    test "inspecting a follow hides its token", ctx do
      {:ok, follower} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("secret-a"), ctx.now)

      {:error, changeset} =
        GoalProgress.follow(
          ctx.scope,
          ctx.iphone,
          ctx.goal.id,
          activity("secret-b", "staging"),
          ctx.now
        )

      refute inspect(follower) =~ "secret-a"
      refute inspect(changeset) =~ "secret-b"
    end
  end

  describe "replace_token/5" do
    setup ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("old"), ctx.now)
      :ok
    end

    test "a new activity token replaces the old one and does not start the 12 hours again", ctx do
      later = hours_later(ctx.now, 2)

      assert {:ok, _} =
               GoalProgress.replace_token(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity("new", "sandbox"),
                 later
               )

      started = ctx.now

      assert %{activity_token: "new", environment: :sandbox, started_at: ^started} =
               row(ctx.iphone, ctx.goal)
    end

    test "leaves another device's token for the same goal alone", ctx do
      ipad = device_fixture(ctx.scope, %{device_class: :tablet, name: "iPad"})
      {:ok, _} = GoalProgress.follow(ctx.scope, ipad, ctx.goal.id, activity("ipad"), ctx.now)

      {:ok, _} =
        GoalProgress.replace_token(ctx.scope, ctx.iphone, ctx.goal.id, activity("new"), ctx.now)

      assert row(ipad, ctx.goal).activity_token == "ipad"
    end

    test "an invalid token is refused and the old one is kept", ctx do
      assert {:error, missing} =
               GoalProgress.replace_token(ctx.scope, ctx.iphone, ctx.goal.id, %{}, ctx.now)

      assert {:error, blank} =
               GoalProgress.replace_token(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity(nil),
                 ctx.now
               )

      # The stored values must not stand in for the ones that were not sent.
      assert errors_on(missing) == %{
               activity_token: ["can't be blank"],
               environment: ["can't be blank"]
             }

      assert errors_on(blank) == %{activity_token: ["can't be blank"]}
      assert row(ctx.iphone, ctx.goal).activity_token == "old"
    end

    test "a goal the device does not follow answers not found", ctx do
      other = goal_fixture(ctx.column)

      assert GoalProgress.replace_token(ctx.scope, ctx.iphone, other.id, activity("a"), ctx.now) ==
               {:error, :not_found}
    end

    test "a follow that was stopped answers not found and stays ended", ctx do
      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now)

      assert GoalProgress.replace_token(
               ctx.scope,
               ctx.iphone,
               ctx.goal.id,
               activity("a"),
               ctx.now
             ) == {:error, :not_found}

      assert %{activity_token: nil, ended_at: %DateTime{}} = row(ctx.iphone, ctx.goal)
    end

    test "a follow of 12 hours ago answers not found", ctx do
      assert GoalProgress.replace_token(
               ctx.scope,
               ctx.iphone,
               ctx.goal.id,
               activity("a"),
               hours_later(ctx.now, 12)
             ) == {:error, :not_found}

      assert row(ctx.iphone, ctx.goal).activity_token == "old"
    end

    test "a goal just finished still takes a token until its follow is ended", ctx do
      complete!(ctx.goal)

      assert {:ok, %{activity_token: "last"}} =
               GoalProgress.replace_token(
                 ctx.scope,
                 ctx.iphone,
                 ctx.goal.id,
                 activity("last"),
                 ctx.now
               )
    end

    test "an Android device has no token to replace", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      assert GoalProgress.replace_token(
               ctx.scope,
               ctx.android,
               ctx.goal.id,
               activity("a"),
               ctx.now
             ) == {:error, :not_found}

      assert is_nil(row(ctx.android, ctx.goal).activity_token)
    end

    test "another person cannot replace it, with their own device or with this one", ctx do
      stranger = user_fixture()
      {:ok, _} = Boards.add_user_to_board(ctx.board, stranger, :modify, ctx.user)
      their_scope = user_scope_fixture(stranger)
      their_phone = device_fixture(their_scope)

      assert GoalProgress.replace_token(
               their_scope,
               their_phone,
               ctx.goal.id,
               activity("a"),
               ctx.now
             ) == {:error, :not_found}

      assert GoalProgress.replace_token(
               their_scope,
               ctx.iphone,
               ctx.goal.id,
               activity("a"),
               ctx.now
             ) == {:error, :not_found}

      assert row(ctx.iphone, ctx.goal).activity_token == "old"
    end

    test "a revoked device is refused", ctx do
      {:ok, _} = Devices.revoke_device(ctx.scope, ctx.iphone, ctx.now)

      assert GoalProgress.replace_token(
               ctx.scope,
               ctx.iphone,
               ctx.goal.id,
               activity("a"),
               ctx.now
             ) == {:error, :revoked}
    end
  end

  describe "stop/4" do
    test "stop ends it, and stopping twice is fine", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      stopped = hours_later(ctx.now, 1)

      assert GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, stopped) == :ok

      assert %{ended_at: ^stopped, activity_token: nil, environment: nil} =
               row(ctx.iphone, ctx.goal)

      assert GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, hours_later(ctx.now, 2)) == :ok
      assert row(ctx.iphone, ctx.goal).ended_at == stopped
      assert live_ids(ctx.goal, stopped) == []
    end

    test "leaves the person's other device and other goals alone", ctx do
      other = goal_fixture(ctx.column)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, other.id, activity("b"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now)

      assert live_ids(ctx.goal, ctx.now) == [ctx.android.id]
      assert live_ids(other, ctx.now) == [ctx.iphone.id]
    end

    test "a goal never followed is fine", ctx do
      assert GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now) == :ok
      assert row_count(ctx.iphone) == 0
    end

    test "another person cannot stop it", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      stranger = user_scope_fixture()

      assert GoalProgress.stop(stranger, ctx.iphone, ctx.goal.id, ctx.now) == :ok
      assert GoalProgress.stop(stranger, device_fixture(stranger), ctx.goal.id, ctx.now) == :ok
      assert live_ids(ctx.goal, ctx.now) == [ctx.iphone.id]
    end
  end

  describe "a deleted goal" do
    test "its follows stay to be ended, but are not live", ctx do
      other = goal_fixture(ctx.column)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, other.id, activity("b"), ctx.now)

      Repo.delete!(ctx.goal)

      assert %{ended_at: nil, activity_token: "a"} = row(ctx.iphone, ctx.goal)
      assert %{ended_at: nil} = row(ctx.android, ctx.goal)
      assert live_ids(ctx.goal, ctx.now) == []
      assert live_ids(other, ctx.now) == [ctx.iphone.id]
    end

    test "it takes no place on the device", ctx do
      [first | _] = follow_goals!(ctx.scope, ctx.iphone, ctx.column, 5, ctx.now)
      Repo.delete!(first)

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("6"), ctx.now)
    end

    test "stopping after that answers as already stopped", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      Repo.delete!(ctx.goal)

      assert GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now) == :ok
    end

    test "replacing the token after that answers not found", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      Repo.delete!(ctx.goal)

      assert GoalProgress.replace_token(
               ctx.scope,
               ctx.iphone,
               ctx.goal.id,
               activity("b"),
               ctx.now
             ) == {:error, :not_found}
    end
  end

  describe "ends_at/1" do
    test "is 12 hours after the follow started", ctx do
      {:ok, follower} =
        GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)

      assert GoalProgress.ends_at(follower) == hours_later(ctx.now, 12)
    end
  end

  describe "losing the board" do
    test "a person removed from the board and added back is not following any more", ctx do
      %{owner: owner, board: board, goal: goal} = shared_board(ctx.user)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)

      {:ok, _} = Boards.remove_user_from_board(board, ctx.user, owner)
      assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = row(ctx.iphone, goal)
      assert live_ids(goal, ctx.now) == []

      {:ok, _} = Boards.add_user_to_board(board, ctx.user, :modify, owner)
      assert live_ids(goal, ctx.now) == []

      assert {:ok, _} =
               GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("b"), ctx.now)

      assert live_ids(goal, ctx.now) == [ctx.iphone.id]
    end

    test "ends on every device of that person, and nobody else's", ctx do
      %{owner: owner, board: board, goal: goal} = shared_board(ctx.user)
      owner_scope = user_scope_fixture(owner)
      owner_phone = device_fixture(owner_scope)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, goal.id, %{}, ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now)
      {:ok, _} = GoalProgress.follow(owner_scope, owner_phone, goal.id, activity("c"), ctx.now)

      {:ok, _} = Boards.remove_user_from_board(board, ctx.user, owner)

      assert live_ids(goal, ctx.now) == [owner_phone.id]
      assert live_ids(ctx.goal, ctx.now) == [ctx.iphone.id]
    end

    test "a downgrade to read-only keeps the follow", ctx do
      %{owner: owner, board: board, goal: goal} = shared_board(ctx.user)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)

      {:ok, _} = Boards.update_user_access(board, ctx.user, :read_only, owner)

      assert live_ids(goal, ctx.now) == [ctx.iphone.id]
    end

    test "an org-admin who loses only the board row keeps the follow", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user, :org_admin)
      board = organization |> org_workspace_fixture() |> place_board_in_workspace()
      goal = board |> column_fixture() |> goal_fixture()
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)

      assert GoalProgress.end_for_former_member(ctx.user.id, [board.id], ctx.now) == 0
      assert live_ids(goal, ctx.now) == [ctx.iphone.id]
    end

    test "an org-admin who leaves the Organization loses the follow", ctx do
      organization = organization_fixture()
      organization_member_fixture(organization, ctx.user, :org_admin)
      organization_member_fixture(organization, user_fixture(), :org_admin)
      board = organization |> org_workspace_fixture() |> place_board_in_workspace()
      goal = board |> column_fixture() |> goal_fixture()
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now)

      {:ok, _} = Organizations.remove_org_admin(admin_fixture(), organization, ctx.user)

      assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = row(ctx.iphone, goal)
      assert live_ids(ctx.goal, ctx.now) == [ctx.iphone.id]
    end
  end

  describe "ending follows" do
    test "end_for_devices/2 ends every follow of those devices and counts them", ctx do
      other = goal_fixture(ctx.column)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, other.id, activity("b"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)

      assert GoalProgress.end_for_devices([ctx.iphone.id], ctx.now) == 2
      assert GoalProgress.end_for_devices([ctx.iphone.id], ctx.now) == 0
      assert GoalProgress.end_for_devices([], ctx.now) == 0
      assert live_ids(ctx.goal, ctx.now) == [ctx.android.id]
    end

    test "end_for_former_member/3 keeps the boards the person still reads", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)

      assert GoalProgress.end_for_former_member(ctx.user.id, [ctx.board.id], ctx.now) == 0
      assert live_ids(ctx.goal, ctx.now) == [ctx.iphone.id]
    end

    test "end_on_boards/3 ends them all the same, on those boards only", ctx do
      %{goal: elsewhere} = shared_board(ctx.user)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, elsewhere.id, activity("b"), ctx.now)

      assert GoalProgress.end_on_boards(ctx.user.id, [ctx.board.id], ctx.now) == 1
      assert GoalProgress.end_on_boards(ctx.user.id, [], ctx.now) == 0
      assert live_ids(ctx.goal, ctx.now) == []
      assert live_ids(elsewhere, ctx.now) == [ctx.iphone.id]
    end
  end

  describe "telemetry" do
    setup do
      attach_telemetry(@followed)
      :ok
    end

    test "a follow emits its platform and nothing else", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      assert_receive {:telemetry_event, @followed, %{count: 1}, ios}
      assert ios == %{via: :ios}

      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.android, ctx.goal.id, %{}, ctx.now)
      assert_receive {:telemetry_event, @followed, %{count: 1}, android}
      assert android == %{via: :android}
    end

    test "a refused follow, a new token and a stop emit nothing", ctx do
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, activity("a"), ctx.now)
      assert_receive {:telemetry_event, @followed, _measurements, _metadata}

      {:error, _} = GoalProgress.follow(ctx.scope, ctx.iphone, ctx.goal.id, %{}, ctx.now)
      {:error, _} = GoalProgress.follow(ctx.scope, ctx.iphone, -1, activity("a"), ctx.now)

      {:ok, _} =
        GoalProgress.replace_token(ctx.scope, ctx.iphone, ctx.goal.id, activity("b"), ctx.now)

      :ok = GoalProgress.stop(ctx.scope, ctx.iphone, ctx.goal.id, ctx.now)

      refute_receive {:telemetry_event, @followed, _measurements, _metadata}, 20
    end
  end
end

defmodule Kanban.Push.GoalProgressRaceTest do
  @moduledoc """
  What two sessions at the same moment do to a device's follows.

  The sandbox never commits, so these sessions could not see sandboxed rows.
  This module checks out unsandboxed connections and commits its fixtures,
  which is why it is not async; `on_exit` deletes them, and the device's
  follows go with the user.
  """
  use ExUnit.Case, async: false

  import Ecto.Query
  import Kanban.CommittedBoards

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.DevicesFixtures
  alias Kanban.LockSessions
  alias Kanban.Push.GoalProgress
  alias Kanban.Push.GoalProgressFollower
  alias Kanban.Push.GoalProgressQueue
  alias Kanban.Repo
  alias Kanban.WorkspacesFixtures

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    uniq = System.unique_integer([:positive])
    on_exit(fn -> delete_committed(uniq) end)

    user = committed_user("follower", uniq)
    workspace = WorkspacesFixtures.personal_workspace_fixture(user)
    %{board: board} = committed_board(workspace, user, uniq)
    column = Repo.get_by!(Column, board_id: board.id, name: "First")
    scope = Scope.for_user(user)

    %{
      scope: scope,
      board: board,
      column: column,
      device: DevicesFixtures.device_fixture(scope),
      goal: insert_task(column, type: :goal, position: 1)
    }
  end

  # Follows in its own session, for real, and returns the result.
  defp start_follow(ctx, goal, token) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      GoalProgress.follow(ctx.scope, ctx.device, goal.id, %{
        "activity_token" => token,
        "environment" => "production"
      })
    end)
  end

  # Two follows that both wait for the device's row, the first one ahead.
  defp follow_at_once(ctx, {first_goal, first_token}, {second_goal, second_token}) do
    holder = LockSessions.hold(ctx.device, "FOR UPDATE")
    LockSessions.await_lock_waiters(0)
    first = start_follow(ctx, first_goal, first_token)
    LockSessions.await_lock_waiters(1)
    second = start_follow(ctx, second_goal, second_token)
    LockSessions.await_lock_waiters(2)
    LockSessions.release(holder)

    {Task.await(first), Task.await(second)}
  end

  defp tokens(device) do
    from(f in GoalProgressFollower,
      where: f.device_id == ^device.id,
      order_by: f.id,
      select: f.activity_token
    )
    |> Repo.all()
  end

  defp only_follow(device), do: Repo.get_by!(GoalProgressFollower, device_id: device.id)

  test "two follows at once keep one row", ctx do
    assert {{:ok, first}, {:ok, second}} =
             follow_at_once(ctx, {ctx.goal, "one"}, {ctx.goal, "one"})

    assert first.id == second.id
    assert tokens(ctx.device) == ["one"]
  end

  test "the newer token wins", ctx do
    assert {{:ok, _}, {:ok, _}} =
             follow_at_once(ctx, {ctx.goal, "older"}, {ctx.goal, "newer"})

    assert tokens(ctx.device) == ["newer"]
  end

  test "two follows at once cannot both take the last place", ctx do
    held = for i <- 2..5, do: insert_task(ctx.column, type: :goal, position: i)

    for goal <- held do
      attrs = %{"activity_token" => "held", "environment" => "sandbox"}
      {:ok, _} = GoalProgress.follow(ctx.scope, ctx.device, goal.id, attrs)
    end

    other = insert_task(ctx.column, type: :goal, position: 6)

    assert {{:ok, _}, {:error, :too_many_followed_goals}} =
             follow_at_once(ctx, {ctx.goal, "fifth"}, {other, "sixth"})

    assert tokens(ctx.device) == ["held", "held", "held", "held", "fifth"]
  end

  # Runs both in their own sessions while the follow's row is held, the first ahead.
  defp at_once(follower, first, second) do
    holder = LockSessions.hold(follower, "FOR UPDATE")
    LockSessions.await_lock_waiters(0)
    one = in_session(first)
    LockSessions.await_lock_waiters(1)
    two = in_session(second)
    LockSessions.await_lock_waiters(2)
    LockSessions.release(holder)
    {Task.await(one), Task.await(two)}
  end

  defp in_session(fun) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)
      fun.()
    end)
  end

  # The jobs of the follow, as the key of their args.
  defp follow_jobs(follower) do
    from(j in Oban.Job, where: j.queue == "push", select: j.args)
    |> Repo.all()
    |> Enum.flat_map(&Map.to_list/1)
    |> Enum.filter(&match?({key, id} when key != "goal_id" and id == follower.id, &1))
    |> Enum.map(&elem(&1, 0))
  end

  test "two changes at once give a follow one turn", ctx do
    {:ok, follower} = ctx |> start_follow(ctx.goal, "live") |> Task.await()
    change = fn -> GoalProgressQueue.queue_turns(ctx.goal.id) end

    assert at_once(follower, change, change) == {:ok, :ok}

    assert follow_jobs(follower) == ["follower_id"]
  end

  test "a change while the person is removed gives no turn to the ended follow", ctx do
    {:ok, follower} = ctx |> start_follow(ctx.goal, "live") |> Task.await()
    remove = fn -> GoalProgress.end_on_boards(ctx.scope.user.id, [ctx.board.id]) end

    assert {_removed, :ok} =
             at_once(follower, remove, fn -> GoalProgressQueue.queue_turns(ctx.goal.id) end)

    assert follow_jobs(follower) == ["ended_follower_id"]
    assert %{ended_at: %DateTime{}, activity_token: "live"} = only_follow(ctx.device)
  end

  test "a goal deleted between the follow's checks and its insert answers not found", ctx do
    LockSessions.attach_pauses()

    follow = fn ->
      GoalProgress.follow(ctx.scope, ctx.device, ctx.goal.id, %{
        "activity_token" => "late",
        "environment" => "production"
      })
    end

    session = LockSessions.start_paused(follow, "goal_progress_followers")
    Kanban.Tasks.Task |> where([t], t.id == ^ctx.goal.id) |> Repo.delete_all()
    LockSessions.resume(session)

    assert LockSessions.result(session) == {:error, :not_found}
    assert tokens(ctx.device) == []
  end

  test "a goal deleted while the follow waits for its device answers not found", ctx do
    holder = LockSessions.hold(ctx.device, "FOR UPDATE")
    LockSessions.await_lock_waiters(0)
    waiting = start_follow(ctx, ctx.goal, "late")
    LockSessions.await_lock_waiters(1)

    Kanban.Tasks.Task |> where([t], t.id == ^ctx.goal.id) |> Repo.delete_all()
    LockSessions.release(holder)

    assert Task.await(waiting) == {:error, :not_found}
    assert tokens(ctx.device) == []
  end

  # Takes the person off the board in its own session, for real, ends their
  # follows with `end_follows`, and commits when it is sent `:commit`.
  defp start_removal(ctx, end_follows) do
    %{board: board, scope: %{user: user}} = ctx

    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Repo.transact(fn ->
        BoardUser |> Repo.get_by!(board_id: board.id, user_id: user.id) |> Repo.delete!()
        ended = end_follows.(user.id, [board.id])
        receive do: (:commit -> {:ok, ended})
      end)
    end)
  end

  # A follow that reads the access just before the removal takes it away.
  defp follow_before_removal(ctx, end_follows) do
    holder = LockSessions.hold(ctx.device, "FOR UPDATE")
    LockSessions.await_lock_waiters(0)
    follow = start_follow(ctx, ctx.goal, "late")
    LockSessions.await_lock_waiters(1)
    removal = start_removal(ctx, end_follows)
    LockSessions.await_lock_waiters(2)
    LockSessions.release(holder)
    send(removal.pid, :commit)

    {Task.await(follow), Task.await(removal)}
  end

  test "a removal from the board ends a follow stored just before it", ctx do
    assert {{:ok, _follower}, {:ok, 1}} =
             follow_before_removal(ctx, &GoalProgress.end_for_former_member/2)

    assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = only_follow(ctx.device)
  end

  test "a removal from the Organization ends a follow stored just before it", ctx do
    assert {{:ok, _follower}, {:ok, 1}} =
             follow_before_removal(ctx, &GoalProgress.end_on_boards/2)

    assert %{ended_at: %DateTime{}, message_due_at: %DateTime{}} = only_follow(ctx.device)
  end

  test "a follow that waits for a removal from the board is refused", ctx do
    test_pid = self()

    removal =
      start_removal(ctx, fn user_id, boards ->
        ended = GoalProgress.end_for_former_member(user_id, boards)
        send(test_pid, :ended)
        ended
      end)

    assert_receive :ended, 5_000
    follow = start_follow(ctx, ctx.goal, "late")
    LockSessions.await_lock_waiters(1)
    send(removal.pid, :commit)

    assert Task.await(follow) == {:error, :not_found}
    assert Task.await(removal) == {:ok, 0}
    assert tokens(ctx.device) == []
  end
end
