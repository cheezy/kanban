defmodule Kanban.Boards.Creation do
  @moduledoc """
  Board creation: the board row, its owner `board_users` row and the caller's
  personal workspace, written in one transaction, plus the default columns of
  an AI-optimized board.

  Exposed through the `Kanban.Boards` facade via `defdelegate` — call these as
  `Boards.create_board/2` and `Boards.create_ai_optimized_board/2` rather than
  reaching into this module directly.

  The workspace is chosen server-side; `Board` changesets never cast
  `workspace_id`. A caller may name a `:workspace` option (the current
  workspace from their scope): the board goes there only when that workspace,
  re-read from the database inside the transaction, is an unarchived org
  workspace the caller is an org-admin or a member of
  (`Kanban.Workspaces.Policy.can_create_board_in?/2`). Otherwise, and without
  the option, it goes into the caller's personal workspace. Each successful
  creation emits `[:kanban, :board, :creation]`. Each one, AI-optimized boards
  included, then signals the new board to its owner and, in an org workspace,
  to the Organization's org-admins (`Kanban.Boards.AccessSignal.board_gained/1`,
  D466), so their open app channels subscribe to it.

  A Jira import writes a whole board in one transaction of its own, so it
  cannot use `create_ai_optimized_board/3`, which commits its own transaction
  and then broadcasts and emits telemetry as it creates each column. It builds
  the board with `build_ai_optimized_silently/3` instead: the same board and
  the same five columns, as one `Ecto.Multi` the import runs inside its own
  transaction, with no broadcast and no telemetry, and a refusal rather than a
  personal-workspace fallback when the destination workspace is refused. Once
  that transaction has committed, the import calls
  `announce_silently_built_board/2` for the signal and the telemetry.

  Split out of `Kanban.Boards` per the module design guidance in `AGENTS.md`.
  """

  import Ecto.Query, warn: false

  alias Kanban.Repo
  alias Kanban.Telemetry.AfterCommit

  alias Kanban.Accounts.User
  alias Kanban.Boards.AccessSignal
  alias Kanban.Boards.Board
  alias Kanban.Boards.BoardUser
  alias Kanban.Columns.Column
  alias Kanban.Columns.ColumnTelemetry
  alias Kanban.Workspaces
  alias Kanban.Workspaces.Policy
  alias Kanban.Workspaces.Workspace

  # The fixed columns of an AI-optimized board, in position order. Both
  # builders use this list, so the column set lives in one place. The guide
  # check in test/kanban_web/live/resources_live/how_to_data_test.exs reads
  # the `name: "..."` entries here, so keep them literal.
  @ai_optimized_columns [
    %{name: "Backlog", wip_limit: 0},
    %{name: "Ready", wip_limit: 0},
    %{name: "Doing", wip_limit: 0},
    %{name: "Review", wip_limit: 0},
    %{name: "Done", wip_limit: 0}
  ]

  @doc """
  Creates a board for the given user with owner access.

  The board goes into the workspace named by the `:workspace` option when the
  caller may create boards there (see the moduledoc), else into the caller's
  personal workspace, created first when they have none yet. The workspace is
  always chosen here, never read from `attrs`.

  ## Examples

      iex> create_board(user, %{name: "My Board"})
      {:ok, %Board{}}

      iex> create_board(user, %{name: nil})
      {:error, %Ecto.Changeset{}}

  """
  def create_board(user, attrs \\ %{}, opts \\ []) do
    case run_create_board_transaction(user, Board.changeset(%Board{}, attrs), opts) do
      {:ok, board} ->
        Kanban.Telemetry.emit([:kanban, :board, :creation], %{count: 1}, %{
          board_id: board.id,
          user_id: user.id
        })

        {:ok, board}

      error ->
        error
    end
  end

  # The workspace is set server-side; Board changesets never cast
  # `workspace_id`.
  defp run_create_board_transaction(user, board_changeset, opts) do
    Ecto.Multi.new()
    |> Ecto.Multi.run(:workspace, fn _repo, _changes ->
      target_workspace(user, Keyword.get(opts, :workspace))
    end)
    |> Ecto.Multi.insert(:board, fn %{workspace: workspace} ->
      Ecto.Changeset.change(board_changeset, workspace_id: workspace.id)
    end)
    |> Ecto.Multi.insert(:board_user, fn %{board: board} ->
      owner_board_user_changeset(board, user)
    end)
    |> Repo.transaction()
    |> handle_board_transaction_result()
  end

  # The requested workspace is re-read under a share lock, so an archive that
  # takes the row's update lock and then checks for boards cannot miss a board
  # created at the same moment. Anything the caller may not create in falls
  # back to their personal workspace.
  defp target_workspace(user, %Workspace{id: id}), do: target_workspace(user, id)

  defp target_workspace(user, id) when is_integer(id) do
    workspace = lock_org_workspace(id)

    if Policy.can_create_board_in?(user, workspace),
      do: {:ok, workspace},
      else: Workspaces.ensure_personal_workspace(user)
  end

  defp target_workspace(user, _none), do: Workspaces.ensure_personal_workspace(user)

  defp lock_org_workspace(id) do
    from(w in Workspace,
      where: w.id == ^id and w.personal == false and is_nil(w.archived_at),
      lock: "FOR SHARE"
    )
    |> Repo.one()
  end

  defp owner_board_user_changeset(board, user) do
    BoardUser.changeset(%BoardUser{}, %{
      board_id: board.id,
      user_id: user.id,
      access: :owner
    })
  end

  # After commit, for both create functions.
  defp handle_board_transaction_result({:ok, %{board: board}}) do
    AccessSignal.board_gained(board.id)
    {:ok, board}
  end

  defp handle_board_transaction_result({:error, _step, changeset, _}), do: {:error, changeset}

  @doc """
  Creates an AI-optimized board with default columns: Backlog, Ready, Doing, Review, and Done.
  Sets ai_optimized_board to true. The board's workspace is chosen exactly as in
  `create_board/3`.

  ## Examples

      iex> create_ai_optimized_board(user, %{name: "AI Board"})
      {:ok, %Board{}}

  """
  def create_ai_optimized_board(user, attrs \\ %{}, opts \\ []) do
    case run_create_board_transaction(user, ai_optimized_board_changeset(attrs), opts) do
      {:ok, board} -> setup_ai_board_columns(board, user)
      error -> error
    end
  end

  defp ai_optimized_board_changeset(attrs) do
    %Board{}
    |> Board.changeset(attrs)
    |> Ecto.Changeset.change(ai_optimized_board: true)
  end

  defp setup_ai_board_columns(board, user) do
    alias Kanban.Columns

    Enum.each(@ai_optimized_columns, fn column_attrs ->
      Columns.create_column(board, column_attrs, user)
    end)

    emit_board_created(board, user)

    board =
      Repo.preload(board, [columns: from(c in Kanban.Columns.Column, order_by: c.position)],
        force: true
      )

    {:ok, board}
  end

  @doc """
  Builds an AI-optimized board, its owner's `board_users` row and its five
  columns (Backlog, Ready, Doing, Review, Done, as `create_ai_optimized_board/3`
  makes them) as one `Ecto.Multi`, for the caller to run inside its own
  transaction. Nothing is broadcast and no telemetry is emitted, so a board
  that later rolls back was never announced.

  The board goes into `workspace` (a `%Workspace{}` or its id) only when that
  workspace, re-read under a share lock, is an unarchived org workspace `user`
  may create boards in (`Kanban.Workspaces.Policy.can_create_board_in?/2`).
  Otherwise the `:workspace` step fails with `:workspace_refused`; there is no
  fallback to the personal workspace.

  The steps are `:workspace`, `:board`, `:board_user` and `:columns` (the
  columns in position order). Once the caller's transaction has committed,
  pass its changes to `announce_silently_built_board/2`; on a rollback, call
  nothing.

  ## Examples

      iex> user |> build_ai_optimized_silently(workspace, %{name: "Imported"}) |> Repo.transaction()
      {:ok, %{board: %Board{}, board_user: %BoardUser{}, columns: [%Column{}, ...]}}

  """
  @spec build_ai_optimized_silently(User.t(), Workspace.t() | integer(), map()) ::
          Ecto.Multi.t()
  def build_ai_optimized_silently(user, workspace, attrs) do
    Ecto.Multi.new()
    |> Ecto.Multi.run(:workspace, fn _repo, _changes -> creatable_workspace(user, workspace) end)
    |> Ecto.Multi.insert(:board, fn %{workspace: workspace} ->
      attrs
      |> ai_optimized_board_changeset()
      |> Ecto.Changeset.change(workspace_id: workspace.id)
    end)
    |> Ecto.Multi.insert(:board_user, fn %{board: board} ->
      owner_board_user_changeset(board, user)
    end)
    |> Ecto.Multi.run(:columns, fn repo, %{board: board} ->
      insert_ai_optimized_columns(repo, board)
    end)
  end

  @doc """
  Announces a board `build_ai_optimized_silently/3` built, once the caller's
  transaction has committed: signals it to its owner and the Organization's
  org-admins (`Kanban.Boards.AccessSignal.board_gained/1`), so their open app
  channels subscribe to it, and emits `[:kanban, :board, :creation]` and one
  `[:kanban, :column, :created]` per column, with `user` as the actor. Sends
  no other broadcast. Returns `:ok`.

  Called inside a transaction wrapped in
  `Kanban.Telemetry.AfterCommit.after_commit/1`, the whole announcement, the
  signal and every event, is held until that transaction commits and dropped
  if it rolls back.
  """
  @spec announce_silently_built_board(%{board: Board.t(), columns: [Column.t()]}, User.t()) ::
          :ok
  def announce_silently_built_board(%{board: %Board{} = board, columns: columns}, user) do
    AccessSignal.board_gained(board.id)

    AfterCommit.defer(fn ->
      emit_board_created(board, user)
      Enum.each(columns, &ColumnTelemetry.created({:ok, &1}, user))
    end)
  end

  defp creatable_workspace(user, %Workspace{id: id}), do: creatable_workspace(user, id)

  defp creatable_workspace(user, id) when is_integer(id) do
    workspace = lock_org_workspace(id)

    if Policy.can_create_board_in?(user, workspace),
      do: {:ok, workspace},
      else: {:error, :workspace_refused}
  end

  defp creatable_workspace(_user, _none), do: {:error, :workspace_refused}

  # Inserted straight through the changeset, not `Kanban.Columns.create_column/3`,
  # which broadcasts and emits telemetry for each column as it goes.
  defp insert_ai_optimized_columns(repo, board) do
    @ai_optimized_columns
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, &insert_ai_optimized_column(repo, board, &1, &2))
  end

  defp insert_ai_optimized_column(repo, board, {column_attrs, position}, {:ok, columns}) do
    changeset =
      Column.changeset(%Column{board_id: board.id}, Map.put(column_attrs, :position, position))

    case repo.insert(changeset) do
      {:ok, column} -> {:cont, {:ok, columns ++ [column]}}
      {:error, changeset} -> {:halt, {:error, changeset}}
    end
  end

  defp emit_board_created(board, user) do
    Kanban.Telemetry.emit([:kanban, :board, :creation], %{count: 1}, %{
      board_id: board.id,
      user_id: user.id
    })
  end
end
