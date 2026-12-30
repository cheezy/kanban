defmodule Kanban.Agents.UpNextTest do
  @moduledoc """
  Tests for `Kanban.Agents.UpNext` (W3372): the tasks of the Up next card, their
  order, why some cannot start, and which changes can alter the card.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Agents.UpNext
  alias Kanban.Boards
  alias Kanban.Columns
  alias Kanban.Tasks
  alias Kanban.Tasks.AgentQueries
  alias Kanban.Tasks.Task

  @shared [%{file_path: "lib/kanban/shared.ex", position: 0}]

  setup do
    user = user_fixture(%{name: "Dana"})
    user |> team() |> Map.put(:scope, Scope.for_user(user))
  end

  defp team(user) do
    board = ai_optimized_board_fixture(user)
    %{user: user, board: board, cols: board |> Columns.list_columns() |> Map.new(&{&1.name, &1})}
  end

  # A board that is not AI optimized, with the columns an agent's work goes through.
  defp plain_team(user) do
    board = board_fixture(user)
    cols = Map.new(["Ready", "Doing"], &{&1, column_fixture(board, %{name: &1})})
    %{user: user, board: board, cols: cols}
  end

  # Another person on the team's board.
  defp member(team, access) do
    user = user_fixture()
    {:ok, _} = Boards.add_user_to_board(team.board, user, access, team.user)
    user
  end

  # What is handed out to an agent of the team's owner that has every capability.
  defp next_id(team) do
    case AgentQueries.get_next_task([], team.board.id, team.user.id) do
      nil -> nil
      task -> task.id
    end
  end

  defp ready(team, attrs \\ %{}), do: task_fixture(team.cols["Ready"], attrs)

  defp set(record, changes), do: record |> Ecto.Changeset.change(changes) |> Repo.update!()

  # A task an agent holds in `column`, with the shared file.
  defp held(team, column \\ "Doing", attrs \\ %{}) do
    team.cols[column]
    |> task_fixture(Map.merge(%{key_files: @shared}, attrs))
    |> set(%{status: :in_progress})
  end

  defp waiting(team, task, attrs \\ %{}),
    do: team |> ready(attrs) |> set(%{dependencies: [task.identifier], status: :blocked})

  defp ids(rows), do: Enum.map(rows, & &1.id)

  # A task as a broadcast carries it.
  defp sent(task), do: Task |> Repo.get!(task.id) |> Repo.preload(:column)

  describe "read/2, the tasks ready to start" do
    test "ready tasks are listed by priority and then position", ctx do
      low = ready(ctx, %{priority: :low})
      second = ready(ctx, %{priority: :high})
      first = ready(ctx, %{priority: :high})
      critical = ready(ctx, %{priority: :critical})
      set(second, %{position: 50})
      set(first, %{position: 40})

      card = UpNext.read(ctx.scope)

      assert ids(card.ready) == [critical.id, first.id, second.id]
      assert card.ready_count == 4
      refute low.id in ids(card.ready)
    end

    test "the card lists three and counts them all", ctx do
      gone = waiting(ctx, %{identifier: "W999999"})
      for _ <- 1..4, do: waiting(ctx, gone)
      for _ <- 1..4, do: ready(ctx)

      card = UpNext.read(ctx.scope)

      assert {card.ready_count, length(card.ready)} == {4, 3}
      assert {card.blocked_count, length(card.blocked)} == {5, 3}
    end

    test "a row has the task, its priority, its board and who it is assigned to", ctx do
      task = ready(ctx, %{title: "Mine", priority: :high, assigned_to_id: ctx.user.id})

      assert [row] = UpNext.read(ctx.scope).ready

      assert row == %{
               id: task.id,
               identifier: task.identifier,
               title: "Mine",
               type: :work,
               priority: :high,
               board_id: ctx.board.id,
               assigned_to: %{name: "Dana", email: ctx.user.email}
             }
    end

    test "the first ready task is the one get_next_task/4 returns", ctx do
      held(ctx)
      other = held(ctx, "Doing", %{key_files: []})
      ready(ctx, %{priority: :critical, key_files: @shared})
      waiting(ctx, other, %{priority: :critical})
      ready(ctx, %{priority: :critical, human_task: true})
      ready(ctx, %{priority: :critical, type: :goal})
      ctx |> ready(%{priority: :critical}) |> set(%{archived_at: DateTime.utc_now(:second)})
      ctx |> ready(%{priority: :critical}) |> claimed(3600)

      ready(ctx)
      expired = ctx |> ready(%{priority: :high}) |> claimed(-60)
      capable = ready(ctx, %{priority: :high, required_capabilities: ["code_generation"]})

      # Each in turn, until nothing is left to hand out.
      assert ids(UpNext.read(ctx.scope).ready) |> hd() == expired.id
      assert taken_in_turn(ctx) |> Enum.take(2) == [expired.id, capable.id]
      assert UpNext.read(ctx.scope).ready == []
    end

    defp claimed(task, seconds) do
      expires = DateTime.utc_now(:second) |> DateTime.add(seconds)
      set(task, %{status: :in_progress, claim_expires_at: expires})
    end

    # Takes what an agent with every capability is given until there is nothing,
    # comparing the card with it each time.
    defp taken_in_turn(ctx) do
      next = Tasks.get_next_task([], ctx.board.id)
      assert ctx.scope |> UpNext.read() |> Map.fetch!(:ready) |> ids() |> List.first() == id(next)

      if next do
        set(next, %{status: :completed})
        [next.id | taken_in_turn(ctx)]
      else
        []
      end
    end

    defp id(nil), do: nil
    defp id(task), do: task.id

    # Edge case: an expired claim still in Ready.
    test "a task whose claim expired in Ready counts as ready", ctx do
      expired = ctx |> ready() |> claimed(-60)
      running = ctx |> ready() |> claimed(3600)

      card = UpNext.read(ctx.scope)

      assert ids(card.ready) == [expired.id]
      assert {card.ready_count, card.blocked_count} == {1, 0}
      refute running.id in ids(card.ready)
    end

    # Edge case: a board whose column is named " ready ".
    test "a Ready column is found whatever its case and spaces", ctx do
      task = ready(ctx)

      for name <- [" ready ", "READY", "Ready"] do
        set(Repo.reload!(ctx.cols["Ready"]), %{name: name})
        assert {name, ids(UpNext.read(ctx.scope).ready)} == {name, [task.id]}
      end
    end

    # Edge case: archived tasks.
    test "an archived task is never listed", ctx do
      archived = %{archived_at: DateTime.utc_now(:second)}
      other = held(ctx, "Doing", %{key_files: []})
      ctx |> ready() |> set(archived)
      ctx |> waiting(other) |> set(archived)

      card = UpNext.read(ctx.scope)
      assert {card.ready_count, card.blocked_count} == {0, 0}

      # Nor does one hold its files.
      ctx |> held() |> set(archived)
      task = ready(ctx, %{key_files: @shared})
      assert ids(UpNext.read(ctx.scope).ready) == [task.id]
    end

    test "up next: a task that shares a file with its goal in Doing is ready", ctx do
      goal = task_fixture(ctx.cols["Backlog"], %{type: :goal, key_files: @shared})
      task = ready(ctx, %{key_files: @shared, parent_id: goal.id})
      {:ok, _moved} = goal |> Repo.reload!() |> Tasks.move_task(ctx.cols["Doing"], 0)
      assert %{status: :in_progress, column: %{name: "Doing"}} = sent(goal)

      card = UpNext.read(ctx.scope)
      assert {ids(card.ready), card.blocked} == {[task.id], []}
      assert next_id(ctx) == task.id
    end

    test "goals and tasks marked for a person are in neither list", ctx do
      other = held(ctx, "Doing", %{key_files: []})
      ready(ctx, %{type: :goal})
      ready(ctx, %{human_task: true})
      waiting(ctx, other, %{human_task: true})

      card = UpNext.read(ctx.scope)
      assert {card.ready_count, card.blocked_count} == {0, 0}
    end
  end

  describe "read/2, the tasks that cannot start" do
    test "a task waiting for another one is shown with that task", ctx do
      first = held(ctx, "Doing", %{title: "The first", key_files: []})
      done = ctx.cols["Done"] |> task_fixture() |> set(%{status: :completed})
      task = ready(ctx)
      set(task, %{status: :blocked, dependencies: [done.identifier, first.identifier]})

      assert %{ready_count: 0, blocked_count: 1, blocked: [row]} = UpNext.read(ctx.scope)
      assert row.id == task.id

      assert row.reason ==
               {:waiting_for, %{identifier: first.identifier, title: "The first"}}

      set(first, %{status: :completed})
      set(Repo.reload!(task), %{status: :open})
      assert ids(UpNext.read(ctx.scope).ready) == [task.id]
    end

    test "a task waiting for a task that is gone is shown as unable to start", ctx do
      waiting(ctx, %{identifier: "W999999"})
      open = ready(ctx)
      set(open, %{dependencies: ["W999999"]})

      assert %{ready_count: 0, blocked: rows} = UpNext.read(ctx.scope)
      assert Enum.map(rows, & &1.reason) == [:waiting_for_missing, :waiting_for_missing]
    end

    test "up next: an archived unfinished dependency is named as archived", ctx do
      first = ctx.cols["Backlog"] |> task_fixture(%{title: "The first"}) |> archive()
      task = waiting(ctx, first)

      # Its own status is Open again when somebody saves it so in the form.
      for status <- [:blocked, :open] do
        task |> Repo.reload!() |> set(%{status: status})
        assert %{ready: [], blocked_count: 1, blocked: [row]} = UpNext.read(ctx.scope)
        assert reasons(row) == [{:waiting_for_archived, named(first)}]
        assert next_id(ctx) == nil
      end
    end

    test "up next: a completed archived dependency does not hold a task up", ctx do
      done = ctx.cols["Done"] |> task_fixture() |> set(%{status: :completed}) |> archive()
      task = ctx |> ready() |> set(%{dependencies: [done.identifier]})

      assert %{ready: [%{id: id}], blocked: []} = UpNext.read(ctx.scope)
      assert {id, next_id(ctx)} == {task.id, task.id}
    end

    test "up next: a deleted dependency keeps today's reason", ctx do
      first = task_fixture(ctx.cols["Backlog"])
      ctx |> ready() |> set(%{dependencies: [first.identifier]})
      # `Tasks.delete_task/2` refuses to delete a task another one waits for.
      Repo.delete!(first)

      assert [row] = UpNext.read(ctx.scope).blocked
      assert reasons(row) == [:waiting_for_missing]
    end

    test "up next: both dependencies are named, each with its own state", ctx do
      [open, second] = for _ <- 1..2, do: task_fixture(ctx.cols["Backlog"])
      [archived, older] = for _ <- 1..2, do: ctx.cols["Backlog"] |> task_fixture() |> archive()
      task = ready(ctx)

      # In the order the task lists them, the first of each state.
      for {listed, shown} <- [
            {[open, second, archived], [waiting_for: open, waiting_for_archived: archived]},
            {[archived, older, open], [waiting_for_archived: archived, waiting_for: open]}
          ] do
        task |> Repo.reload!() |> set(%{dependencies: Enum.map(listed, & &1.identifier)})
        assert [row] = UpNext.read(ctx.scope).blocked
        assert reasons(row) == for({state, task} <- shown, do: {state, named(task)})
      end

      gone = [archived.identifier, "W999999", open.identifier, "W999998"]
      task |> Repo.reload!() |> set(%{dependencies: gone})
      assert [row] = UpNext.read(ctx.scope).blocked

      assert reasons(row) ==
               [
                 {:waiting_for_archived, named(archived)},
                 :waiting_for_missing,
                 {:waiting_for, named(open)}
               ]
    end

    defp archive(task), do: set(task, %{archived_at: DateTime.utc_now(:second)})
    defp named(task), do: %{identifier: task.identifier, title: task.title}
    defp reasons(row), do: [row.reason | Map.get(row, :also, [])]

    # Edge case: a task that shares files with one in Doing or Review.
    test "a task that shares files with one in progress is shown with that task", ctx do
      task = ready(ctx, %{key_files: @shared})

      for column <- ["Doing", "Review"] do
        holder = held(ctx, column, %{title: "In #{column}"})
        assert %{ready_count: 0, blocked: [row]} = UpNext.read(ctx.scope)
        assert row.id == task.id

        assert row.reason ==
                 {:shares_files, %{identifier: holder.identifier, title: "In #{column}"}}

        set(holder, %{status: :completed})
      end

      assert ids(UpNext.read(ctx.scope).ready) == [task.id]
    end

    test "a task marked as blocked that waits for nothing says so", ctx do
      ctx |> ready() |> set(%{status: :blocked})
      assert [%{reason: :blocked}] = UpNext.read(ctx.scope).blocked
    end
  end

  describe "read/2 over several boards" do
    test "the tasks are in one order, and the board filter keeps one board's", ctx do
      two = team(ctx.user)
      high = ready(two, %{priority: :high})
      mine = ready(ctx)
      theirs = ready(two)
      set(mine, %{position: 1})
      set(theirs, %{position: 1})
      set(high, %{position: 9})

      # The same priority and position on two boards: the older task first.
      assert ids(UpNext.read(ctx.scope).ready) == [high.id, mine.id, theirs.id]
      assert ids(UpNext.read(ctx.scope, ctx.board.id).ready) == [mine.id]
      assert ids(UpNext.read(ctx.scope, two.board.id).ready) == [high.id, theirs.id]
    end

    test "a board the viewer cannot see gives no task, name or file", ctx do
      stranger = team(user_fixture())
      ready(stranger)
      # Identifiers are numbered per board, so this one is no task of the viewer's.
      hidden = stranger |> held("Doing", %{title: "Hidden"}) |> set(%{identifier: "W777"})
      waiting(ctx, hidden)
      free = ready(ctx, %{key_files: @shared})

      card = UpNext.read(ctx.scope)

      assert ids(card.ready) == [free.id]
      assert card.ready_count == 1
      assert Enum.map(card.blocked, & &1.reason) == [:waiting_for_missing]
      assert UpNext.read(ctx.scope, stranger.board.id).ready_count == 0
    end

    test "dependencies and files count on the task's own board only", ctx do
      two = team(ctx.user)

      done =
        two.cols["Done"] |> task_fixture() |> set(%{status: :completed, identifier: "W777"})

      held(two)
      waiter = waiting(ctx, done)
      free = ready(ctx, %{key_files: @shared})

      card = UpNext.read(ctx.scope)

      assert ids(card.ready) == [free.id]
      assert ids(card.blocked) == [waiter.id]
      assert [%{reason: :waiting_for_missing}] = card.blocked
    end

    test "up next: a board that is not AI optimized is left out of the lists and counts", ctx do
      plain = plain_team(ctx.user)
      ready(plain, %{priority: :critical})
      waiting(plain, held(plain), %{priority: :critical})
      first = ready(ctx)
      last = waiting(ctx, first)

      card = UpNext.read(ctx.scope)

      assert {ids(card.ready), card.ready_count} == {[first.id], 1}
      assert {ids(card.blocked), card.blocked_count} == {[last.id], 1}
      assert card.task_ids == MapSet.new([first.id, last.id])

      # Nothing but the board's setting keeps its tasks out.
      set(plain.board, %{ai_optimized_board: true})
      card = UpNext.read(ctx.scope)
      assert {card.ready_count, card.blocked_count} == {2, 2}
    end

    # Edge case: the person has no AI optimized board.
    test "up next: with no AI optimized board the card is empty" do
      user = user_fixture()
      plain = plain_team(user)
      ready(plain)
      waiting(plain, held(plain))

      assert user |> Scope.for_user() |> UpNext.read() == %{
               board_id: nil,
               ready_count: 0,
               ready: [],
               blocked_count: 0,
               blocked: [],
               task_ids: MapSet.new(),
               dependencies: MapSet.new()
             }
    end

    test "a task assigned to a disabled account is on neither list, and the next is shown", ctx do
      member = member(ctx, :modify)
      theirs = ready(ctx, %{assigned_to_id: member.id, priority: :critical})
      waiting(ctx, theirs, %{assigned_to_id: member.id})
      mine = ready(ctx)
      assert ids(UpNext.read(ctx.scope).ready) == [theirs.id, mine.id]

      set(member, %{disabled_at: DateTime.utc_now(:second)})
      card = UpNext.read(ctx.scope)

      assert {ids(card.ready), card.ready_count, card.blocked_count} == {[mine.id], 1, 0}
      assert next_id(ctx) == mine.id
    end

    test "a task assigned to someone who may not change the board is on neither list", ctx do
      ready(ctx, %{assigned_to_id: member(ctx, :read_only).id})
      ready(ctx, %{assigned_to_id: user_fixture().id})

      assert UpNext.read(ctx.scope).ready_count == 0
      assert next_id(ctx) == nil
    end

    test "a disabled person's work in progress holds files, and their finished work is done",
         ctx do
      member = member(ctx, :modify)
      held(ctx, "Doing", %{assigned_to_id: member.id})

      done =
        ctx.cols["Done"]
        |> task_fixture(%{assigned_to_id: member.id})
        |> set(%{status: :completed})

      set(member, %{disabled_at: DateTime.utc_now(:second)})
      sharing = ready(ctx, %{key_files: @shared})
      free = ready(ctx) |> set(%{dependencies: [done.identifier]})

      card = UpNext.read(ctx.scope)

      assert ids(card.ready) == [free.id]
      assert [%{reason: {:shares_files, _task}} = row] = card.blocked
      assert row.id == sharing.id
    end

    test "a board whose only writer is disabled has nothing to start", ctx do
      reader = ctx |> member(:read_only) |> Scope.for_user()
      task = ready(ctx)
      assert ids(UpNext.read(reader).ready) == [task.id]

      set(ctx.user, %{disabled_at: DateTime.utc_now(:second)})
      assert %{ready_count: 0, blocked_count: 0} = UpNext.read(reader)
    end

    test "an org-admin's agents can take the tasks of a board with no other writer", ctx do
      organization = organization_fixture()
      admin = user_fixture()
      organization_member_fixture(organization, admin, :org_admin)
      move_board_to_organization(ctx.board, organization)
      nobodys = ready(ctx)
      admins = ready(ctx, %{assigned_to_id: admin.id})
      set(ctx.user, %{disabled_at: DateTime.utc_now(:second)})

      card = admin |> Scope.for_user() |> UpNext.read()
      assert ids(card.ready) == [nobodys.id, admins.id]
    end

    test "a scope without a user has no card", ctx do
      ready(ctx)
      assert UpNext.read(nil) == nil
      assert UpNext.read(%Scope{user: nil}) == nil
    end
  end

  describe "changed_by?/2" do
    test "nothing has been read yet, so nothing can change it", ctx do
      refute UpNext.changed_by?(nil, sent(ready(ctx)))
    end

    test "a listed task, one it waits for and one in progress change it", ctx do
      dependency = task_fixture(ctx.cols["Backlog"])
      holder = held(ctx)
      listed = waiting(ctx, dependency)
      card = UpNext.read(ctx.scope)

      for task <- [dependency, holder, listed],
          do: assert(UpNext.changed_by?(card, sent(task)))

      # Also once they have left their column.
      {:ok, _moved} = Tasks.move_task(listed, ctx.cols["Backlog"], 0)
      {:ok, _moved} = Tasks.move_task(holder, ctx.cols["Done"], 0)
      for task <- [holder, listed], do: assert(UpNext.changed_by?(card, sent(task)))
    end

    test "a task of another board with the identifier of one it waits for does not", ctx do
      dependency = task_fixture(ctx.cols["Backlog"])
      waiting(ctx, dependency)
      two = team(ctx.user)
      twin = task_fixture(two.cols["Backlog"])
      assert twin.identifier == dependency.identifier

      card = UpNext.read(ctx.scope, ctx.board.id)
      every = UpNext.read(ctx.scope)

      refute UpNext.changed_by?(card, sent(twin))
      assert UpNext.changed_by?(card, sent(dependency))
      assert UpNext.changed_by?(card, %{sent(twin) | column: nil})
      assert UpNext.changed_by?(every, sent(twin))
    end

    test "a task that came to Ready changes it, and one that came to Doing with something in Ready",
         ctx do
      empty = UpNext.read(ctx.scope)
      came = ready(ctx)
      card = UpNext.read(ctx.scope)
      begun = [sent(held(ctx)), sent(held(ctx, "Review"))]

      assert UpNext.changed_by?(empty, sent(came))
      for task <- begun, do: assert(UpNext.changed_by?(card, task))
      for task <- begun, do: refute(UpNext.changed_by?(empty, task))
    end

    test "work elsewhere, goals, a person's tasks and archived ones do not", ctx do
      ready(ctx)
      card = UpNext.read(ctx.scope)

      for task <- [
            task_fixture(ctx.cols["Backlog"]),
            task_fixture(ctx.cols["Done"]),
            task_fixture(ctx.cols["Doing"]),
            ready(ctx, %{type: :goal}),
            held(ctx, "Doing", %{type: :goal}),
            ready(ctx, %{human_task: true}),
            ctx |> ready() |> set(%{archived_at: DateTime.utc_now(:second)})
          ],
          do: refute(UpNext.changed_by?(card, sent(task)))
    end

    test "a task of a board that is not shown does not", ctx do
      two = team(ctx.user)
      came = sent(ready(ctx))

      other = UpNext.read(ctx.scope, two.board.id)
      every = UpNext.read(ctx.scope)

      refute UpNext.changed_by?(other, came)
      assert UpNext.changed_by?(every, came)
    end

    test "a new order changes it only in Ready, on a board that is shown", ctx do
      two = team(ctx.user)
      other = UpNext.read(ctx.scope, two.board.id)
      every = UpNext.read(ctx.scope)

      assert UpNext.changed_by?(every, ctx.cols["Ready"])
      refute UpNext.changed_by?(every, ctx.cols["Backlog"])
      refute UpNext.changed_by?(other, ctx.cols["Ready"])
      refute UpNext.changed_by?(nil, ctx.cols["Ready"])
    end
  end
end
