defmodule Kanban.Agents.NameChangesTest do
  @moduledoc """
  The wake-up for the open agent pages when a name they show beside an agent's tasks
  changes (D540): it goes to the boards where the name can show, and to no other.
  """
  use Kanban.DataCase, async: true

  import Ecto.Changeset, only: [change: 2]
  import Kanban.AccountsFixtures
  import Kanban.AgentSessionsFixtures
  import Kanban.BoardsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts
  alias Kanban.Agents.NameChanges
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Targets
  alias Kanban.Tasks

  setup do
    user = user_fixture()
    {board, column} = board(user)
    %{user: user, scope: user_scope_fixture(user), board: board, column: column}
  end

  defp board(owner) do
    board = ai_optimized_board_fixture(owner)
    Phoenix.PubSub.subscribe(Kanban.PubSub, "agents:#{board.id}")
    {board, board |> Columns.list_columns() |> Enum.find(&(&1.name == "Doing"))}
  end

  # The messages so far as {event, board id}. A broadcast is delivered before it returns.
  defp sent(messages \\ []) do
    receive do
      {Kanban.Agents, event, board_id} -> sent([{event, board_id} | messages])
    after
      0 -> Enum.sort(messages)
    end
  end

  test "a new user name goes once to each board where an agent of theirs can show", ctx do
    other = user_fixture()

    made = %{created_by_agent: "Claude", created_by_id: ctx.user.id}
    assigned = %{assigned_to_id: ctx.user.id}

    boards =
      for attrs <- [made, assigned] do
        {board, column} = board(other)
        for _twice <- 1..2, do: task_fixture(column, attrs)
        board.id
      end

    {completed_on, column} = board(other)

    column
    |> task_fixture()
    |> change(completed_by_agent: "Claude", completed_by_id: ctx.user.id)
    |> Repo.update!()

    # Work the person made by hand, and other people's work, name no agent of theirs.
    task_fixture(ctx.column, %{created_by_id: ctx.user.id})
    task_fixture(ctx.column, %{created_by_agent: "Claude", created_by_id: other.id})
    sent()

    {:ok, _} = Accounts.update_user_name(ctx.user, %{name: "Renamed Person"})
    assert sent() == Enum.sort(for id <- [completed_on.id | boards], do: {:owner_renamed, id})
  end

  test "a new user name goes to a board with a task they completed themselves", ctx do
    {completed_on, column} = board(user_fixture())
    complete_by_hand(column, ctx.user)
    sent()

    {:ok, _} = Accounts.update_user_name(ctx.user, %{name: "Renamed Person"})
    assert sent() == [{:owner_renamed, completed_on.id}]
  end

  test "a new email goes out only for a user without a name", ctx do
    complete_by_hand(ctx.column, ctx.user)

    change_email = fn user ->
      email = unique_user_email()

      token =
        extract_user_token(
          &Accounts.deliver_user_update_email_instructions(%{user | email: email}, user.email, &1)
        )

      sent()
      assert {:ok, %{email: ^email} = changed} = Accounts.update_user_email(user, token)
      changed
    end

    named = ctx.user |> change(name: "Ada Person") |> Repo.update!() |> change_email.()
    assert sent() == []

    nameless = named |> change(name: nil) |> Repo.update!() |> change_email.()
    assert sent() == [{:owner_renamed, ctx.board.id}]

    assert Accounts.update_user_email(nameless, "oops") == {:error, :transaction_aborted}
    assert sent() == []
  end

  test "a deleted account goes to a board its person has left, once it is gone", ctx do
    leaver = user_fixture()
    complete_by_hand(ctx.column, leaver)
    sent()
    scope = user_scope_fixture(leaver)
    delete = &Accounts.delete_own_account(scope, &1, "delete my account")

    assert delete.("wrong password") == {:error, :invalid_password}
    assert sent() == []

    assert {:ok, _} = delete.(valid_user_password())
    assert sent() == [{:owner_renamed, ctx.board.id}]
  end

  test "an account a site admin deletes goes to the boards that show its person", ctx do
    admin = admin_fixture()
    leaver = user_fixture()
    complete_by_hand(ctx.column, leaver)
    sent()

    assert {:error, _reason} = Accounts.delete_user(leaver, user_fixture())
    assert sent() == []

    assert {:ok, _} = Accounts.delete_user(leaver, admin)
    assert sent() == [{:owner_renamed, ctx.board.id}]
  end

  defp complete_by_hand(column, user),
    do: column |> task_fixture() |> change(completed_by_id: user.id) |> Repo.update!()

  test "a new user name goes to a board with a session of theirs", ctx do
    ctx.user |> session_token_fixture(ctx.board) |> live_session_fixture()
    sent()

    {:ok, _} = Accounts.update_user_name(ctx.user, %{name: "Renamed Person"})
    assert sent() == [{:owner_renamed, ctx.board.id}]
  end

  test "a new user name goes to a board with an after-goal step their agent reported (D551)",
       ctx do
    {reported_on, column} = board(user_fixture())

    goal =
      column
      |> task_fixture(%{type: :goal})
      |> change(after_goal_status: :pending)
      |> Repo.update!()

    {:ok, _} =
      Tasks.report_after_goal(goal, %{"exit_code" => 1}, agent: {"Claude", ctx.user.id})

    sent()

    {:ok, _} = Accounts.update_user_name(ctx.user, %{name: "Renamed Person"})
    assert sent() == [{:owner_renamed, reported_on.id}]
  end

  test "a target's name, date, archive and goals go to the boards of its goals", ctx do
    {second, second_column} = board(ctx.user)
    {_without_a_goal, _column} = board(ctx.user)
    target = delivery_target_fixture(ctx.user)

    [goal, other] =
      for column <- [ctx.column, second_column], do: task_fixture(column, %{type: :goal})

    {:ok, _} = Targets.assign_goal(ctx.scope, goal, target)
    assert sent() == [{:target_changed, ctx.board.id}]
    {:ok, _} = Targets.assign_goal(ctx.scope, other, target)
    assert sent() == [{:target_changed, second.id}]

    both = Enum.sort(for board <- [ctx.board, second], do: {:target_changed, board.id})

    for attrs <- [%{name: "Summer release"}, %{target_date: ~D[2020-01-01]}] do
      {:ok, _} = Targets.update_target(ctx.scope, Repo.reload!(target), attrs)
      assert sent() == both
    end

    for goal <- [goal, other],
        do: {:ok, _} = goal |> Repo.reload!() |> Tasks.update_task(%{status: :completed})

    sent()
    {:ok, _} = Targets.archive_target(ctx.scope, target.id)
    assert sent() == both
    {:ok, _} = Targets.unarchive_target(ctx.scope, target.id)
    assert sent() == both

    {:ok, _} = Targets.unassign_goal(ctx.scope, Repo.reload!(goal))
    assert sent() == [{:target_changed, ctx.board.id}]
  end

  test "a new board name goes to that board alone", ctx do
    board(ctx.user)
    {:ok, _} = Boards.update_board(ctx.board, %{name: "Renamed board"}, ctx.user)
    assert sent() == [{:board_renamed, ctx.board.id}]
  end

  test "a refused change, and one that changes nothing shown, send nothing", ctx do
    target = delivery_target_fixture(ctx.user)
    goal = task_fixture(ctx.column, %{type: :goal})
    {:ok, _} = Targets.assign_goal(ctx.scope, goal, target)
    task_fixture(ctx.column, %{assigned_to_id: ctx.user.id})
    sent()

    {:error, _} = Accounts.update_user_name(ctx.user, %{name: String.duplicate("a", 500)})
    {:ok, _} = Accounts.update_user_name(ctx.user, %{name: ctx.user.name})
    {:error, _} = Boards.update_board(ctx.board, %{name: nil}, ctx.user)
    {:error, _} = Boards.update_board(ctx.board, %{name: "Mine"}, user_fixture())
    {:ok, _} = Boards.update_board(ctx.board, %{description: "More to read"}, ctx.user)
    {:error, _} = Targets.update_target(ctx.scope, target, %{name: nil})
    {:ok, _} = Targets.update_target(ctx.scope, target, %{description: "More to read"})

    assert sent() == []
    assert NameChanges.goal_retargeted(ctx.board.id) == :ok
    assert sent() == [{:target_changed, ctx.board.id}]
  end
end
