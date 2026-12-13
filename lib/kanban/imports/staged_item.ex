defmodule Kanban.Imports.StagedItem do
  @moduledoc """
  One fetched Jira issue held in staging for a run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.3 and 17).

  Rows are written a page at a time by `Kanban.Imports.Staging.upsert_page/2`,
  never through a changeset, and are unique on `(run_id, external_id)`.
  `data` is the normalised issue; it is untrusted Jira text. `byte_size` is
  the length of `data` encoded as JSON, set on every upsert so a retried page
  is never counted twice against the run's staging limit.
  """

  use Ecto.Schema

  alias Kanban.Imports.Run

  @type t :: %__MODULE__{}

  schema "import_staged_items" do
    belongs_to :run, Run
    field :external_id, :string
    field :key, :string
    field :issue_type, :string
    field :status_category, :string
    field :epic_key, :string
    field :parent_key, :string
    field :data, :map, default: %{}
    field :byte_size, :integer, default: 0

    timestamps(type: :utc_datetime)
  end
end
