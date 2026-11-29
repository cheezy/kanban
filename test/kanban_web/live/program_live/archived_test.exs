defmodule KanbanWeb.ProgramLive.ArchivedTest do
  @moduledoc """
  Listing and Unarchive tests for `KanbanWeb.ProgramLive.Archived` at
  `/programs/archived`.
  """
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ProgramsFixtures
  import Kanban.TargetsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Programs.Program
  alias Kanban.Repo

  # An archived program owned by `owner` with one member target whose goal is
  # on `column`, so it is listed for anyone who can access that board.
  defp archived_program(owner, column, attrs) do
    program = program_fixture(owner, attrs)
    target = delivery_target_fixture(owner)

    column
    |> task_fixture(%{type: :goal})
    |> Ecto.Changeset.change(target_id: target.id)
    |> Repo.update!()

    target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
    program |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()
  end

  setup :register_and_log_in_user

  setup %{user: user} do
    %{column: user |> board_fixture() |> column_fixture()}
  end

  describe "routing" do
    test "/programs/archived renders the Archived page, not ProgramLive.Show", %{conn: conn} do
      {:ok, live, _html} = live(conn, ~p"/programs/archived")

      assert has_element?(live, "[data-archived-programs-screen]")
    end
  end

  describe "mount/3" do
    test "renders the empty state when there are no archived programs", %{conn: conn} do
      {:ok, live, html} = live(conn, ~p"/programs/archived")

      assert html =~ "Archived programs"
      assert has_element?(live, "[data-archived-programs-empty]")
      refute has_element?(live, "[data-archived-program-row]")
    end

    test "does not list an active program", %{conn: conn, user: user, column: column} do
      program = archived_program(user, column, %{name: "Still Running"})
      program |> Ecto.Changeset.change(archived_at: nil) |> Repo.update!()

      {:ok, _live, html} = live(conn, ~p"/programs/archived")

      refute html =~ "Still Running"
    end

    test "renders each row's description, due date and archived age, linking to the program",
         %{conn: conn, user: user, column: column} do
      program = archived_program(user, column, %{name: "Shipped", description: "All done"})

      {:ok, live, html} = live(conn, ~p"/programs/archived")

      assert html =~ "Shipped"
      assert html =~ "All done"
      assert html =~ "Due."
      assert has_element?(live, "[data-archived-at]")
      assert has_element?(live, ~s([data-archived-program-link][href="/programs/#{program.id}"]))
    end
  end

  describe "unarchive event" do
    test "lists archived programs and Unarchive restores one",
         %{conn: conn, user: user, column: column} do
      program = archived_program(user, column, %{name: "Back Again"})

      {:ok, live, html} = live(conn, ~p"/programs/archived")
      assert html =~ "Back Again"
      assert has_element?(live, ~s([data-program-id="#{program.id}"] [data-unarchive-program]))

      html =
        live
        |> element(~s([data-program-id="#{program.id}"] [data-unarchive-program]))
        |> render_click()

      assert html =~ "Program unarchived successfully"
      refute has_element?(live, "[data-archived-program-row]")
      assert is_nil(Repo.get!(Program, program.id).archived_at)
    end

    test "a non-owner who can see the program gets a plain row with no link and no Unarchive",
         %{conn: conn, column: column} do
      other = user_fixture()

      program =
        archived_program(other, column, %{
          name: "Colleague Program",
          description: "Owner-only notes"
        })

      {:ok, live, html} = live(conn, ~p"/programs/archived")

      row = ~s([data-program-id="#{program.id}"])
      assert html =~ "Colleague Program"
      assert has_element?(live, "#{row} [data-archived-program-summary]")
      refute has_element?(live, "#{row} [data-archived-program-link]")
      refute has_element?(live, "#{row} [data-unarchive-program]")
      refute html =~ ~s(href="/programs/#{program.id}")
      # The description is the owner's, like the program page it would open.
      refute html =~ "Owner-only notes"
    end

    test "a non-owner who sends unarchive anyway gets the not-found flash and keeps the row",
         %{conn: conn, column: column} do
      other = user_fixture()
      program = archived_program(other, column, %{name: "Colleague Program"})

      {:ok, live, _html} = live(conn, ~p"/programs/archived")

      assert render_hook(live, "unarchive", %{"id" => to_string(program.id)}) =~
               "Program not found"

      assert has_element?(live, ~s([data-program-id="#{program.id}"]))
      assert %DateTime{} = Repo.get!(Program, program.id).archived_at
    end

    test "a malformed id flashes not found instead of crashing", %{conn: conn} do
      {:ok, live, _html} = live(conn, ~p"/programs/archived")

      assert render_hook(live, "unarchive", %{"id" => "abc"}) =~ "Program not found"
    end
  end

  describe "mount/3 — anonymous" do
    test "redirects to the login page" do
      conn = Phoenix.ConnTest.build_conn()

      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/programs/archived")
    end
  end
end
