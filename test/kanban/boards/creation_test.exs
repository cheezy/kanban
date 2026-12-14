defmodule Kanban.Boards.CreationTest do
  @moduledoc """
  Tests for the non-broadcasting AI-optimized board builder in
  `Kanban.Boards.Creation` (`build_ai_optimized_silently/3` and
  `announce_silently_built_board/2`), which a Jira import runs inside its own
  transaction.
  """
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Boards
  alias Kanban.Boards.AccessSignal
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  @board_events [[:kanban, :board, :creation], [:kanban, :column, :created]]

  setup do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization)

    %{organization: organization, org_admin: org_admin, workspace: workspace}
  end

  defp build(user, workspace, attrs \\ %{name: "Imported board"}) do
    user |> Boards.build_ai_optimized_silently(workspace, attrs) |> Repo.transaction()
  end

  defp board_count, do: Repo.aggregate(Board, :count)

  describe "build_ai_optimized_silently/3" do
    test "Silent builder creates five columns", ctx do
      {:ok, normal_board} =
        Boards.create_ai_optimized_board(ctx.org_admin, %{name: "Normal board"},
          workspace: ctx.workspace
        )

      assert {:ok, %{board: board, board_user: board_user, columns: columns}} =
               build(ctx.org_admin, ctx.workspace)

      assert board.ai_optimized_board
      assert board.workspace_id == ctx.workspace.id
      assert %BoardUser{access: :owner} = board_user
      assert board_user.user_id == ctx.org_admin.id
      assert board_user.board_id == board.id

      assert Enum.map(columns, & &1.name) == Enum.map(normal_board.columns, & &1.name)
      assert Enum.map(columns, & &1.name) == ["Backlog", "Ready", "Doing", "Review", "Done"]
      assert Enum.map(columns, & &1.position) == [0, 1, 2, 3, 4]
      assert Enum.all?(columns, &(&1.wip_limit == 0 and &1.board_id == board.id))

      stored =
        from(c in Column, where: c.board_id == ^board.id, order_by: c.position)
        |> Repo.all()

      assert Enum.map(stored, & &1.id) == Enum.map(columns, & &1.id)
    end

    test "accepts the workspace's id", ctx do
      assert {:ok, %{board: board}} = build(ctx.org_admin, ctx.workspace.id)
      assert board.workspace_id == ctx.workspace.id
    end

    test "No broadcast inside the transaction", ctx do
      attach_telemetry(@board_events)
      AccessSignal.subscribe(ctx.org_admin)

      assert {:ok, %{board: _board}} =
               Repo.transact(fn ->
                 {:ok, changes} = build(ctx.org_admin, ctx.workspace)

                 refute_received {Kanban.Boards, :access_gained, _board_ids}
                 refute_received {:telemetry_event, _event, _measurements, _metadata}

                 {:ok, changes}
               end)

      # The builder announces nothing even after commit: that is the caller's
      # announce_silently_built_board/2 call.
      refute_receive {Kanban.Boards, :access_gained, _board_ids}, 50
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "refuses a workspace the user may not create boards in, with no fallback", ctx do
      outsider = user_fixture()
      before = board_count()

      assert {:error, :workspace, :workspace_refused, _changes} =
               build(outsider, ctx.workspace)

      assert board_count() == before
    end

    test "refuses a personal workspace", ctx do
      personal = personal_workspace_fixture(ctx.org_admin)

      assert {:error, :workspace, :workspace_refused, _changes} =
               build(ctx.org_admin, personal)
    end

    test "returns the board changeset and writes nothing for invalid attrs", ctx do
      before = board_count()

      assert {:error, :board, %Ecto.Changeset{valid?: false}, _changes} =
               build(ctx.org_admin, ctx.workspace, %{name: nil})

      assert board_count() == before
    end
  end

  describe "announce_silently_built_board/2" do
    test "After-commit signals board_gained", ctx do
      other_admin = user_fixture()
      organization_member_fixture(ctx.organization, other_admin, :org_admin)
      AccessSignal.subscribe(ctx.org_admin)
      AccessSignal.subscribe(other_admin)
      attach_telemetry(@board_events)

      {:ok, changes} = build(ctx.org_admin, ctx.workspace)
      board_id = changes.board.id
      user_id = ctx.org_admin.id

      assert :ok = Boards.announce_silently_built_board(changes, ctx.org_admin)

      assert_receive {Kanban.Boards, :access_gained, [^board_id]}
      assert_receive {Kanban.Boards, :access_gained, [^board_id]}

      assert_receive {:telemetry_event, [:kanban, :board, :creation], %{count: 1},
                      %{board_id: ^board_id, user_id: ^user_id}}

      column_ids =
        for _column <- changes.columns do
          assert_receive {:telemetry_event, [:kanban, :column, :created], %{count: 1},
                          %{board_id: ^board_id, column_id: column_id, actor_user_id: ^user_id}}

          column_id
        end

      assert Enum.sort(column_ids) == changes.columns |> Enum.map(& &1.id) |> Enum.sort()
    end

    test "Rollback sends no signal", ctx do
      AccessSignal.subscribe(ctx.org_admin)
      attach_telemetry(@board_events)
      before = board_count()

      assert {:error, :rolled_back} =
               AfterCommit.after_commit(fn ->
                 Repo.transact(fn ->
                   {:ok, changes} = build(ctx.org_admin, ctx.workspace)
                   :ok = Boards.announce_silently_built_board(changes, ctx.org_admin)
                   {:error, :rolled_back}
                 end)
               end)

      refute_receive {Kanban.Boards, :access_gained, _board_ids}, 50
      refute_received {:telemetry_event, _event, _measurements, _metadata}
      assert board_count() == before
    end

    test "inside a wrapped transaction, holds the signal and events until commit", ctx do
      AccessSignal.subscribe(ctx.org_admin)
      attach_telemetry(@board_events)

      assert {:ok, %{board: %Board{id: board_id}}} =
               AfterCommit.after_commit(fn ->
                 Repo.transact(fn ->
                   {:ok, changes} = build(ctx.org_admin, ctx.workspace)
                   :ok = Boards.announce_silently_built_board(changes, ctx.org_admin)

                   refute_received {Kanban.Boards, :access_gained, _board_ids}
                   refute_received {:telemetry_event, _event, _measurements, _metadata}

                   {:ok, changes}
                 end)
               end)

      assert_receive {Kanban.Boards, :access_gained, [^board_id]}
      assert_receive {:telemetry_event, [:kanban, :board, :creation], _, %{board_id: ^board_id}}
    end
  end
end
