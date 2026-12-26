defmodule KanbanWeb.ProgramLive.FormTest do
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Programs
  alias Kanban.Programs.Program
  alias Kanban.Repo
  alias Kanban.Targets.DeliveryTarget

  @create_attrs %{name: "Platform Relaunch", target_date: "2027-03-31", description: "all of it"}
  @update_attrs %{name: "Renamed Program", target_date: "2027-06-30", description: "revised"}
  @invalid_attrs %{name: "", target_date: "", description: ""}

  # A target owned by `owner` with one goal on `column`, so it is visible to
  # anyone who can access that column's board.
  defp visible_target(owner, column, attrs) do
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

  defp archive!(target) do
    target
    |> DeliveryTarget.archive_changeset(%{archived_at: DateTime.utc_now()})
    |> Repo.update!()
  end

  defp row(id), do: "#program-target-manage-row-#{id}"

  defp member_ids(user, program) do
    user |> Scope.for_user() |> Programs.list_member_targets(program) |> Enum.map(& &1.id)
  end

  describe "new" do
    setup [:register_and_log_in_user]

    test "renders the form without the target lists", %{conn: conn} do
      {:ok, _live, html} = live(conn, ~p"/programs/new")

      assert html =~ "New Program"
      assert html =~ "program-form"
      refute html =~ "Member Targets"
    end

    test "validate shows errors for a blank name or missing date", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/new")

      html =
        form_live
        |> form("#program-form", program: @invalid_attrs)
        |> render_change()

      # One error for the blank name and one for the missing date
      assert html |> String.split("can&#39;t be blank") |> length() == 3
    end

    test "create saves and redirects to /programs/:id", %{conn: conn, user: user} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/new")

      form_live
      |> form("#program-form", program: @create_attrs)
      |> render_submit()

      program = Repo.one!(Program)
      assert program.owner_id == user.id
      assert program.name == "Platform Relaunch"
      assert program.target_date == ~D[2027-03-31]

      {path, flash} = assert_redirect(form_live)
      assert path == "/programs/#{program.id}"
      assert flash["info"] == "Program created successfully"
    end

    test "submitting invalid input stays on the form and creates nothing", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/new")

      html =
        form_live
        |> form("#program-form", program: @invalid_attrs)
        |> render_submit()

      assert html =~ "can&#39;t be blank"
      assert Repo.aggregate(Program, :count) == 0
    end

    test "a crafted membership event on the new page is refused", %{conn: conn} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/new")

      assert render_hook(form_live, "assign_target", %{"target_id" => "1"}) =~
               "Save the program before adding targets"

      assert render_hook(form_live, "unassign_target", %{"target_id" => "1"}) =~
               "Save the program before adding targets"
    end
  end

  describe "edit" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      column = user |> board_fixture() |> column_fixture()
      %{column: column, program: program_fixture(user, %{name: "Mine"})}
    end

    test "the owner edits name, date and description and is redirected to /programs/:id",
         %{conn: conn, program: program} do
      {:ok, form_live, html} = live(conn, ~p"/programs/#{program}/edit")
      assert html =~ "Edit Program"

      form_live
      |> form("#program-form", program: @update_attrs)
      |> render_submit()

      {path, flash} = assert_redirect(form_live)
      assert path == "/programs/#{program.id}"
      assert flash["info"] == "Program updated successfully"

      updated = Repo.get!(Program, program.id)
      assert updated.name == "Renamed Program"
      assert updated.target_date == ~D[2027-06-30]
      assert updated.description == "revised"
    end

    test "an invalid edit re-renders errors and changes nothing",
         %{conn: conn, program: program} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")

      assert form_live
             |> form("#program-form", program: @invalid_attrs)
             |> render_submit() =~ "can&#39;t be blank"

      assert Repo.get!(Program, program.id).name == "Mine"
    end

    test "add and remove target update both lists",
         %{conn: conn, user: user, column: column, program: program} do
      target = visible_target(user, column, %{name: "Checkout Revamp"})

      {:ok, form_live, html} = live(conn, ~p"/programs/#{program}/edit")
      assert html =~ "No targets are in this program yet."
      assert has_element?(form_live, "[data-assignable-targets] #{row(target.id)}")
      refute has_element?(form_live, "[data-member-targets]")

      form_live
      |> element("[data-assignable-targets] #{row(target.id)} button", "Add")
      |> render_click()

      assert has_element?(form_live, "[data-member-targets] #{row(target.id)}")
      refute has_element?(form_live, "[data-assignable-targets]")
      assert member_ids(user, program) == [target.id]

      form_live
      |> element("[data-member-targets] #{row(target.id)} button", "Remove")
      |> render_click()

      assert has_element?(form_live, "[data-assignable-targets] #{row(target.id)}")
      refute has_element?(form_live, "[data-member-targets]")
      assert member_ids(user, program) == []
    end

    test "a member the owner can no longer see is listed without its name and can be removed",
         %{conn: conn, program: program} do
      stranger = user_fixture()
      stranger_column = stranger |> board_fixture() |> column_fixture()

      stranded =
        put_member(
          visible_target(stranger, stranger_column, %{
            name: "Stranded",
            target_date: ~D[2031-07-19]
          }),
          program
        )

      {:ok, form_live, html} = live(conn, ~p"/programs/#{program}/edit")
      refute html =~ "Stranded"
      assert has_element?(form_live, "[data-member-targets] #{row(stranded.id)}")
      # Only the text of the list: an id or a token in the page can hold "2031".
      refute has_element?(form_live, "[data-member-targets]", "2031")

      assert has_element?(
               form_live,
               "#{row(stranded.id)} [data-hidden-target]",
               "A target you can no longer see"
             )

      form_live
      |> element("[data-member-targets] #{row(stranded.id)} button", "Remove")
      |> render_click()

      refute has_element?(form_live, "[data-member-targets]")
      assert is_nil(Repo.get!(DeliveryTarget, stranded.id).program_id)
    end

    test "a colleague's target on a board the owner can only read is not offered and cannot be added",
         %{conn: conn, user: user, program: program} do
      colleague = user_fixture()
      board = board_fixture(colleague)
      {:ok, _} = Kanban.Boards.add_user_to_board(board, user, :read_only, colleague)
      theirs = visible_target(colleague, column_fixture(board), %{name: "Not Mine To Move"})

      {:ok, form_live, html} = live(conn, ~p"/programs/#{program}/edit")
      refute html =~ "Not Mine To Move"

      assert render_click(form_live, "assign_target", %{"target_id" => "#{theirs.id}"}) =~
               "Could not add target"

      assert is_nil(Repo.get!(DeliveryTarget, theirs.id).program_id)
    end

    test "a target in another program is shown unavailable and cannot be added",
         %{conn: conn, user: user, column: column, program: program} do
      other_program = program_fixture(user_fixture(), %{name: "Someone Else's"})
      taken = put_member(visible_target(user, column, %{name: "Taken"}), other_program)

      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")

      assert has_element?(form_live, "[data-unavailable-targets] #{row(taken.id)}")
      refute has_element?(form_live, "[data-unavailable-targets] #{row(taken.id)} button")

      assert form_live
             |> element("[data-unavailable-targets] #{row(taken.id)} [data-unavailable-note]")
             |> render() =~ "In Someone Else&#39;s"

      refute has_element?(form_live, "[data-assignable-targets] #{row(taken.id)}")

      # The hidden button is not the gate: the server refuses the event too.
      assert render_hook(form_live, "assign_target", %{"target_id" => to_string(taken.id)}) =~
               "Could not add target"

      assert Repo.get!(DeliveryTarget, taken.id).program_id == other_program.id
      assert member_ids(user, program) == []
    end

    test "a membership event without a target_id flashes instead of crashing",
         %{conn: conn, user: user} do
      program = program_fixture(user)
      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")

      assert render_hook(form_live, "assign_target", %{}) =~ "Could not add target"

      assert render_hook(form_live, "unassign_target", %{"id" => "1"}) =~
               "Could not remove target"

      assert Process.alive?(form_live.pid)
    end

    test "a target archived or moved after render is refused and leaves the list",
         %{conn: conn, user: user, column: column, program: program} do
      archived = visible_target(user, column, %{name: "Soon Archived"})
      moved = visible_target(user, column, %{name: "Soon Moved"})

      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")
      assert has_element?(form_live, "[data-assignable-targets] #{row(archived.id)}")
      assert has_element?(form_live, "[data-assignable-targets] #{row(moved.id)}")

      archive!(archived)
      put_member(moved, program_fixture(user, %{name: "Elsewhere"}))

      assert form_live
             |> element("[data-assignable-targets] #{row(archived.id)} button")
             |> render_click() =~ "Could not add target"

      refute has_element?(form_live, row(archived.id))

      # The refusal above refreshed the lists, so the moved target is already
      # shown unavailable; a click from the stale page is replayed as an event.
      assert has_element?(form_live, "[data-unavailable-targets] #{row(moved.id)}")

      assert render_hook(form_live, "assign_target", %{"target_id" => to_string(moved.id)}) =~
               "Could not add target"

      assert has_element?(form_live, "[data-unavailable-targets] #{row(moved.id)}")
      assert member_ids(user, program) == []
    end

    test "malformed target ids are refused without crashing", %{conn: conn, program: program} do
      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")

      for id <- ["abc", "99999999999999999999", "-1", ""] do
        assert render_hook(form_live, "assign_target", %{"target_id" => id}) =~
                 "Could not add target"

        assert render_hook(form_live, "unassign_target", %{"target_id" => id}) =~
                 "Could not remove target"
      end
    end

    test "removing a target that is not a member of this program is refused",
         %{conn: conn, user: user, column: column, program: program} do
      other_program = program_fixture(user, %{name: "Also Mine"})
      elsewhere = put_member(visible_target(user, column, %{name: "Elsewhere"}), other_program)

      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")

      assert render_hook(form_live, "unassign_target", %{"target_id" => to_string(elsewhere.id)}) =~
               "Could not remove target"

      assert Repo.get!(DeliveryTarget, elsewhere.id).program_id == other_program.id
    end

    test "a member moved to another owned program after render is not removed from it",
         %{conn: conn, user: user, column: column, program: program} do
      member = put_member(visible_target(user, column, %{name: "Moving"}), program)
      {:ok, form_live, _html} = live(conn, ~p"/programs/#{program}/edit")
      assert has_element?(form_live, "[data-member-targets] #{row(member.id)}")

      other_program = program_fixture(user, %{name: "Also Mine"})
      member |> Ecto.Changeset.change(program_id: other_program.id) |> Repo.update!()

      assert form_live
             |> element("[data-member-targets] #{row(member.id)} button", "Remove")
             |> render_click() =~ "Could not remove target"

      assert Repo.get!(DeliveryTarget, member.id).program_id == other_program.id
      assert has_element?(form_live, "[data-unavailable-targets] #{row(member.id)}")
    end

    test "a non-owner opening edit is redirected with a flash", %{conn: conn} do
      program = program_fixture(user_fixture())

      assert {:error, {:live_redirect, %{to: "/boards", flash: flash}}} =
               live(conn, ~p"/programs/#{program}/edit")

      assert flash["error"] == "Only the program owner can edit this program"
    end

    test "a malformed or missing program id is redirected with a flash", %{conn: conn} do
      for id <- ["abc", "0", "99999999"] do
        assert {:error, {:live_redirect, %{to: "/boards", flash: flash}}} =
                 live(conn, "/programs/#{id}/edit")

        assert flash["error"] == "Only the program owner can edit this program"
      end
    end
  end

  describe "anonymous" do
    test "the new form redirects to the login page", %{conn: conn} do
      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/programs/new")
      assert to =~ "/users/log-in"
    end

    test "the edit form redirects to the login page", %{conn: conn} do
      program = program_fixture(user_fixture())

      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/programs/#{program}/edit")
      assert to =~ "/users/log-in"
    end
  end
end
