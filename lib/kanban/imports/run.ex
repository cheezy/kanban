defmodule Kanban.Imports.Run do
  @moduledoc """
  A Jira import run and its state machine
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 16.3).

  `status` holds the MVP states of section 4: `draft`, `fetching`, `fetched`,
  `importing`, `imported`, `failed`, `cancelled` and `undone`. The Phase 3
  states (`resyncing`, `finished`) are added with re-sync and Finish
  migration. A run moves only along an edge of `transitions/0`, and only by a
  compare-and-set update on the status it was expected to be in
  (`Kanban.Imports.Queries.transition_run/2`), so of two requests that move
  the same run, exactly one wins and the other gets `{:error, :stale}`.

  The edges follow the section 4 table. Its diagram also draws `fetched` to
  `failed`, which no event in the table causes, so that edge is not here.
  `failed`, `cancelled` and `undone` are final.

  Each edge names the `Kanban.Imports.Policy` action it is checked as, so a
  refusal's audit row says which step was refused.

  `page_token` and `progress` are the fetch's resume point and progress bar,
  written with each staged page (`Kanban.Imports.Staging.upsert_page/3`);
  `error` is the fixed code a failed run ended with (`Kanban.Imports.Fetch`),
  never text from Jira; `imported_at` is when it reached `imported`.

  `mapping` holds what an org-admin changed on the Mapping page, nil until
  the first change, and `mapping_version` counts those changes; only
  `Kanban.Imports.MappingChoice` writes them.

  The run stores no credential, only `connection_id`. `workspace_id` and
  `created_by_id` are set by the caller, never cast from params, and
  `created_by_id` is recorded only and grants nothing (`Kanban.Imports.Policy`).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Accounts.User
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Policy
  alias Kanban.Workspaces.Workspace

  @type status ::
          :draft
          | :fetching
          | :fetched
          | :importing
          | :imported
          | :failed
          | :cancelled
          | :undone

  @type t :: %__MODULE__{}

  @statuses [:draft, :fetching, :fetched, :importing, :imported, :failed, :cancelled, :undone]

  # {from, to} => the Policy action the move is authorized as.
  @edges %{
    {:draft, :fetching} => :fetch,
    {:draft, :cancelled} => :start_run,
    {:fetching, :fetched} => :fetch,
    {:fetching, :failed} => :fetch,
    {:fetching, :cancelled} => :fetch,
    {:fetched, :importing} => :import,
    {:fetched, :cancelled} => :fetch,
    {:importing, :imported} => :import,
    {:importing, :failed} => :import,
    {:importing, :cancelled} => :import,
    {:imported, :importing} => :import,
    {:imported, :undone} => :undo
  }

  # Moves that settle a run rather than advance it.
  @settling [:failed, :cancelled]

  schema "import_runs" do
    belongs_to :workspace, Workspace
    belongs_to :connection, Connection
    field :status, Ecto.Enum, values: @statuses, default: :draft
    field :scope, :map, default: %{}
    field :options, :map, default: %{}
    field :mapping, :map
    field :mapping_version, :integer, default: 0
    field :progress, :map, default: %{}
    field :page_token, :string
    field :last_fetched_at, :utc_datetime
    field :error, :string
    field :imported_at, :utc_datetime
    belongs_to :created_by, User

    timestamps(type: :utc_datetime)
  end

  @doc "Every status a run can have."
  @spec statuses() :: [status()]
  def statuses, do: @statuses

  @doc """
  The allowed moves as `{from, to, action}`, `action` being the
  `Kanban.Imports.Policy` action each is authorized as.
  """
  @spec transitions() :: [{status(), status(), Policy.action()}]
  def transitions do
    @edges
    |> Enum.map(fn {{from, to}, action} -> {from, to, action} end)
    |> Enum.sort()
  end

  @doc """
  The Policy action a move from `from` to `to` is authorized as, or `:error`
  when the move is not in the table.
  """
  @spec edge(status(), status()) :: {:ok, Policy.action()} | :error
  def edge(from, to), do: Map.fetch(@edges, {from, to})

  @doc "Whether a run may move from `from` to `to`."
  @spec allowed?(status(), status()) :: boolean()
  def allowed?(from, to), do: Map.has_key?(@edges, {from, to})

  @doc """
  Whether moving to `to` settles a run (`failed`, `cancelled`) rather than
  advancing it. A run into an archived workspace may still settle, so it
  never stays `fetching` or `importing` for good.
  """
  @spec settling?(status()) :: boolean()
  def settling?(to), do: to in @settling

  @doc """
  The changeset for a new run: the chosen connection and the run's scope and
  options. `status` starts at `draft`; `workspace_id` and `created_by_id` are
  set on the struct by the caller.

  The two opt-ins for restricted issues are dropped from both: they are made
  only through `Kanban.Imports.RestrictedOptIn`, which confirms and audits them.
  """
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(%__MODULE__{} = run, attrs) do
    run
    |> cast(attrs, [:connection_id, :scope, :options])
    |> update_change(:scope, &without(&1, "restricted"))
    |> update_change(:options, &without(&1, "restricted_rewrite"))
    |> validate_required([:connection_id, :scope, :options])
    |> foreign_key_constraint(:connection_id)
  end

  # A map key may still be an atom here; it is stored as a string.
  defp without(%{} = map, key),
    do: Map.reject(map, fn {name, _value} -> to_string(name) == key end)

  defp without(other, _key), do: other
end
