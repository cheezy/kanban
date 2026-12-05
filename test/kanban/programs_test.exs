defmodule Kanban.ProgramsTest do
  @moduledoc """
  Tests for `Kanban.Programs`: board-scoped reads through member targets,
  owner-only writes, and target membership. A target is made visible by
  assigning it a goal on a board the caller can access, so the scoping
  assertions build a second user and board the first user cannot see.
  """
  use Kanban.DataCase

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ForecastsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Accounts.Scope
  alias Kanban.Boards
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Targets
  alias Kanban.Targets.DeliveryTarget

  setup do
    user = user_fixture()
    board = board_fixture(user)
    column = column_fixture(board)

    other_user = user_fixture()
    other_board = board_fixture(other_user)
    other_column = column_fixture(other_board)

    %{
      user: user,
      board: board,
      column: column,
      scope: Scope.for_user(user),
      other_user: other_user,
      other_board: other_board,
      other_column: other_column,
      other_scope: Scope.for_user(other_user)
    }
  end

  # A target owned by `owner` with one goal on `column`, so it is visible to
  # anyone who can access that column's board.
  defp visible_target(owner, column, attrs \\ %{}) do
    target = delivery_target_fixture(owner, attrs)

    column
    |> task_fixture(%{type: :goal})
    |> Ecto.Changeset.change(target_id: target.id)
    |> Repo.update!()

    target
  end

  defp put_member(target, program) do
    target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
  end

  defp archive!(%DeliveryTarget{} = target) do
    target
    |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
    |> Repo.update!()
  end

  defp archive!(%Program{} = program) do
    program |> Program.archive_changeset(%{archived_at: DateTime.utc_now()}) |> Repo.update!()
  end

  defp ids(records), do: Enum.map(records, & &1.id)

  defp complete_goals!(%DeliveryTarget{id: target_id}) do
    from(t in Kanban.Tasks.Task, where: t.target_id == ^target_id)
    |> Repo.update_all(set: [status: :completed])
  end

  describe "create_program/2" do
    test "create_program sets the owner from the scope", %{scope: scope, user: user} = ctx do
      attrs = %{name: "Launch", target_date: ~D[2027-03-01], owner_id: ctx.other_user.id}

      assert {:ok, %Program{} = program} = Programs.create_program(scope, attrs)
      assert program.owner_id == user.id
      assert program.name == "Launch"

      target = visible_target(user, ctx.column)
      assert {:ok, _} = Programs.assign_target(scope, program, target)
      assert ids(Programs.list_programs(scope)) == [program.id]
    end

    test "refuses a scope with no user" do
      attrs = %{name: "Launch", target_date: ~D[2027-03-01]}
      assert {:error, :not_authorized} = Programs.create_program(nil, attrs)
      assert {:error, :not_authorized} = Programs.create_program(%Scope{user: nil}, attrs)
    end

    test "returns the changeset for invalid attrs", %{scope: scope} do
      assert {:error, %Ecto.Changeset{} = changeset} = Programs.create_program(scope, %{})
      assert %{name: ["can't be blank"], target_date: ["can't be blank"]} = errors_on(changeset)
    end
  end

  describe "list_programs/1 and list_archived_programs/1" do
    test "list_programs returns a program the caller owns or has a visible member target of",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      seen = program_fixture(user, %{target_date: ~D[2027-02-01]})
      put_member(visible_target(user, ctx.column), seen)

      # Owned by the caller, but every member target lives on a board they
      # cannot access: the owner still sees it, so it is never unreachable.
      owned_unseen = program_fixture(user, %{target_date: ~D[2027-03-01]})
      put_member(visible_target(other_user, ctx.other_column), owned_unseen)

      # Someone else's, with no member target the caller can see.
      hidden = program_fixture(other_user, %{target_date: ~D[2027-04-01]})
      put_member(visible_target(other_user, ctx.other_column), hidden)

      earlier = program_fixture(other_user, %{target_date: ~D[2027-01-01]})
      put_member(visible_target(other_user, ctx.column), earlier)

      assert ids(Programs.list_programs(scope)) == [earlier.id, seen.id, owned_unseen.id]

      assert ids(Programs.list_programs(ctx.other_scope)) == [
               earlier.id,
               owned_unseen.id,
               hidden.id
             ]
    end

    test "a program drops out when the member loses access to every board of a target",
         %{user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      put_member(visible_target(user, ctx.column), program)
      {:ok, _} = Boards.add_user_to_board(ctx.board, other_user, :read_only, user)

      assert ids(Programs.list_programs(ctx.other_scope)) == [program.id]

      {:ok, _} = Boards.remove_user_from_board(ctx.board, other_user, user)

      assert Programs.list_programs(ctx.other_scope) == []
      assert {:error, :not_found} = Programs.get_program(ctx.other_scope, program.id)
    end

    test "an archived member target stays a member and still counts",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      target = program |> then(&put_member(visible_target(user, ctx.column), &1)) |> archive!()

      assert ids(Programs.list_programs(scope)) == [program.id]
      assert ids(Programs.list_member_targets(scope, program)) == [target.id]
    end

    test "a nil scope applies no board filter but still needs a member target",
         %{user: user, other_user: other_user} = ctx do
      mine = program_fixture(user)
      put_member(visible_target(user, ctx.column), mine)
      theirs = program_fixture(other_user)
      put_member(visible_target(other_user, ctx.other_column), theirs)
      _empty = program_fixture(user)

      assert nil |> Programs.list_programs() |> ids() |> Enum.sort() ==
               Enum.sort([mine.id, theirs.id])

      assert {:ok, _} = Programs.get_program(nil, theirs.id)
    end

    test "list_archived_programs lists visible archived programs, newest first",
         %{scope: scope, user: user} = ctx do
      active = program_fixture(user)
      put_member(visible_target(user, ctx.column), active)

      older = program_fixture(user)
      put_member(visible_target(user, ctx.column), older)
      older = archive!(older)

      newer = program_fixture(user)
      put_member(visible_target(user, ctx.column), newer)
      newer = archive!(newer)

      hidden = program_fixture(ctx.other_user)
      put_member(visible_target(ctx.other_user, ctx.other_column), hidden)
      archive!(hidden)

      assert ids(Programs.list_archived_programs(scope)) == [newer.id, older.id]
      assert ids(Programs.list_programs(scope)) == [active.id]
      assert {:ok, %Program{id: id}} = Programs.get_program(scope, older.id)
      assert id == older.id
    end
  end

  describe "get_program/2 and get_owned_program/2" do
    test "an empty program is listed and returned for its owner only",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)

      assert {:ok, %Program{id: id}} = Programs.get_owned_program(scope, program.id)
      assert id == program.id
      assert ids(Programs.list_programs(scope)) == [program.id]
      assert {:ok, %Program{id: ^id}} = Programs.get_program(scope, program.id)
      assert Programs.list_programs(ctx.other_scope) == []
      assert {:error, :not_found} = Programs.get_program(ctx.other_scope, program.id)

      assert {:error, :not_found} = Programs.get_owned_program(ctx.other_scope, program.id)
      assert {:error, :not_found} = Programs.get_owned_program(nil, program.id)
      assert {:error, :not_found} = Programs.get_owned_program(scope, -1)
    end
  end

  describe "update_program/3 and change_program/3" do
    test "update_program changes name, date and description only for the owner",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      put_member(visible_target(user, ctx.column), program)
      {:ok, _} = Boards.add_user_to_board(ctx.board, ctx.other_user, :modify, user)
      attrs = %{name: "Renamed", target_date: ~D[2027-06-30], description: "Why"}

      assert {:error, :not_found} = Programs.update_program(ctx.other_scope, program, attrs)
      assert {:error, :not_found} = Programs.update_program(nil, program, attrs)
      assert Repo.get!(Program, program.id).name == program.name

      assert {:ok, updated} = Programs.update_program(scope, program, attrs)

      assert {updated.name, updated.target_date, updated.description} ==
               {"Renamed", ~D[2027-06-30], "Why"}

      assert updated.owner_id == user.id
    end

    test "update_program returns the changeset for invalid attrs", %{scope: scope, user: user} do
      program = program_fixture(user)

      assert {:error, %Ecto.Changeset{} = changeset} =
               Programs.update_program(scope, program, %{name: ""})

      assert %{name: ["can't be blank"]} = errors_on(changeset)
    end

    test "change_program builds a changeset that never casts the owner",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)

      assert %Ecto.Changeset{valid?: true} = Programs.change_program(scope, program)

      changeset =
        Programs.change_program(scope, program, %{name: "New", owner_id: ctx.other_user.id})

      assert changeset.changes == %{name: "New"}
    end
  end

  describe "assign_target/3" do
    test "an owner adds a visible target, whoever owns it", %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      target = visible_target(ctx.other_user, ctx.column)

      assert {:ok, %DeliveryTarget{} = assigned} = Programs.assign_target(scope, program, target)
      assert assigned.program_id == program.id
      assert Repo.get!(DeliveryTarget, target.id).program_id == program.id
    end

    test "assign_target refuses a target already in another program",
         %{scope: scope, user: user} = ctx do
      first = program_fixture(user)
      second = program_fixture(user)
      target = visible_target(user, ctx.column)

      assert {:ok, _} = Programs.assign_target(scope, first, target)
      assert {:error, :already_in_program} = Programs.assign_target(scope, second, target)
      assert Repo.get!(DeliveryTarget, target.id).program_id == first.id

      # Assigning it to the program it is already in is a no-op success.
      assert {:ok, %DeliveryTarget{program_id: program_id}} =
               Programs.assign_target(scope, first, target)

      assert program_id == first.id
    end

    test "assign_target refuses an archived target but keeps an archived member",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      archived = archive!(visible_target(user, ctx.column))

      assert {:error, :archived} = Programs.assign_target(scope, program, archived)
      assert is_nil(Repo.get!(DeliveryTarget, archived.id).program_id)

      member = program |> then(&put_member(visible_target(user, ctx.column), &1)) |> archive!()

      assert {:ok, %DeliveryTarget{program_id: program_id}} =
               Programs.assign_target(scope, program, member)

      assert program_id == program.id
    end

    test "assign_target refuses when the caller does not own the program or cannot see the target",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      theirs = program_fixture(other_user)
      mine = program_fixture(user)
      visible = visible_target(user, ctx.column)
      invisible = visible_target(other_user, ctx.other_column)
      no_goal = delivery_target_fixture(user)

      assert {:error, :not_found} = Programs.assign_target(scope, theirs, visible)
      assert {:error, :not_found} = Programs.assign_target(scope, mine, invisible)
      assert {:error, :not_found} = Programs.assign_target(scope, mine, no_goal)
      assert {:error, :not_found} = Programs.assign_target(nil, mine, visible)

      for target <- [visible, invisible, no_goal] do
        assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)
      end
    end
  end

  describe "assign_target/3 needs the right to change the target" do
    test "someone who can only read a target's board cannot add it, and it stays free",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :read_only, other_user)
      program = program_fixture(user)
      theirs = visible_target(other_user, ctx.other_column)

      assert {:error, :not_authorized} = Programs.assign_target(scope, program, theirs)
      assert is_nil(Repo.get!(DeliveryTarget, theirs.id).program_id)
    end

    test "someone who can write to a board one of its goals is on can add it",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :modify, other_user)
      program = program_fixture(user)
      theirs = visible_target(other_user, ctx.other_column)

      assert {:ok, %DeliveryTarget{program_id: program_id}} =
               Programs.assign_target(scope, program, theirs)

      assert program_id == program.id
    end

    test "the target's owner can add it from a board they can only read",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :read_only, other_user)
      program = program_fixture(user)
      mine = visible_target(user, ctx.other_column)

      assert {:ok, %DeliveryTarget{}} = Programs.assign_target(scope, program, mine)
    end

    test "list_assignable_targets leaves out targets the caller cannot change",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :read_only, other_user)
      program = program_fixture(user)
      read_only_theirs = visible_target(other_user, ctx.other_column)
      read_only_mine = visible_target(user, ctx.other_column)
      writable_theirs = visible_target(other_user, ctx.column)

      ids = scope |> Programs.list_assignable_targets(program) |> ids()

      assert Enum.sort(ids) == Enum.sort([read_only_mine.id, writable_theirs.id])
      refute read_only_theirs.id in ids
    end
  end

  describe "leave_program/2" do
    test "a target's owner takes it out of a program someone else owns",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      attach_telemetry([[:kanban, :program, :target_unassigned]])
      theirs = program_fixture(other_user)
      mine = put_member(visible_target(user, ctx.column), theirs)
      {program_id, target_id, user_id} = {theirs.id, mine.id, user.id}

      assert {:ok, %DeliveryTarget{program_id: nil}} = Programs.leave_program(scope, mine.id)
      assert is_nil(Repo.get!(DeliveryTarget, mine.id).program_id)

      assert_receive {:telemetry_event, [:kanban, :program, :target_unassigned], %{count: 1},
                      %{program_id: ^program_id, target_id: ^target_id, actor_user_id: ^user_id}}
    end

    test "is refused for anyone but the target's owner, even the program's owner",
         %{user: user, other_user: other_user} = ctx do
      program = program_fixture(other_user)
      target = put_member(visible_target(user, ctx.column), program)

      assert {:error, :not_found} = Programs.leave_program(ctx.other_scope, target.id)
      assert {:error, :not_found} = Programs.leave_program(nil, target.id)
      assert {:error, :not_found} = Programs.leave_program(ctx.scope, -1)
      assert Repo.get!(DeliveryTarget, target.id).program_id == program.id
    end

    test "a target in no program is returned unchanged and emits nothing",
         %{scope: scope, user: user} = ctx do
      attach_telemetry([[:kanban, :program, :target_unassigned]])
      target = visible_target(user, ctx.column)

      assert {:ok, %DeliveryTarget{program_id: nil}} = Programs.leave_program(scope, target.id)
      refute_receive {:telemetry_event, [:kanban, :program, :target_unassigned], _, _}
    end
  end

  describe "Membership.changeable_target_ids/2 and with_program_lock/2" do
    alias Kanban.Programs.Membership

    test "holds owned targets and targets on a writable board",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :read_only, other_user)
      mine = visible_target(user, ctx.other_column)
      writable = visible_target(other_user, ctx.column)
      read_only = visible_target(other_user, ctx.other_column)
      no_goal = delivery_target_fixture(other_user)

      ids = Membership.changeable_target_ids(scope, [mine, writable, read_only, no_goal])

      assert ids == MapSet.new([mine.id, writable.id])
      assert Membership.changeable_target_ids(scope, []) == MapSet.new()
      assert Membership.changeable_target_ids(nil, [mine]) == MapSet.new()
    end

    test "with_program_lock runs the function on the locked row, or is not_found",
         %{user: user} do
      program = program_fixture(user)

      assert {:ok, id} = Membership.with_program_lock(program.id, &{:ok, &1.id})
      assert id == program.id
      assert {:error, :not_found} = Membership.with_program_lock(-1, &{:ok, &1})
    end
  end

  describe "unassign_target/2" do
    test "the owner removes a member target", %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      target = put_member(visible_target(user, ctx.column), program)

      assert {:ok, %DeliveryTarget{program_id: nil}} = Programs.unassign_target(scope, target)
      assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)
      # The emptied program stays reachable to its owner.
      assert {:ok, %Program{}} = Programs.get_program(scope, program.id)
      assert Programs.list_member_targets(scope, program) == []
    end

    test "a non-owner changes nothing, even one who can see the target",
         %{user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      target = put_member(visible_target(user, ctx.column), program)
      {:ok, _} = Boards.add_user_to_board(ctx.board, other_user, :modify, user)

      assert {:error, :not_found} = Programs.unassign_target(ctx.other_scope, target)
      assert {:error, :not_found} = Programs.unassign_target(nil, target)

      # A member the non-owner cannot see is refused the same way.
      hidden = put_member(visible_target(user, ctx.other_column), program)
      assert {:error, :not_found} = Programs.unassign_target(ctx.other_scope, hidden)

      assert Repo.get!(DeliveryTarget, target.id).program_id == program.id
      assert Repo.get!(DeliveryTarget, hidden.id).program_id == program.id
    end

    test "the owner removes a member they can no longer see",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      # Visible to the owner only through other_user's board.
      {:ok, _} = Boards.add_user_to_board(ctx.other_board, user, :read_only, other_user)
      target = put_member(visible_target(other_user, ctx.other_column), program)
      {:ok, _} = Boards.remove_user_from_board(ctx.other_board, user, other_user)
      assert {:error, :not_found} = Targets.get_target(scope, target.id)

      assert {:ok, %DeliveryTarget{program_id: nil}} = Programs.unassign_target(scope, target)
      assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)

      # Once free, a target the owner cannot see is no longer theirs to touch.
      assert {:error, :not_found} = Programs.unassign_target(scope, target)
    end

    test "a target in no program is returned unchanged", %{scope: scope, user: user} = ctx do
      target = visible_target(user, ctx.column)

      assert {:ok, %DeliveryTarget{program_id: nil}} = Programs.unassign_target(scope, target)
    end
  end

  describe "unassign_target/3" do
    test "the owner removes a member of the given program", %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      target = put_member(visible_target(user, ctx.column), program)

      assert {:ok, %DeliveryTarget{program_id: nil}} =
               Programs.unassign_target(scope, program, target)

      assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)
    end

    test "a target in another program the owner also owns is left alone",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)
      other_program = program_fixture(user)
      target = put_member(visible_target(user, ctx.column), other_program)

      assert {:error, :not_found} = Programs.unassign_target(scope, program, target)
      assert Repo.get!(DeliveryTarget, target.id).program_id == other_program.id
    end

    test "a target in no program, or a non-owner, is refused",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      free = visible_target(user, ctx.column)
      member = put_member(visible_target(user, ctx.column), program)
      {:ok, _} = Boards.add_user_to_board(ctx.board, other_user, :modify, user)

      assert {:error, :not_found} = Programs.unassign_target(scope, program, free)
      assert {:error, :not_found} = Programs.unassign_target(ctx.other_scope, program, member)
      assert {:error, :not_found} = Programs.unassign_target(nil, program, member)
      assert Repo.get!(DeliveryTarget, member.id).program_id == program.id
    end
  end

  describe "list_member_targets/2 and list_assignable_targets/2" do
    test "list_member_targets returns only the members visible to the scope",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)

      later =
        put_member(visible_target(user, ctx.column, %{target_date: ~D[2027-05-01]}), program)

      sooner =
        put_member(visible_target(user, ctx.column, %{target_date: ~D[2027-01-01]}), program)

      put_member(visible_target(ctx.other_user, ctx.other_column), program)
      _outside = visible_target(user, ctx.column)

      assert ids(Programs.list_member_targets(scope, program)) == [sooner.id, later.id]
    end

    test "list_removable_member_targets lists every member for the owner, seen or not",
         %{scope: scope, user: user} = ctx do
      program = program_fixture(user)

      later =
        put_member(visible_target(user, ctx.column, %{target_date: ~D[2027-05-01]}), program)

      sooner =
        put_member(visible_target(user, ctx.column, %{target_date: ~D[2027-01-01]}), program)

      hidden =
        ctx.other_user
        |> visible_target(ctx.other_column, %{target_date: ~D[2027-03-01]})
        |> put_member(program)

      _outside = visible_target(user, ctx.column)

      removable = Programs.list_removable_member_targets(scope, program)

      # Seen members first, in date order; the hidden one last with only its
      # id and program, so its current name and date are not shown.
      assert ids(removable) == [sooner.id, later.id, hidden.id]
      assert %DeliveryTarget{name: nil, target_date: nil} = List.last(removable)
      assert List.last(removable).program_id == program.id
      assert hd(removable).name == sooner.name

      assert Programs.list_removable_member_targets(ctx.other_scope, program) == []
      assert Programs.list_removable_member_targets(nil, program) == []
    end

    test "list_assignable_targets lists visible, active targets in no program",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      other_program = program_fixture(user)
      free = visible_target(user, ctx.column)
      foreign_owned = visible_target(other_user, ctx.column)
      put_member(visible_target(user, ctx.column), other_program)
      put_member(visible_target(user, ctx.column), program)
      archive!(visible_target(user, ctx.column))
      _invisible = visible_target(other_user, ctx.other_column)

      assert scope |> Programs.list_assignable_targets(program) |> ids() |> Enum.sort() ==
               Enum.sort([free.id, foreign_owned.id])

      assert Programs.list_assignable_targets(ctx.other_scope, program) == []
      assert Programs.list_assignable_targets(nil, program) == []
    end
  end

  describe "list_unavailable_targets/2" do
    test "lists visible, active targets in other programs with their program loaded",
         %{scope: scope, user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      other_program = program_fixture(other_user, %{name: "Other Program"})

      later =
        put_member(
          visible_target(other_user, ctx.column, %{target_date: ~D[2027-05-01]}),
          other_program
        )

      sooner =
        put_member(
          visible_target(user, ctx.column, %{target_date: ~D[2027-01-01]}),
          other_program
        )

      put_member(visible_target(user, ctx.column), program)
      _free = visible_target(user, ctx.column)
      archive!(put_member(visible_target(user, ctx.column), other_program))
      put_member(visible_target(other_user, ctx.other_column), other_program)

      unavailable = Programs.list_unavailable_targets(scope, program)

      assert ids(unavailable) == [sooner.id, later.id]
      assert Enum.all?(unavailable, &(&1.program.name == "Other Program"))
    end

    test "returns [] when the scoped user does not own the program",
         %{user: user, other_user: other_user} = ctx do
      program = program_fixture(user)
      put_member(visible_target(user, ctx.column), program_fixture(other_user))

      assert Programs.list_unavailable_targets(ctx.other_scope, program) == []
      assert Programs.list_unavailable_targets(nil, program) == []
    end
  end

  describe "Queries.put_program/2 and lock_program/1" do
    test "put_program refuses a target archived after it was read", %{user: user} = ctx do
      program = program_fixture(user)
      target = visible_target(user, ctx.column)
      archive!(target)

      assert Kanban.Programs.Queries.put_program(target.id, program.id) == nil
      assert is_nil(Repo.get!(DeliveryTarget, target.id).program_id)
    end

    test "lock_program returns the program row, or nil when it is gone", %{user: user} do
      program = program_fixture(user)

      assert {:ok, %Program{id: id}} =
               Repo.transact(fn -> {:ok, Kanban.Programs.Queries.lock_program(program.id)} end)

      assert id == program.id
      assert {:ok, nil} = Repo.transact(fn -> {:ok, Kanban.Programs.Queries.lock_program(-1)} end)
    end
  end

  describe "archive_program/2 and unarchive_program/2" do
    test "archive_program refuses unless the derived status is complete, and only for the owner",
         %{scope: scope, user: user, column: column} = ctx do
      program = program_fixture(user)

      # An empty program derives :on_track, so it can never be archived.
      assert {:error, :not_complete} = Programs.archive_program(scope, program.id)

      target = visible_target(user, column)
      put_member(target, program)
      assert {:error, :not_complete} = Programs.archive_program(scope, program.id)

      complete_goals!(target)

      assert {:error, :not_found} = Programs.archive_program(ctx.other_scope, program.id)
      assert {:error, :not_found} = Programs.archive_program(nil, program.id)
      assert {:error, :not_found} = Programs.archive_program(scope, -1)
      assert is_nil(Repo.reload!(program).archived_at)

      assert {:ok, %Program{archived_at: %DateTime{}, last_notified_status: "complete"}} =
               Programs.archive_program(scope, program.id)

      assert %DateTime{microsecond: {0, 0}} = Repo.reload!(program).status_changed_at

      assert ids(Programs.list_archived_programs(scope)) == [program.id]
    end

    # D485: programs reuse Targets.Progress, so an unfinished goal archived
    # with no reason must keep the program's gate closed too.
    test "archive_program refuses when a member goal was archived unfinished",
         %{scope: scope, user: user, column: column} do
      program = program_fixture(user)
      target = visible_target(user, column)
      put_member(target, program)

      [goal] = from(t in Kanban.Tasks.Task, where: t.target_id == ^target.id) |> Repo.all()

      goal
      |> Ecto.Changeset.change(status: :in_progress)
      |> Repo.update!()
      |> Kanban.Tasks.archive_task()

      assert {:error, :not_complete} = Programs.archive_program(scope, program.id)
      assert is_nil(Repo.reload!(program).archived_at)
    end

    test "archive_program re-derives the status from goals the owner can see",
         %{scope: scope, user: user, column: column} = ctx do
      program = program_fixture(user)
      target = visible_target(user, column)
      complete_goals!(target)
      put_member(target, program)

      # A second member whose only goal is open sits on a board the owner
      # cannot see, so it does not hold the archive back.
      hidden = visible_target(ctx.other_user, ctx.other_column)
      put_member(hidden, program)

      assert {:ok, %Program{archived_at: %DateTime{}}} =
               Programs.archive_program(scope, program.id)
    end

    test "archive_program on an already-archived program is a no-op that keeps archived_at",
         %{scope: scope, user: user, column: column} do
      program = program_fixture(user)
      target = visible_target(user, column)
      complete_goals!(target)
      put_member(target, program)

      assert {:ok, %Program{archived_at: first}} = Programs.archive_program(scope, program.id)

      assert {:ok, %Program{archived_at: ^first}} = Programs.archive_program(scope, program.id)
      assert Repo.reload!(program).archived_at == first
    end

    test "unarchive_program restores an archived program for its owner",
         %{scope: scope, user: user, column: column} = ctx do
      program = user |> program_fixture() |> archive!()
      user |> visible_target(column) |> put_member(program)

      assert {:error, :not_found} = Programs.unarchive_program(ctx.other_scope, program.id)
      assert %DateTime{} = Repo.reload!(program).archived_at

      # Not gated on status: the member goal is open.
      assert {:ok, %Program{archived_at: nil}} = Programs.unarchive_program(scope, program.id)
      assert ids(Programs.list_programs(scope)) == [program.id]
    end
  end

  describe "telemetry" do
    test "emits one event per saved change and none for a refusal or a no-op",
         %{scope: scope, user: user} = ctx do
      attach_telemetry([
        [:kanban, :program, :created],
        [:kanban, :program, :updated],
        [:kanban, :program, :target_assigned],
        [:kanban, :program, :target_unassigned]
      ])

      {:ok, program} = Programs.create_program(scope, %{name: "P", target_date: ~D[2027-01-01]})
      program_id = program.id
      user_id = user.id

      assert_receive {:telemetry_event, [:kanban, :program, :created], %{count: 1},
                      %{program_id: ^program_id, actor_user_id: ^user_id}}

      {:ok, _} = Programs.update_program(scope, program, %{name: "Q"})

      assert_receive {:telemetry_event, [:kanban, :program, :updated], %{count: 1},
                      %{program_id: ^program_id, fields: [:name]}}

      {:ok, _} = Programs.update_program(scope, program, %{})

      target = visible_target(user, ctx.column)
      target_id = target.id
      {:ok, _} = Programs.assign_target(scope, program, target)

      assert_receive {:telemetry_event, [:kanban, :program, :target_assigned], %{count: 1},
                      %{program_id: ^program_id, target_id: ^target_id, actor_user_id: ^user_id}}

      {:ok, _} = Programs.assign_target(scope, program, target)
      other = program_fixture(user)
      {:error, :already_in_program} = Programs.assign_target(scope, other, target)

      {:ok, _} = Programs.unassign_target(scope, target)

      assert_receive {:telemetry_event, [:kanban, :program, :target_unassigned], %{count: 1},
                      %{program_id: ^program_id, target_id: ^target_id}}

      {:ok, _} = Programs.unassign_target(scope, target)
      {:error, :not_authorized} = Programs.create_program(nil, %{})

      refute_receive {:telemetry_event, _, _, _}
    end
  end

  describe "stored forecast estimate (W2982)" do
    @forecast_now ~U[2026-07-07 00:00:00Z]
    @forecast_today ~D[2026-07-07]

    # A program member target with one goal holding `remaining` open children.
    defp estimable_member(owner, program, column, remaining) do
      target = delivery_target_fixture(owner)
      goal = task_fixture(column, %{type: :goal})
      goal |> Ecto.Changeset.change(target_id: target.id) |> Repo.update!()
      for _ <- 1..remaining, do: task_fixture(column, %{parent_id: goal.id})
      put_member(target, program)
    end

    test "program summaries use the stored program p50 date", ctx do
      program = program_fixture(ctx.user, %{target_date: ~D[2026-07-20]})
      target = estimable_member(ctx.user, program, ctx.column, 2)

      program_p50 = Date.add(@forecast_today, 21)
      target_p50 = Date.add(@forecast_today, 8)
      program_forecast_fixture(program, program_p50, %{p85_date: Date.add(@forecast_today, 40)})
      target_forecast_fixture(target, target_p50, %{p85_date: Date.add(@forecast_today, 30)})

      assert [summary] = Programs.list_programs_with_status(ctx.scope, @forecast_now)
      assert summary.estimated_completion_date == program_p50
      # The p50 date is after the program's target date, so the badge agrees.
      assert summary.status == :at_risk

      assert %{summary: detail, targets: [row]} =
               Programs.get_program_progress(ctx.scope, program, @forecast_now)

      assert detail.estimated_completion_date == program_p50
      assert row.estimated_completion_date == target_p50
    end

    test "programs with stored forecasts read one row query per kind and no lead-time query",
         ctx do
      for n <- 1..2 do
        program = program_fixture(ctx.user)
        target = estimable_member(ctx.user, program, ctx.column, n)
        program_forecast_fixture(program, Date.add(@forecast_today, n))
        target_forecast_fixture(target, Date.add(@forecast_today, n))
      end

      read = fn -> Programs.list_programs_with_status(ctx.scope, @forecast_now) end

      assert program_query_count(read, "\"program_forecasts\"") == 1
      assert program_query_count(read, "\"target_forecasts\"") == 1
      assert program_query_count(read, "EXTRACT(EPOCH") == 0
    end

    test "a program with no stored row falls back to the lead-time estimate", ctx do
      program = program_fixture(ctx.user)
      estimable_member(ctx.user, program, ctx.column, 1)

      read = fn -> Programs.list_programs_with_status(ctx.scope, @forecast_now) end

      # No history in the window, so the fallback estimate is nil, and the
      # fallback still issues its one lead-time query.
      assert [%{estimated_completion_date: nil}] = read.()
      assert program_query_count(read, "EXTRACT(EPOCH") == 1
    end

    test "a program whose only history is on the window edge day shows an estimate", ctx do
      # D488: at 10:00Z the forecast sample starts at midnight UTC on
      # 2026-04-08. The member's only completion, at 00:30Z that day, counts
      # toward the stored rows, so the lead-time fallback beside their
      # p50-less rows must count it too, on the summary and the member row.
      now = ~U[2026-07-07 10:00:00Z]
      assert {~D[2026-04-08], _} = Kanban.Forecasts.Compute.window(now)

      program = program_fixture(ctx.user)
      target = estimable_member(ctx.user, program, ctx.column, 1)
      beyond = %{outcome: "beyond_horizon"}
      program_forecast_fixture(program, nil, beyond)
      target_forecast_fixture(target, nil, beyond)

      completed_on_edge_day(ctx.column)
      expected = Kanban.Targets.Estimation.estimated_completion_date([2 * 86_400], 1, now)
      assert expected != nil

      assert [%{estimated_completion_date: ^expected}] =
               Programs.list_programs_with_status(ctx.scope, now)

      assert %{
               summary: %{estimated_completion_date: ^expected},
               targets: [%{estimated_completion_date: ^expected}]
             } = Programs.get_program_progress(ctx.scope, program, now)
    end

    # A completed task finished at 00:30Z on 2026-04-08 with a 2-day lead.
    defp completed_on_edge_day(column) do
      column
      |> task_fixture()
      |> Ecto.Changeset.change(
        status: :completed,
        completed_at: ~U[2026-04-08 00:30:00Z],
        inserted_at: ~N[2026-04-06 00:30:00]
      )
      |> Repo.update!()
    end
  end

  # Counts the Repo queries whose SQL contains `fragment` while `fun` runs.
  # This module is not async, so a global handler sees only this test's reads.
  defp program_query_count(fun, fragment) do
    ref = :counters.new(1, [])
    handler_id = "programs-forecast-qc-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if String.contains?(metadata[:query] || "", fragment), do: :counters.add(ref, 1, 1)
      end,
      nil
    )

    try do
      fun.()
      :counters.get(ref, 1)
    after
      :telemetry.detach(handler_id)
    end
  end
