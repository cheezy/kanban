defmodule Kanban.Imports.TaskLink do
  @moduledoc """
  The permanent link from an imported Jira issue to the Stride task it became
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 12, 16.4 and 17).

  Unique on `(board_id, source, source_site, external_id)`, so a re-sync
  finds the link and a second run into the same board cannot duplicate an
  issue; the same issue on another board is a separate link. One task has at
  most one link.

  `task_id` is nilified when the task is deleted in Stride and the link
  stays, so the issue is never created again. `deleted_in_stride_at` is meant
  to record when: section 17 sets it with a trigger when `task_id` is
  nilified, added by the task that needs it, so nothing sets it yet. `run_id`
  is nilified with its run.

  `unmapped` holds the issue's data that has no Stride field (section 12) and
  `snapshot` the issue as it was imported. Both are untrusted Jira data.
  Section 12 removes Jira email addresses and account ids before either is
  stored, keeping a person's display name only: the writer strips them, and
  `changeset/2` refuses a map that still holds an `accountId` or
  `emailAddress` key (or `account_id` / `email_address`) at any depth.
  `task_id`, `board_id` and `run_id` are set by the caller, never cast from
  params.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Boards.Board
  alias Kanban.ChangesetText
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Run
  alias Kanban.Tasks.Task

  @type t :: %__MODULE__{}

  # The keys Jira (and a normalised item) uses for a person's account id and
  # email address.
  @personal_keys ~w(accountId emailAddress account_id email_address)

  schema "import_task_links" do
    belongs_to :task, Task
    belongs_to :board, Board
    belongs_to :run, Run
    field :source, Ecto.Enum, values: Connection.sources()
    field :source_site, :string
    field :external_id, :string
    field :key, :string
    field :unmapped, :map, default: %{}
    field :snapshot, :map, default: %{}
    field :deleted_in_stride_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changeset for a link's issue identity, key, unmapped data and snapshot.

  `board_id` must already be set on `link`. A second link for the same issue
  on the same board is refused with an error on `:external_id`, and a second
  link for the same task with an error on `:task_id`. An `unmapped` or
  `snapshot` map that still holds a Jira account id or email address key is
  refused (section 12).
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = link, attrs) do
    link
    |> cast(attrs, [
      :source,
      :source_site,
      :external_id,
      :key,
      :unmapped,
      :snapshot,
      :deleted_in_stride_at
    ])
    |> validate_required([:board_id, :source, :source_site, :external_id, :unmapped, :snapshot])
    |> ChangesetText.validate_storable([:source_site, :external_id, :key])
    |> validate_no_personal_ids(:unmapped)
    |> validate_no_personal_ids(:snapshot)
    |> unique_constraint(:external_id,
      name: :import_task_links_board_id_source_source_site_external_id_index
    )
    |> unique_constraint(:task_id)
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:board_id)
    |> foreign_key_constraint(:run_id)
  end

  @doc """
  Removes every Jira account id and email address key (`accountId`,
  `emailAddress`, `account_id`, `email_address`, as a string or an atom) from
  `value` at any depth, so the result passes `changeset/2` (section 12).
  Lists are walked, structs and other values are kept as they are.
  """
  @spec strip_personal_ids(term()) :: term()
  def strip_personal_ids(%_{} = struct), do: struct

  def strip_personal_ids(map) when is_map(map) do
    for {key, value} <- map, not personal_key?(key), into: %{} do
      {key, strip_personal_ids(value)}
    end
  end

  def strip_personal_ids(list) when is_list(list), do: Enum.map(list, &strip_personal_ids/1)
  def strip_personal_ids(value), do: value

  defp validate_no_personal_ids(changeset, field) do
    validate_change(changeset, field, fn ^field, value ->
      if holds_personal_id?(value),
        do: [{field, "must not hold Jira email addresses or account ids"}],
        else: []
    end)
  end

  defp holds_personal_id?(%_{}), do: false

  defp holds_personal_id?(map) when is_map(map) do
    Enum.any?(map, fn {key, value} -> personal_key?(key) or holds_personal_id?(value) end)
  end

  defp holds_personal_id?(list) when is_list(list), do: Enum.any?(list, &holds_personal_id?/1)
  defp holds_personal_id?(_value), do: false

  defp personal_key?(key) when is_atom(key), do: personal_key?(Atom.to_string(key))
  defp personal_key?(key) when is_binary(key), do: key in @personal_keys
  defp personal_key?(_key), do: false
end
