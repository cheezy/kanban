defmodule Kanban.Workspaces.Export.WorkspaceExport do
  @moduledoc """
  One requested export of an Organization workspace (W2222).

  `status` moves `"pending"` -> `"running"` -> `"succeeded"` or `"failed"`,
  and a succeeded export becomes `"expired"` once
  `Kanban.Workspaces.Export.CleanupWorker` deletes its file. `file_path` is
  written only by the export worker, under the configured export directory,
  and is never taken from a request. `error` holds one of `error_codes/0`,
  never a message or a path.

  The database allows at most one pending or running export per workspace
  and hold (`workspace_exports_one_active_index`): an ordinary export and
  each legal hold's export of the same workspace have their own slot (W2883,
  D19). A hold's export carries `legal_hold_id` and `board_ids` (the boards
  it is limited to; empty means every board of the workspace); an ordinary
  export leaves both, and `signed_key_id`, empty. `signed_key_id` is the id
  of the key that signed a hold's archive (W2884), recorded when it
  succeeds, and stays empty for one built unsigned: the hold's page reads it,
  never the current signing config.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @statuses ~w(pending running succeeded failed expired)
  @error_codes ~w(storage_unavailable workspace_unavailable export_failed timed_out signing_key_changed)

  @type t :: %__MODULE__{}

  schema "workspace_exports" do
    field :status, :string, default: "pending"
    field :file_path, :string
    field :byte_size, :integer
    field :expires_at, :utc_datetime
    field :completed_at, :utc_datetime
    field :error, :string
    field :board_ids, {:array, :integer}
    field :signed_key_id, :string

    belongs_to :workspace, Kanban.Workspaces.Workspace
    belongs_to :legal_hold, Kanban.LegalHolds.LegalHold
    belongs_to :requested_by, Kanban.Accounts.User

    timestamps(type: :utc_datetime)
  end

  @doc "Every status an export can have."
  @spec statuses() :: [String.t()]
  def statuses, do: @statuses

  @doc "Every error code a failed export can carry."
  @spec error_codes() :: [String.t()]
  def error_codes, do: @error_codes

  @doc """
  A pending export of the workspace with `workspace_id`, requested by the user
  with `requested_by_id`. Nothing is cast. A second pending or running export
  of the same workspace comes back as an error on `:workspace_id`.
  """
  @spec create_changeset(integer(), integer()) :: Ecto.Changeset.t()
  def create_changeset(workspace_id, requested_by_id) do
    %__MODULE__{}
    |> change(workspace_id: workspace_id, requested_by_id: requested_by_id, status: "pending")
    |> validate_required([:workspace_id])
    |> active_constraints()
  end

  @doc """
  A pending export of the workspace with `workspace_id` for the legal hold
  with `legal_hold_id`, limited to `board_ids` (`[]` for every board of the
  workspace). Nothing is cast. A second pending or running export of the same
  workspace for the same hold comes back as an error on `:workspace_id`; an
  ordinary export or another hold's export of the workspace does not block it.
  """
  @spec hold_changeset(integer(), integer(), integer(), [integer()]) :: Ecto.Changeset.t()
  def hold_changeset(workspace_id, requested_by_id, legal_hold_id, board_ids)
      when is_integer(legal_hold_id) and is_list(board_ids) do
    %__MODULE__{}
    |> change(
      workspace_id: workspace_id,
      requested_by_id: requested_by_id,
      legal_hold_id: legal_hold_id,
      board_ids: board_ids,
      status: "pending"
    )
    |> validate_required([:workspace_id, :legal_hold_id])
    |> active_constraints()
  end

  defp active_constraints(changeset) do
    changeset
    |> foreign_key_constraint(:workspace_id)
    |> foreign_key_constraint(:requested_by_id)
    |> unique_constraint(:workspace_id,
      name: :workspace_exports_one_active_index,
      message: "an export is already in progress"
    )
    |> check_constraint(:status, name: :workspace_exports_status_check)
  end

  @doc """
  Moves an export to a new state. Only the worker-written fields are cast, and
  `error` must be one of `error_codes/0`.
  """
  @spec transition_changeset(t(), map()) :: Ecto.Changeset.t()
  def transition_changeset(%__MODULE__{} = export, attrs) do
    export
    |> cast(attrs, [
      :status,
      :file_path,
      :byte_size,
      :expires_at,
      :completed_at,
      :error,
      :signed_key_id
    ])
    |> validate_required([:status])
    |> validate_inclusion(:status, @statuses)
    |> validate_inclusion(:error, @error_codes)
    |> validate_number(:byte_size, greater_than_or_equal_to: 0)
    |> check_constraint(:status, name: :workspace_exports_status_check)
  end
end
