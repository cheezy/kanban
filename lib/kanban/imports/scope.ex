defmodule Kanban.Imports.Scope do
  @moduledoc """
  What a Jira import run fetches: the chosen projects, the epics chosen
  inside them, and how much of their done work
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18).

  A run stores its scope in `Kanban.Imports.Run`'s `scope` map with string
  keys, as jsonb returns it: `%{"projects" => ["STRA"], "epics" => ["STRB-3"],
  "closed_work" => "recent"}`. `new/1` validates a selection into that map,
  and `to_jql/1` turns it into the one JQL query the fetch sends.

  A chosen project with no chosen epic brings all of its work. A project
  with chosen epics brings only those epics and the issues directly under
  them, so choosing an epic narrows its project. Whatever is chosen, the
  query leaves out issues with a security level set (restricted issues, which
  the MVP always skips).

  `closed_work` says which work in the Done status category comes too:

    * `"none"` - none of it;
    * `"recent"` (the default) - what was resolved in the last 90 days. An
      issue with no resolution date, which a custom workflow can leave,
      counts from when it moved into the Done category;
    * `"all"` - all of it.

  A scope saved before this choice existed has no `closed_work` and still
  reads as `"none"`, which is what its importer was shown.

  The window of `"recent"` is an absolute date once the fetch starts:
  `freeze/2` puts it in the stored scope as `closed_since`, so every page and
  every resumed job sends the same query.

  Keys reach the JQL only after they match the Jira project-key or issue-key
  pattern (`Kanban.Imports.Sources.JiraCloud.project_key?/1` and
  `issue_key?/1`), and every key is quoted, so no key can change the query.
  The date is always formatted from a `Date`, never copied from stored text.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Imports.Sources.JiraCloud

  @typedoc "A validated scope, as a run stores it."
  @type stored :: %{String.t() => [String.t()] | String.t()}

  @closed_work ~w(none recent all)
  @default_closed_work "recent"

  # The window of "recent", in days (the design's decision 9).
  @recent_days 90

  @primary_key false
  embedded_schema do
    field :projects, {:array, :string}, default: []
    field :epics, {:array, :string}, default: []
    field :closed_work, :string, default: @default_closed_work
  end

  @doc """
  The changeset of a selection: `projects` (project keys) and `epics` (issue
  keys), deduplicated and sorted, and `closed_work`, `"recent"` when not
  given. At least one project must be chosen, every key must match its Jira
  pattern, every epic must belong to a chosen project, and `closed_work` must
  be one of `closed_work_choices/0`.
  """
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs) when is_map(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:projects, :epics])
    # A blank choice is refused like any other unknown one, not read as the
    # default.
    |> cast(attrs, [:closed_work], empty_values: [])
    |> update_change(:projects, &sort_projects/1)
    |> update_change(:epics, &sort_epics/1)
    |> validate_projects()
    |> validate_epics()
    |> validate_required([:closed_work])
    |> validate_inclusion(:closed_work, @closed_work)
  end

  @doc "The choices of `closed_work`, in the order the Scope page shows them."
  @spec closed_work_choices() :: [String.t()]
  def closed_work_choices, do: @closed_work

  @doc """
  Validates a selection (`changeset/1`) and returns it as a run stores it,
  `{:ok, %{"projects" => [...], "epics" => [...], "closed_work" => "recent"}}`,
  or `{:error, changeset}`.
  """
  @spec new(map()) :: {:ok, stored()} | {:error, Ecto.Changeset.t()}
  def new(attrs) when is_map(attrs) do
    with {:ok, scope} <- apply_action(changeset(attrs), :validate) do
      {:ok,
       %{
         "projects" => scope.projects,
         "epics" => scope.epics,
         "closed_work" => scope.closed_work
       }}
    end
  end

  @doc """
  The stored scope with the start of its `"recent"` window fixed as
  `closed_since`, an ISO 8601 date, for the fetch that starts at `now`. A
  scope that already has one keeps it, and any other scope is returned as it
  is.

  Jira reads a date in JQL as midnight in the time zone of the account's
  profile, which is not known here. So the window is counted from the date it
  is at `now` in the last time zone to reach it (UTC-12): an issue resolved
  exactly #{@recent_days} days ago is inside it whatever the zone, and one
  resolved about two days earlier may be too.
  """
  @spec freeze(map(), DateTime.t()) :: map()
  def freeze(scope, now \\ DateTime.utc_now())

  def freeze(%{"closed_work" => "recent"} = scope, %DateTime{} = now),
    do: Map.put_new(scope, "closed_since", now |> recent_since() |> Date.to_iso8601())

  def freeze(scope, %DateTime{}) when is_map(scope), do: scope

  @doc """
  The JQL for a stored scope: the projects without a chosen epic, then the
  chosen epics and the issues under them, joined with `OR`, then the done
  work `closed_work` lets in, and always `level is EMPTY`. No `ORDER BY`, so
  the query can be combined with other clauses.

  A `"recent"` scope that `freeze/2` has not fixed yet gets the window it
  would have now. The scope is validated again (it may come back from the
  database), so a scope `new/1` would refuse, or a `closed_since` that is not
  a date, gives `{:error, :invalid_scope}`.
  """
  @spec to_jql(term()) :: {:ok, String.t()} | {:error, :invalid_scope}
  def to_jql(%{"projects" => projects, "epics" => epics} = stored) do
    attrs = %{
      projects: projects,
      epics: epics,
      closed_work: Map.get(stored, "closed_work", "none")
    }

    with {:ok, scope} <- new(attrs),
         {:ok, since} <- closed_since(stored) do
      {:ok, build_jql(scope, since)}
    else
      {:error, _reason} -> {:error, :invalid_scope}
    end
  end

  def to_jql(_scope), do: {:error, :invalid_scope}

  @doc """
  The project and epic keys and the `closed_work` choice a stored scope
  holds, for showing the choice again. Anything that is not a list of strings
  reads as no keys. A scope nobody has saved yet reads as the default
  `closed_work`; a saved one without a known choice reads as `"none"`, as
  `to_jql/1` reads one saved before the choice existed.
  """
  @spec chosen(term()) :: %{
          projects: [String.t()],
          epics: [String.t()],
          closed_work: String.t()
        }
  def chosen(scope) when is_map(scope) do
    %{
      projects: strings(scope["projects"]),
      epics: strings(scope["epics"]),
      closed_work: chosen_closed_work(scope)
    }
  end

  def chosen(_scope), do: chosen(%{})

  defp chosen_closed_work(%{"closed_work" => choice}) when choice in @closed_work, do: choice
  defp chosen_closed_work(%{"projects" => _saved}), do: "none"
  defp chosen_closed_work(_unsaved), do: @default_closed_work

  @doc "The `epics` (issue keys) that belong to one of `projects`, in order."
  @spec epics_in([String.t()], [String.t()]) :: [String.t()]
  def epics_in(epics, projects), do: Enum.filter(epics, &(project_of(&1) in projects))

  @doc """
  The running total of open issues a choice covers, from the counts the
  Scope page loaded: for each chosen project, its open count when none of
  its epics is chosen, otherwise the open counts under its chosen epics plus
  each chosen epic that is itself open. A chosen epic that is not in `epics`
  adds nothing, as its count is not known. Jira's counts are approximate,
  and so is the total.
  """
  @spec open_total([String.t()], [String.t()], [map()], [map()]) :: non_neg_integer()
  def open_total(chosen_projects, chosen_epics, projects, epics) do
    whole = whole_projects(chosen_projects, chosen_epics)
    narrowed = epics_in(chosen_epics, chosen_projects)

    projects_total = for project <- projects, project.key in whole, do: project.open_count
    epics_total = for epic <- epics, epic.key in narrowed, do: epic_total(epic)

    Enum.sum(projects_total) + Enum.sum(epics_total)
  end

  defp epic_total(%{status_category: "done", open_count: count}), do: count
  defp epic_total(%{open_count: count}), do: count + 1

  # -- validation --------------------------------------------------------------

  # get_field, not a validator on the change: a selection with no projects
  # key at all has no change to validate.
  defp validate_projects(changeset) do
    projects = get_field(changeset, :projects)

    cond do
      projects == [] ->
        add_error(changeset, :projects, "choose at least one project", validation: :required)

      Enum.all?(projects, &JiraCloud.project_key?/1) ->
        changeset

      true ->
        add_error(changeset, :projects, "is not a Jira project key", validation: :format)
    end
  end

  defp validate_epics(changeset) do
    projects = get_field(changeset, :projects)
    epics = get_field(changeset, :epics)

    cond do
      not Enum.all?(epics, &JiraCloud.issue_key?/1) ->
        add_error(changeset, :epics, "is not a Jira issue key", validation: :format)

      epics_in(epics, projects) != epics ->
        add_error(changeset, :epics, "is not in a chosen project", validation: :inclusion)

      true ->
        changeset
    end
  end

  # -- JQL -----------------------------------------------------------------------

  defp build_jql(%{"projects" => projects, "epics" => epics, "closed_work" => closed_work}, since) do
    clauses =
      [
        in_clause("project", whole_projects(projects, epics)),
        in_clause("key", epics),
        in_clause("parent", epics)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" OR ")

    "(#{clauses}) AND #{closed_work_clause(closed_work, since)}"
  end

  defp closed_work_clause("none", _since), do: JiraCloud.open_and_unrestricted()
  defp closed_work_clause("all", _since), do: "level is EMPTY"

  # An issue with no resolution date has no `resolved` to compare, so it is
  # placed by when it moved into the Done category.
  defp closed_work_clause("recent", %Date{} = since) do
    date = ~s("#{Date.to_iso8601(since)}")

    "(statusCategory != Done OR resolved >= #{date} OR " <>
      "(resolved is EMPTY AND statusCategoryChangedDate >= #{date})) AND level is EMPTY"
  end

  defp closed_since(%{"closed_since" => since}) when is_binary(since),
    do: Date.from_iso8601(since)

  defp closed_since(%{"closed_since" => _not_a_date}), do: {:error, :invalid_format}
  defp closed_since(_not_frozen), do: {:ok, recent_since(DateTime.utc_now())}

  # See freeze/2 for the zone.
  defp recent_since(%DateTime{} = now) do
    now
    |> DateTime.add(-12, :hour)
    |> DateTime.to_date()
    |> Date.add(-@recent_days)
  end

  # The chosen projects none of whose epics is chosen.
  defp whole_projects(projects, epics) do
    narrowed = Enum.map(epics, &project_of/1)
    Enum.reject(projects, &(&1 in narrowed))
  end

  defp in_clause(_field, []), do: nil
  defp in_clause(field, keys), do: "#{field} in (#{Enum.map_join(keys, ", ", &quote_key/1)})"

  # Only called with keys that matched a key pattern, so the quotes cannot
  # be closed from inside.
  defp quote_key(key), do: ~s("#{key}")

  # -- helpers -------------------------------------------------------------------

  defp sort_projects(nil), do: []
  defp sort_projects(projects), do: projects |> Enum.uniq() |> Enum.sort()

  # By project, then by the number after the dash as a number; a key that is
  # not an issue key sorts last and is refused by validate_epics/1.
  defp sort_epics(nil), do: []
  defp sort_epics(epics), do: epics |> Enum.uniq() |> Enum.sort_by(&epic_sort_key/1)

  defp epic_sort_key(key) when not is_binary(key), do: {2, "", 0, ""}

  defp epic_sort_key(key) do
    with [project, number] <- String.split(key, "-", parts: 2),
         {number, ""} <- Integer.parse(number) do
      {0, project, number, key}
    else
      _not_an_issue_key -> {1, key, 0, key}
    end
  end

  defp project_of(epic_key), do: epic_key |> String.split("-", parts: 2) |> hd()

  defp strings(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp strings(_other), do: []
end