end

defmodule Kanban.ProgramsAssignRaceTest do
  @moduledoc """
  Shows that two concurrent `Kanban.Programs.assign_target/3` calls for one
  target leave it in exactly one program, using real, separate Postgres
  sessions: a second session locks the target row and puts it in program A;
  an assign to program B started meanwhile has already read the target as
  free, waits on the row lock, then finds it taken and is refused.

  The test sandbox never commits, so a second session cannot see sandboxed
  rows. This module therefore checks out unsandboxed connections and commits
  its fixtures for real, which is why it is not async. The fixtures are
  inserted straight through `Repo`, and `on_exit` deletes them by this test's
  unique names.
  """
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox
  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks
  alias Kanban.Workspaces.Workspace

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    uniq = System.unique_integer([:positive])
    # Registered before the first insert, so a setup that fails part-way
    # still deletes whatever it committed.
    on_exit(fn -> delete_committed(uniq) end)
    user = Repo.insert!(%User{email: "program-race-#{uniq}@example.com"})

    workspace =
      Repo.insert!(%Workspace{
        name: "Program race #{uniq}",
        slug: "program-race-#{uniq}",
        personal: true
      })

    board = Repo.insert!(%Board{name: "Program race #{uniq}", workspace_id: workspace.id})
    Repo.insert!(%BoardUser{board_id: board.id, user_id: user.id, access: :owner})
    column = Repo.insert!(%Column{board_id: board.id, name: "Backlog", position: 0})

    target =
      Repo.insert!(%DeliveryTarget{
        name: "Program race #{uniq}",
        target_date: ~D[2027-01-01],
        owner_id: user.id
      })

    Repo.insert!(%Tasks.Task{
      title: "Program race goal",
      column_id: column.id,
      position: 0,
      type: :goal,
      target_id: target.id
    })

    [program_a, program_b] =
      for suffix <- ["a", "b"] do
        Repo.insert!(%Program{
          name: "Program race #{uniq} #{suffix}",
          target_date: ~D[2027-01-01],
          owner_id: user.id
        })
      end

    %{user: user, column: column, target: target, program_a: program_a, program_b: program_b}
  end

  test "archive_program waits for a concurrent assign and refuses once an unfinished target joined",
       ctx do
    # Program A is complete: its only member's one goal is done.
    done =
      Repo.insert!(%DeliveryTarget{
        name: ctx.target.name,
        target_date: ~D[2027-01-01],
        owner_id: ctx.user.id,
        program_id: ctx.program_a.id
      })

    Repo.insert!(%Tasks.Task{
      title: "Program race done goal",
      column_id: ctx.column.id,
      position: 1,
      type: :goal,
      status: :completed,
      target_id: done.id
    })

    # A second session holds program A's row, as assign_target/3 now does,
    # and adds the unfinished target before it commits.
    holder = hold_program_and_assign(ctx.program_a.id, ctx.target.id)

    archive =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.checkout(fn ->
          Repo.query!("SET lock_timeout = '5s'")
          result = Programs.archive_program(Scope.for_user(ctx.user), ctx.program_a.id)
          Repo.query!("RESET lock_timeout")
          result
        end)
      end)

    await_lock_waiters(1)
    send(holder.pid, :proceed)
    assert Task.await(holder) == :assigned

    assert Task.await(archive) == {:error, :not_complete}
    assert is_nil(Repo.get!(Program, ctx.program_a.id).archived_at)
  end

  # A second session that locks program `program_id`'s row FOR UPDATE, holds
  # it until told to proceed, then puts target `target_id` in that program and
  # commits.
  defp hold_program_and_assign(program_id, target_id) do
    test_pid = self()
    conn = second_session()

    holder =
      Task.async(fn ->
        {:ok, result} =
          Postgrex.transaction(conn, fn c ->
            Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])
            Postgrex.query!(c, "SELECT id FROM programs WHERE id = $1 FOR UPDATE", [program_id])
            send(test_pid, :holding)

            receive do
              :proceed ->
                Postgrex.query!(c, "UPDATE delivery_targets SET program_id = $1 WHERE id = $2", [
                  program_id,
                  target_id
                ])

                :assigned
            end
          end)

        result
      end)

    assert_receive :holding, 5_000
    holder
  end

  test "two concurrent assign_target calls for one target leave it in exactly one program",
       ctx do
    holder = hold_and_assign(ctx.target.id, ctx.program_a.id)

    assign = start_assign(ctx)
    await_lock_waiters(1)

    send(holder.pid, :proceed)
    assert Task.await(holder) == :assigned

    assert Task.await(assign) == {:error, :already_in_program}
    assert Repo.get!(DeliveryTarget, ctx.target.id).program_id == ctx.program_a.id
  end

  # A second session that locks the target row FOR UPDATE, as a competing
  # assign's UPDATE does, holds it until told to proceed, then puts the target
  # in `program_id` and commits.
  defp hold_and_assign(target_id, program_id) do
    test_pid = self()
    conn = second_session()

    holder =
      Task.async(fn ->
        {:ok, result} =
          Postgrex.transaction(conn, fn c ->
            Postgrex.query!(c, "SET LOCAL lock_timeout = '5s'", [])

            Postgrex.query!(c, "SELECT id FROM delivery_targets WHERE id = $1 FOR UPDATE", [
              target_id
            ])

            send(test_pid, :holding)

            receive do
              :proceed ->
                Postgrex.query!(c, "UPDATE delivery_targets SET program_id = $1 WHERE id = $2", [
                  program_id,
                  target_id
                ])

                :assigned
            end
          end)

        result
      end)

    assert_receive :holding, 5_000
    holder
  end

  defp start_assign(ctx) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)

      Repo.checkout(fn ->
        Repo.query!("SET lock_timeout = '5s'")
        result = Programs.assign_target(Scope.for_user(ctx.user), ctx.program_b, ctx.target)
        Repo.query!("RESET lock_timeout")
        result
      end)
    end)
  end

  defp await_lock_waiters(expected, attempts \\ 500)

  defp await_lock_waiters(expected, 0),
    do: flunk("expected #{expected} sessions waiting on a lock, saw #{lock_waiters()}")

  defp await_lock_waiters(expected, attempts) do
    if lock_waiters() == expected do
      :ok
    else
      Process.sleep(10)
      await_lock_waiters(expected, attempts - 1)
    end
  end

  defp lock_waiters do
    %{rows: [[count]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity " <>
          "WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end

  # A raw connection outside the sandbox, so its row lock really contends
  # with the assign's. Linked to the test process, so it closes with the test.
  defp second_session do
    config = Keyword.drop(Repo.config(), [:pool, :pool_size, :ownership_timeout])
    {:ok, conn} = Postgrex.start_link(config)
    conn
  end

  # on_exit runs in its own process, which needs its own connection. Every
  # fixture is found by this test's unique name, so nothing it did not commit
  # is touched.
  defp delete_committed(uniq) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    name = "Program race #{uniq}"

    board_ids = from(b in Board, where: b.name == ^name, select: b.id)
    column_ids = from(c in Column, where: c.board_id in subquery(board_ids), select: c.id)
    from(t in Tasks.Task, where: t.column_id in subquery(column_ids)) |> Repo.delete_all()
    from(dt in DeliveryTarget, where: dt.name == ^name) |> Repo.delete_all()
    from(p in Program, where: like(p.name, ^"#{name} %")) |> Repo.delete_all()
    from(c in Column, where: c.board_id in subquery(board_ids)) |> Repo.delete_all()
    from(b in BoardUser, where: b.board_id in subquery(board_ids)) |> Repo.delete_all()
    from(b in Board, where: b.name == ^name) |> Repo.delete_all()
    from(w in Workspace, where: w.slug == ^"program-race-#{uniq}") |> Repo.delete_all()
    from(u in User, where: u.email == ^"program-race-#{uniq}@example.com") |> Repo.delete_all()
  end
end
