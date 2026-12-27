defmodule Kanban.Imports.RunBoardTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.RunBoard

  setup do
    workspace = org_workspace_fixture(organization_fixture())
    run = run_fixture(workspace)
    board = board_fixture(user_fixture())

    %{run: run, board: board}
  end

  defp insert_run_board(run, board, attrs) do
    %RunBoard{run_id: run.id, board_id: board.id}
    |> RunBoard.changeset(attrs)
    |> Repo.insert()
  end

  describe "statuses/0" do
    test "lists the statuses the CHECK constraint allows" do
      assert RunBoard.statuses() == [:written, :failed]
    end
  end

  describe "changeset/2" do
    test "inserts a written board for a run's container", %{run: run, board: board} do
      assert {:ok, %RunBoard{} = run_board} =
               insert_run_board(run, board, %{container_key: "ACME", status: :written})

      assert run_board.run_id == run.id
      assert run_board.board_id == board.id
      assert run_board.status == :written
      assert run_board.error == nil
    end

    test "leaves out the unassigned issues, which only the writer sets", %{run: run, board: board} do
      attrs = %{container_key: "ACME", status: :written, unassigned_ids: ["10001"]}
      assert {:ok, %RunBoard{unassigned_ids: nil}} = insert_run_board(run, board, attrs)
    end

    test "records a failed board with its error code", %{run: run, board: board} do
      assert {:ok, run_board} =
               insert_run_board(run, board, %{
                 container_key: "all",
                 status: "failed",
                 error: "write_failed"
               })

      assert run_board.status == :failed
      assert run_board.error == "write_failed"
    end

    test "requires the container, the status, the run and the board" do
      changeset = RunBoard.changeset(%RunBoard{}, %{})

      assert %{
               container_key: ["can't be blank"],
               status: ["can't be blank"],
               run_id: ["can't be blank"],
               board_id: ["can't be blank"]
             } = errors_on(changeset)
    end

    test "refuses a status outside written and failed", %{run: run, board: board} do
      changeset =
        RunBoard.changeset(%RunBoard{run_id: run.id, board_id: board.id}, %{
          container_key: "ACME",
          status: "importing"
        })

      assert %{status: ["is invalid"]} = errors_on(changeset)
    end

    test "refuses a container key holding a NUL byte", %{run: run, board: board} do
      changeset =
        RunBoard.changeset(%RunBoard{run_id: run.id, board_id: board.id}, %{
          container_key: "AC\0ME",
          status: :written
        })

      assert %{container_key: [_message]} = errors_on(changeset)
    end
  end

  describe "the (run_id, container_key) unique index" do
    test "a second run_board for the same container is refused", %{run: run, board: board} do
      assert {:ok, _first} =
               insert_run_board(run, board, %{container_key: "ACME", status: :written})

      other_board = board_fixture(user_fixture())

      assert {:error, changeset} =
               insert_run_board(run, other_board, %{container_key: "ACME", status: :written})

      assert %{container_key: ["has already been taken"]} = errors_on(changeset)
      assert Repo.aggregate(RunBoard, :count) == 1
    end

    test "the same container in another run is allowed", %{run: run, board: board} do
      other_run = run_fixture(org_workspace_fixture(organization_fixture()))

      assert {:ok, _} = insert_run_board(run, board, %{container_key: "ACME", status: :written})

      assert {:ok, _} =
               insert_run_board(other_run, board, %{container_key: "ACME", status: :written})
    end

    test "the database refuses a status the changeset never sends", %{run: run, board: board} do
      assert_raise Postgrex.Error, ~r/import_run_boards_status_check/, fn ->
        Repo.query!(
          """
          INSERT INTO import_run_boards (run_id, container_key, board_id, status, inserted_at, updated_at)
          VALUES ($1, 'ACME', $2, 'importing', now(), now())
          """,
          [run.id, board.id]
        )
      end
    end
  end

  describe "deletion" do
    test "the row goes with its run", %{run: run, board: board} do
      {:ok, run_board} = insert_run_board(run, board, %{container_key: "ACME", status: :written})

      Repo.delete!(run)

      refute Repo.get(RunBoard, run_board.id)
    end

    test "the row goes with its board", %{run: run, board: board} do
      {:ok, run_board} = insert_run_board(run, board, %{container_key: "ACME", status: :written})

      Repo.delete!(board)

      refute Repo.get(RunBoard, run_board.id)
    end
  end
end
