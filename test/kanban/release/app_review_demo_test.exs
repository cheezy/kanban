defmodule Kanban.Release.AppReviewDemoTest do
  use Kanban.DataCase, async: true

  import ExUnit.CaptureIO
  import Kanban.AccountsFixtures

  alias Kanban.Accounts
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Decisions
  alias Kanban.Devices.Device
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Release
  alias Kanban.Release.AppReviewDemo
  alias Kanban.Release.AppReviewDemo.Content
  alias Kanban.Reviews
  alias Kanban.Tasks

  defp demo_email, do: "app-review-#{System.unique_integer([:positive])}@example.com"

  # Runs `AppReviewDemo.create/1`, returning its result and the printed password.
  defp create_demo(email) do
    {result, output} = with_io(fn -> AppReviewDemo.create(email) end)
    [_, password] = Regex.run(~r/^Password: (\S+)$/m, output)
    {result, password, output}
  end

  defp demo_user(email), do: Accounts.get_user_by_email(email)
  defp scope_for(user), do: Scope.for_user(user)

  defp demo_board(user) do
    [board] = user |> Boards.list_boards() |> Enum.filter(&(&1.name == Content.board_name()))
    board
  end

  defp tasks_in(board, column_name) do
    column = board |> Columns.list_columns() |> Enum.find(&(&1.name == column_name))
    Tasks.list_tasks(column)
  end

  defp pending_reviews(user), do: Reviews.list_pending_reviews(scope: scope_for(user))

  describe "create/1" do
    test "makes a confirmed user whose printed password signs in, with no Organization" do
      email = demo_email()

      assert {{:ok, %{user_id: user_id, board_id: board_id}}, password, output} =
               create_demo(email)

      assert output =~ "Email:    #{email}"
      assert byte_size(password) >= 24

      user = demo_user(email)
      assert user.id == user_id
      assert user.confirmed_at
      assert %User{id: ^user_id} = Accounts.get_user_by_email_and_password(email, password)
      assert Accounts.get_user_by_email_and_password(email, "not-the-password") == nil
      refute Accounts.two_factor_enabled?(user)

      refute from(m in OrganizationMember, where: m.user_id == ^user.id) |> Repo.exists?()
      assert [%{id: ^board_id}] = Boards.list_boards(user)
    end

    test "never puts the password in the return value" do
      {result, password, _output} = create_demo(demo_email())

      refute inspect(result) =~ password
    end

    test "builds a board with five tasks in Review, each with a report and a diff" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)
      user = demo_user(email)

      names = user |> demo_board() |> Columns.list_columns() |> Enum.map(& &1.name)
      assert Enum.sort(names) == ~w(Backlog Doing Done Ready Review)

      reviews = pending_reviews(user)
      assert length(reviews) >= 5

      for task <- reviews do
        assert task.completion_summary =~ ~r/\S/
        assert task.review_report =~ "## Acceptance criteria status"
        assert [%{"path" => _, "diff" => "---" <> _} | _] = task.changed_files
        assert task.review_requested_at
        assert task.reviewer_result["status"] == "approved"
      end
    end

    test "each Review task opens on the review screen and can be approved on a phone" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)
      user = demo_user(email)
      scope = scope_for(user)

      for task <- pending_reviews(user) do
        assert {:ok, reviewable} = Reviews.get_reviewable_task(scope, task.id)
        review = Reviews.mobile_review(reviewable, %Device{device_class: :phone})

        assert review.approvable_here
        assert [_ | _] = review.files
        assert [_ | _] = review.verdicts
      end
    end

    test "spreads tasks over every column under three goals" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)
      board = email |> demo_user() |> demo_board()

      for name <- ~w(Backlog Ready Doing Review Done) do
        assert tasks_in(board, name) != [], "no task in #{name}"
      end

      goals = board |> tasks_in("Backlog") |> Enum.filter(&(&1.type == :goal))
      assert length(goals) == 3
    end

    test "has an agent at work now, with a recent claim" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)
      board = email |> demo_user() |> demo_board()

      assert [task] = tasks_in(board, "Doing")
      assert task.claimed_by_agent == "Atlas"
      assert DateTime.diff(DateTime.utc_now(), task.claimed_at) in 0..3600
      assert DateTime.compare(task.claim_expires_at, DateTime.utc_now()) == :gt

      %{summary: summary} = email |> demo_user() |> scope_for() |> Decisions.build_with_summary()
      assert summary.agents_working == 1
    end

    test "lists the Review tasks as decisions on the Now screen" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)
      scope = email |> demo_user() |> scope_for()

      %{items: items, summary: summary} = Decisions.build_with_summary(scope)

      assert summary.waiting >= 5
      reviews = Enum.filter(items, &(&1.kind == :review))
      assert length(reviews) >= 5
      assert Enum.all?(reviews, &(:approve in &1.actions))
      assert Decisions.review_queue(scope) |> length() >= 5
    end

    test "refuses an email that is taken, and changes nothing" do
      existing = user_fixture()
      users_before = Repo.aggregate(User, :count)
      boards_before = Boards.list_boards(existing)

      for email <- [existing.email, String.upcase(existing.email)] do
        {result, output} = with_io(fn -> AppReviewDemo.create(email) end)

        assert result == {:error, :email_taken}
        refute output =~ "Password"
      end

      assert Repo.aggregate(User, :count) == users_before
      assert Boards.list_boards(existing) == boards_before
    end

    test "a second create for the same email is refused" do
      email = demo_email()
      {{:ok, _ids}, password, _output} = create_demo(email)
      users = Repo.aggregate(User, :count)

      assert capture_io(fn -> assert AppReviewDemo.create(email) == {:error, :email_taken} end) ==
               ""

      assert Repo.aggregate(User, :count) == users
      assert email |> demo_user() |> Boards.list_boards() |> length() == 1
      assert Accounts.get_user_by_email_and_password(email, password)
    end

    test "an invalid email changes nothing and prints no password" do
      users = Repo.aggregate(User, :count)

      {result, output} = with_io(fn -> AppReviewDemo.create("not an email") end)

      assert {:error, {:invalid_user, [:email]}} = result
      assert output == ""
      assert Repo.aggregate(User, :count) == users
    end
  end

  describe "reset/1" do
    test "puts the board back after a review is approved, and keeps the password" do
      email = demo_email()
      {{:ok, %{board_id: old_board_id}}, password, _output} = create_demo(email)
      user = demo_user(email)
      scope = scope_for(user)

      [task | _] = pending_reviews(user)
      assert {:ok, _task} = Reviews.approve_review(scope, task)
      assert length(pending_reviews(user)) == length(Content.goals() |> review_specs()) - 1

      assert {:ok, %{user_id: user_id, board_id: new_board_id}} = AppReviewDemo.reset(email)

      assert user_id == user.id
      refute new_board_id == old_board_id
      assert length(pending_reviews(user)) >= 5
      assert [%{id: ^new_board_id}] = Boards.list_boards(user)
      assert Accounts.get_user_by_email_and_password(email, password)
    end

    test "prints nothing and leaves one Doing task with an agent" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)

      assert capture_io(fn -> assert {:ok, _ids} = AppReviewDemo.reset(email) end) == ""

      board = email |> demo_user() |> demo_board()
      assert [%{claimed_by_agent: "Atlas"}] = tasks_in(board, "Doing")
    end

    test "answers :not_found for an unknown email" do
      assert AppReviewDemo.reset(demo_email()) == {:error, :not_found}
    end

    test "answers :not_found for a user with no demo board, and adds none" do
      user = user_fixture()

      assert AppReviewDemo.reset(user.email) == {:error, :not_found}
      assert Boards.list_boards(user) == []
    end

    test "never touches another user's board with the same name" do
      email = demo_email()
      {{:ok, _ids}, _password, _output} = create_demo(email)

      other = user_fixture()
      {:ok, other_board} = Boards.create_ai_optimized_board(other, %{name: Content.board_name()})

      assert {:ok, _ids} = AppReviewDemo.reset(email)

      assert [%{id: other_id}] = Boards.list_boards(other)
      assert other_id == other_board.id
      assert {:ok, %{id: ^other_id}} = Boards.get_board(other_board.id, other)
    end
  end

  describe "Kanban.Release wrappers" do
    test "create_app_review_demo/1 and reset_app_review_demo/1 run the same code" do
      email = demo_email()

      {result, output} = with_io(fn -> Release.create_app_review_demo(email) end)

      assert {:ok, %{user_id: _, board_id: _}} = result
      assert output =~ "Password: "
      assert {:ok, %{board_id: board_id}} = Release.reset_app_review_demo(email)
      assert [%{id: ^board_id}] = email |> demo_user() |> Boards.list_boards()
      assert Release.reset_app_review_demo(demo_email()) == {:error, :not_found}
    end
  end

  defp review_specs(goals) do
    for goal <- goals, child <- goal.children, child.column == "Review", do: child
  end
end
