defmodule KanbanWeb.ProgramLive.ShowTest do
  @moduledoc """
  Mount, scoping and archive tests for `KanbanWeb.ProgramLive.Show` — the
  `/programs/:id` member-targets drill-down.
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
  alias Kanban.Targets.DeliveryTarget
  alias Kanban.Tasks.Task

  # A target owned by `owner` with one goal on `column`, so it is visible to
  # anyone who can access that column's board. `complete?: true` completes the
  # goal, the only state that derives :complete.
  defp visible_target(owner, column, attrs, opts \\ []) do
    target = delivery_target_fixture(owner, attrs)

    column
    |> task_fixture(%{type: :goal})
    |> Ecto.Changeset.change(target_id: target.id)
    |> Repo.update!()
    |> maybe_complete(opts)

    target
  end

  defp maybe_complete(goal, opts) do
    if Keyword.get(opts, :complete?, false) do
      goal
      |> Task.changeset(%{status: :completed, completed_at: DateTime.utc_now()})
      |> Repo.update!()
    else
      goal
    end
  end

  defp put_member(%DeliveryTarget{} = target, %Program{} = program) do
    target |> Ecto.Changeset.change(program_id: program.id) |> Repo.update!()
  end

  defp archive!(struct) do
    struct |> Ecto.Changeset.change(archived_at: DateTime.utc_now()) |> Repo.update!()
  end

  defp count_occurrences(haystack, needle) do
    haystack |> String.split(needle) |> length() |> Kernel.-(1)
  end

  setup :register_and_log_in_user

  setup %{user: user} do
    column = user |> board_fixture() |> column_fixture()
    %{column: column}
  end

  describe "mount/3 — happy path" do
    test "renders the hero and one row per member target with its status",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user, %{name: "Platform Relaunch"})
      done = visible_target(user, column, %{name: "Done Target"}, complete?: true)
      open = visible_target(user, column, %{name: "Open Target"})
      put_member(done, program)
      put_member(open, program)

      {:ok, _live, html} = live(conn, ~p"/programs/#{program}")

      assert html =~ "data-program-progress-header"
      assert html =~ "Platform Relaunch"
      assert html =~ "data-program-percentage"
      assert count_occurrences(html, "data-program-target-row") == 2

      for col <- ~w(name due estimate status progress chevron) do
        assert count_occurrences(html, ~s(data-target-col="#{col}")) == 2
      end

      assert html =~ "Done Target"
      assert html =~ "Open Target"
      assert html =~ ~s(href="/targets/#{done.id}")
      assert html =~ ~s(href="/targets/#{open.id}")
      assert html =~ ~s(data-target-status="complete")
      assert html =~ "2 targets"
    end

    test "renders an Edit link to the program's edit page", %{conn: conn, user: user} do
      program = program_fixture(user)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")

      assert has_element?(live, ~s([data-edit-program][href="/programs/#{program.id}/edit"]))
    end

    test "an empty program renders 0% and an empty-state row", %{conn: conn, user: user} do
      program = program_fixture(user, %{name: "Empty Program"})

      {:ok, live, html} = live(conn, ~p"/programs/#{program}")

      assert html =~ "Empty Program"
      assert live |> element("[data-program-percentage]") |> render() =~ ~r/>\s*0%\s*</
      assert has_element?(live, "[data-program-targets-empty]")
      refute has_element?(live, "[data-program-target-row]")
      refute has_element?(live, "[data-archive-program]")
    end

    test "an archived member target is shown as archived and still counts",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user)
      target = visible_target(user, column, %{name: "Shelved Target"}) |> archive!()
      put_member(target, program)

      {:ok, live, html} = live(conn, ~p"/programs/#{program}")

      assert html =~ "Shelved Target"
      assert has_element?(live, ~s([data-target-id="#{target.id}"] [data-target-archived]))
      assert live |> element("[data-program-target-count]") |> render() =~ "1 target"
    end

    test "a target on a board the viewer cannot access is left out of the rows and totals",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user)
      visible = visible_target(user, column, %{name: "Visible Target"})
      put_member(visible, program)

      other = user_fixture()
      other_column = other |> board_fixture() |> column_fixture()
      hidden = visible_target(other, other_column, %{name: "Hidden Target"})
      put_member(hidden, program)

      {:ok, live, html} = live(conn, ~p"/programs/#{program}")

      assert html =~ "Visible Target"
      refute html =~ "Hidden Target"
      assert count_occurrences(html, "data-program-target-row") == 1
      assert live |> element("[data-program-target-count]") |> render() =~ "1 target"
    end
  end

  describe "waits on (W3164)" do
    # A member target with open work and a predecessor holding a stored
    # forecast, so the predecessor moves the member's estimate.
    defp waiting_member(user, column, program) do
      member = visible_target(user, column, %{name: "Rollout"})
      predecessor = visible_target(user, column, %{name: "Platform"})

      for target <- [member, predecessor] do
        goal = Repo.get_by!(Task, target_id: target.id)
        task_fixture(column, %{parent_id: goal.id})
      end

      Kanban.ForecastsFixtures.target_forecast_fixture(predecessor, ~D[2027-03-01])
      target_dependency_fixture(member, predecessor)
      put_member(member, program)
      member
    end

    test "a row says which predecessor moved its estimate",
         %{conn: conn, user: user, column: column} do
      :ok = Kanban.FeatureFlags.enable_for_user(:target_dependencies, user)
      program = program_fixture(user, %{name: "Relaunch"})
      member = waiting_member(user, column, program)

      {:ok, view, _html} = live(conn, ~p"/programs/#{program}")

      assert has_element?(
               view,
               "[data-target-id='#{member.id}'] [data-target-col='estimate'] [data-target-waiting-on]",
               "Waits on Platform (est. Mar 1, 2027)"
             )
    end

    test "nothing renders with the flag off", %{conn: conn, user: user, column: column} do
      :ok = Kanban.FeatureFlags.disable_for_user(:target_dependencies, user)
      program = program_fixture(user, %{name: "Relaunch"})
      waiting_member(user, column, program)

      {:ok, view, _html} = live(conn, ~p"/programs/#{program}")

      assert has_element?(view, "[data-program-target-row]")
      refute has_element?(view, "[data-target-waiting-on]")
    end
  end

  describe "mount/3 — not found" do
    test "a non-owner is redirected to /boards with a flash", %{conn: conn, column: column} do
      other = user_fixture()
      program = program_fixture(other)
      # Visible to the viewer through a target on the viewer's own board, so
      # the redirect comes from ownership, not from visibility.
      target = visible_target(other, column, %{})
      put_member(target, program)

      assert {:error,
              {:live_redirect, %{to: "/boards", flash: %{"error" => "Program not found"}}}} =
               live(conn, ~p"/programs/#{program}")
    end

    test "a missing id is redirected to /boards with a flash", %{conn: conn} do
      assert {:error,
              {:live_redirect, %{to: "/boards", flash: %{"error" => "Program not found"}}}} =
               live(conn, ~p"/programs/999999999")
    end

    test "a malformed id is redirected to /boards with a flash", %{conn: conn} do
      assert {:error,
              {:live_redirect, %{to: "/boards", flash: %{"error" => "Program not found"}}}} =
               live(conn, "/programs/not-a-number")
    end
  end

  describe "archive" do
    test "Archive shows only for a complete program and archives it",
         %{conn: conn, user: user, column: column} do
      incomplete = program_fixture(user)
      put_member(visible_target(user, column, %{}), incomplete)

      {:ok, incomplete_live, _html} = live(conn, ~p"/programs/#{incomplete}")
      refute has_element?(incomplete_live, "[data-archive-program]")

      program = program_fixture(user)
      put_member(visible_target(user, column, %{}, complete?: true), program)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")
      assert has_element?(live, "[data-archive-program][data-confirm]")

      live |> element("[data-archive-program]") |> render_click()

      flash = assert_redirect(live, ~p"/programs/archived")
      assert flash["info"] == "Program archived successfully"
      assert %DateTime{} = Repo.get!(Program, program.id).archived_at
    end

    test "a program that stopped being complete is refused with a flash",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user)
      put_member(visible_target(user, column, %{}, complete?: true), program)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")

      # Another tab adds unfinished work after the page rendered the button.
      put_member(visible_target(user, column, %{}), program)

      assert live |> element("[data-archive-program]") |> render_click() =~
               "Only a complete program can be archived"

      assert is_nil(Repo.get!(Program, program.id).archived_at)
    end

    test "a program deleted after mount redirects with the not-found flash",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user)
      put_member(visible_target(user, column, %{}, complete?: true), program)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")
      Repo.delete!(program)

      live |> element("[data-archive-program]") |> render_click()

      flash = assert_redirect(live, ~p"/boards")
      assert flash["error"] == "Program not found"
    end

    test "an archived program shows the archived pill and no Archive button",
         %{conn: conn, user: user, column: column} do
      program = program_fixture(user)
      put_member(visible_target(user, column, %{}, complete?: true), program)
      archive!(program)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")

      assert has_element?(live, "[data-program-archived-indicator]")
      refute has_element?(live, "[data-archive-program]")
      assert has_element?(live, ~s([data-program-back-link][href="/programs/archived"]))
    end

    test "an active program's back link goes to /boards", %{conn: conn, user: user} do
      program = program_fixture(user)

      {:ok, live, _html} = live(conn, ~p"/programs/#{program}")

      refute has_element?(live, "[data-program-archived-indicator]")
      assert has_element?(live, ~s([data-program-back-link][href="/boards"]))
    end
  end

  describe "mount/3 — anonymous" do
    test "redirects to the login page", %{user: user} do
      program = program_fixture(user)
      conn = Phoenix.ConnTest.build_conn()

      assert {:error, {:redirect, %{to: "/users/log-in"}}} = live(conn, ~p"/programs/#{program}")
    end
  end
end
