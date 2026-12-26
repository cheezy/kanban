defmodule Kanban.Imports.Mapping do
  @moduledoc """
  The value mapping of a Jira import run: which Stride column, status, type,
  priority, complexity and labels each Jira value becomes
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 9, 10 and 11.5).

  A mapping is versioned JSON. Every table holds string keys and plain
  values, so it survives a `jsonb` round trip unchanged (`to_stored/1` and
  `new/1`). `version` is the version of this format, not a count of changes:
  that is the run's `mapping_version`.

  A run stores only what an org-admin changed on the Mapping page
  (`import_runs.mapping`), in the same tables but with only the changed
  entries (`Kanban.Imports.Mapping.Edit`).
  `Kanban.Imports.Mapping.Overlay.build/2` lays it over the defaults, which
  gives the whole mapping described here. The tables are:

    * `statuses` - a Jira status (keyed by its id, or its name when it has
      none) to `%{"name", "category", "column", "status"}`
    * `types` - a Jira issue type name to `"work"`, `"defect"` or `"goal"`
    * `priorities` - a Jira priority name to a Stride priority
    * `complexity` - the story point and time estimate thresholds
      (section 10.5), as `%{"points" => %{"medium_from", "large_from"},
      "seconds" => %{...}}`
    * `labels` - the merge key (`label_key/1`) to `%{"name", "color",
      "merged"}`, where `merged` lists the other spellings folded into the
      kept one
    * `label_rules` - which rule labels (`component:`, `release:`,
      `sprint:`, `jira-status:`, `initiative:`, `blocked`) are added
    * `stories_as_goals` - whether an issue with sub-tasks and no epic
      above it becomes a goal holding them (section 10.2), off by default

  `Kanban.Imports.Mapping.Defaults.from_items/1` builds the default mapping
  and `Kanban.Imports.Mapping.Apply.apply/2` applies one to an item.

  A mapping never targets Ready (section 10.3): `columns/0` lists the only
  columns an import may write to, and `Apply` refuses any other.

  Every key and value that came from Jira is untrusted text: it stays a
  string, and is never turned into an atom, a fetched URL or a query
  fragment.
  """

  use Ecto.Schema

  import Ecto.Changeset

  @version 1

  # Ready is deliberately absent (section 10.3).
  @columns ["Backlog", "Doing", "Review", "Done"]

  @types ["work", "defect", "goal"]

  @priorities ["low", "medium", "high", "critical"]

  @label_max_length 40

  @default_complexity %{
    "points" => %{"medium_from" => 3, "large_from" => 8},
    "seconds" => %{"medium_from" => 14_400, "large_from" => 57_600}
  }

  @default_label_rules %{
    "component" => true,
    "release" => true,
    "sprint" => true,
    "jira-status" => true,
    "initiative" => true,
    "blocked" => true
  }

  @fields [
    :version,
    :statuses,
    :types,
    :priorities,
    :complexity,
    :labels,
    :label_rules,
    :stories_as_goals
  ]

  @type t :: %__MODULE__{
          version: pos_integer(),
          statuses: %{String.t() => %{String.t() => String.t() | nil}},
          types: %{String.t() => String.t()},
          priorities: %{String.t() => String.t()},
          complexity: %{String.t() => %{String.t() => number()}},
          labels: %{String.t() => %{String.t() => term()}},
          label_rules: %{String.t() => boolean()},
          stories_as_goals: boolean()
        }

  @primary_key false
  embedded_schema do
    field :version, :integer, default: @version
    field :statuses, :map, default: %{}
    field :types, :map, default: %{}
    field :priorities, :map, default: %{}
    field :complexity, :map, default: @default_complexity
    field :labels, :map, default: %{}
    field :label_rules, :map, default: @default_label_rules
    field :stories_as_goals, :boolean, default: false
  end

  @doc "The mapping format version this module writes and reads."
  @spec version() :: pos_integer()
  def version, do: @version

  @doc """
  The only columns a mapping may target, in board order. Ready is never one
  of them.

      iex> Kanban.Imports.Mapping.columns()
      ["Backlog", "Doing", "Review", "Done"]
  """
  @spec columns() :: [String.t()]
  def columns, do: @columns

  @doc "The Stride types a Jira issue type can become, `goal` within the two levels only."
  @spec types() :: [String.t()]
  def types, do: @types

  @doc "The Stride priorities a Jira priority can become, lowest first."
  @spec priorities() :: [String.t()]
  def priorities, do: @priorities

  @doc "The longest label name Stride keeps, in codepoints."
  @spec label_max_length() :: pos_integer()
  def label_max_length, do: @label_max_length

  @doc "The default complexity thresholds of section 10.5 (a day is 8 hours)."
  @spec default_complexity() :: %{String.t() => %{String.t() => number()}}
  def default_complexity, do: @default_complexity

  @doc "The default rule labels, all switched on (section 10.6)."
  @spec default_label_rules() :: %{String.t() => boolean()}
  def default_label_rules, do: @default_label_rules

  @doc """
  The changeset of a stored mapping. Every table must be present and the
  version must be one this module reads. What an org-admin may put in the
  tables is checked by `Kanban.Imports.Mapping.Validation`.
  """
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs) when is_map(attrs) do
    %__MODULE__{}
    |> cast(attrs, @fields)
    |> validate_required(@fields)
    |> validate_inclusion(:version, [@version])
  end

  @doc """
  Validates a stored mapping (string or atom keys) into a struct, or returns
  `{:error, changeset}`.
  """
  @spec new(map()) :: {:ok, t()} | {:error, Ecto.Changeset.t()}
  def new(attrs) when is_map(attrs), do: apply_action(changeset(attrs), :validate)

  @doc """
  The mapping as a string-keyed map, the shape a `jsonb` column stores and
  `new/1` reads back.
  """
  @spec to_stored(t()) :: %{String.t() => term()}
  def to_stored(%__MODULE__{} = mapping) do
    mapping
    |> Map.take(@fields)
    |> Map.new(fn {key, value} -> {Atom.to_string(key), value} end)
  end

  @doc """
  The key labels are merged on (section 10.6): the name trimmed, shortened
  (`shorten_label/1`) and lowercased, which is how Stride keeps label names
  unique on a board. PostgreSQL lowers a dotted capital İ to a plain `i`, where
  Elixir leaves a combining dot, so that dot is dropped.

      iex> Kanban.Imports.Mapping.label_key("  Backend ")
      "backend"
      iex> Kanban.Imports.Mapping.label_key("İstanbul")
      "istanbul"
  """
  @spec label_key(String.t()) :: String.t()
  def label_key(name) when is_binary(name) do
    name
    |> String.trim()
    |> shorten_label()
    |> String.downcase()
    |> String.replace("i\u0307", "i")
  end

  @doc """
  A label name cut to Stride's 40-character limit, counted in codepoints as
  the `labels.name` column counts them, with any space left at the cut
  trimmed.
  """
  @spec shorten_label(String.t()) :: String.t()
  def shorten_label(name) when is_binary(name) do
    name
    |> String.codepoints()
    |> Enum.take(@label_max_length)
    |> Enum.join()
    |> String.trim_trailing()
  end
end
