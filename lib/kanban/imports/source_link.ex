defmodule Kanban.Imports.SourceLink do
  @moduledoc """
  The link from a task a signed-off rewrite created to a Jira issue it came
  from (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 17).

  A task may cover several issues and names each once: unique on
  `(task_id, external_id)`. `external_key` (the issue key, such as `PAY-88`)
  is indexed so a key finds the tasks that cover it, and `external_url`
  links to the issue, so it must be an `http` or `https` URL.
  `covered_lines` lists the source ids of the issue's lines the task covers.
  The link goes with its rewrite. `task_id` is nilified when the task is
  deleted or purged and the link stays, so the report still says the issue
  was rewritten (`Kanban.Imports.Report`).

  These links are for rewritten epics; an issue imported as it is has a
  `Kanban.Imports.TaskLink` instead. `task_id` and `rewrite_id` are set by
  the caller, never cast from params. Every value is untrusted Jira data.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.ChangesetText
  alias Kanban.Imports.Rewrite
  alias Kanban.Tasks.Task

  @type t :: %__MODULE__{}

  schema "import_source_links" do
    belongs_to :task, Task
    belongs_to :rewrite, Rewrite
    field :external_id, :string
    field :external_key, :string
    field :external_url, :string
    field :covered_lines, {:array, :string}, default: []

    timestamps(type: :utc_datetime)
  end

  @doc """
  The changeset for a link's issue id, key, URL and covered lines.
  `task_id` and `rewrite_id` must already be set on `link`. A second link
  from the same task to the same issue is refused with an error on
  `:external_id`.
  """
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(%__MODULE__{} = link, attrs) do
    link
    |> cast(attrs, [:external_id, :external_key, :external_url, :covered_lines])
    |> validate_required([:task_id, :rewrite_id, :external_id])
    |> ChangesetText.validate_storable([
      :external_id,
      :external_key,
      :external_url,
      :covered_lines
    ])
    |> validate_change(:external_url, &validate_web_url/2)
    |> unique_constraint(:external_id, name: :import_source_links_task_id_external_id_index)
    |> foreign_key_constraint(:task_id)
    |> foreign_key_constraint(:rewrite_id)
  end

  defp validate_web_url(field, url) do
    case URI.new(url) do
      {:ok, %URI{scheme: scheme, host: host}}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        []

      _invalid ->
        [{field, "must be an http or https URL"}]
    end
  end
end
