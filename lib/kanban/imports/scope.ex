defmodule Kanban.Imports.Scope do
  @moduledoc """
  What a Jira import run fetches: the chosen projects, and the epics chosen
  inside them (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18).

  A run stores its scope in `Kanban.Imports.Run`'s `scope` map with string
  keys, as jsonb returns it: `%{"projects" => ["STRA"], "epics" => ["STRB-3"]}`.
  `new/1` validates a selection into that map, and `to_jql/1` turns it into
  the one JQL query the fetch sends.

  A chosen project with no chosen epic brings all of its work. A project
  with chosen epics brings only those epics and the issues directly under
  them, so choosing an epic narrows its project. Whatever is chosen, the
  query leaves out work whose status category is Done (the MVP imports open
  work only) and issues with a security level set (restricted issues, which
  the MVP always skips).

  Keys reach the JQL only after they match the Jira project-key or issue-key
  pattern (`Kanban.Imports.Sources.JiraCloud.project_key?/1` and
  `issue_key?/1`), and every key is quoted, so no key can change the query.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Imports.Sources.JiraCloud

  @typedoc "A validated scope, as a run stores it."
  @type stored :: %{String.t() => [String.t()]}

  @primary_key false
  embedded_schema do
    field :projects, {:array, :string}, default: []
    field :epics, {:array, :string}, default: []
  end

  @doc """
  The changeset of a selection: `projects` (project keys) and `epics` (issue
  keys), deduplicated and sorted. At least one project must be chosen, every
  key must match its Jira pattern, and every epic must belong to a chosen
  project.
  """
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs) when is_map(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:projects, :epics])
    |> update_change(:projects, &sort_projects/1)
    |> update_change(:epics, &sort_epics/1)
    |> validate_projects()
    |> validate_epics()
  end

  @doc """
  Validates a selection (`changeset/1`) and returns it as a run stores it,
  `{:ok, %{"projects" => [...], "epics" => [...]}}`, or `{:error,
  changeset}`.
  """
  @spec new(map()) :: {:ok, stored()} | {:error, Ecto.Changeset.t()}
  def new(attrs) when is_map(attrs) do
    with {:ok, scope} <- apply_action(changeset(attrs), :validate) do
      {:ok, %{"projects" => scope.projects, "epics" => scope.epics}}
    end
  end

  @doc """
  The JQL for a stored scope: the projects without a chosen epic, then the
  chosen epics and the issues under them, joined with `OR`, and always
  `statusCategory != Done AND level is EMPTY`. No `ORDER BY`, so the query can
  be combined with other clauses.

  The scope is validated again (it may come back from the database), so a
  scope `new/1` would refuse gives `{:error, :invalid_scope}`.
  """
  @spec to_jql(term()) :: {:ok, String.t()} | {:error, :invalid_scope}
  def to_jql(%{"projects" => projects, "epics" => epics}) do
    case new(%{projects: projects, epics: epics}) do
      {:ok, scope} -> {:ok, build_jql(scope)}
      {:error, _changeset} -> {:error, :invalid_scope}
    end
  end

  def to_jql(_scope), do: {:error, :invalid_scope}

  @doc """
  The project and epic keys a stored scope holds, for showing the choice
  again. Anything that is not a list of strings reads as no choice.
  """
  @spec chosen(term()) :: %{projects: [String.t()], epics: [String.t()]}
  def chosen(scope) when is_map(scope) do
    %{projects: strings(scope["projects"]), epics: strings(scope["epics"])}
  end

  def chosen(_scope), do: %{projects: [], epics: []}

  @doc """
  The running total of open issues a choice covers, from the counts the
  Scope page loaded: for each chosen project, its open count when none of
  its epics is chosen, otherwise the open counts under its chosen epics plus
  each chosen epic that is itself open. Jira's counts are approximate, and
  so is the total.
  """
  @spec open_total([String.t()], [String.t()], [map()], [map()]) :: non_neg_integer()
  def open_total(chosen_projects, chosen_epics, projects, epics) do
    epics_by_project = chosen_by_project(chosen_epics, epics)

    projects
    |> Enum.filter(&(&1.key in chosen_projects))
    |> Enum.map(&project_total(&1, epics_by_project))
    |> Enum.sum()
  end

  defp chosen_by_project(chosen_epics, epics) do
    epics
    |> Enum.filter(&(&1.key in chosen_epics))
    |> Enum.group_by(& &1.project_key)
  end

  defp project_total(project, epics_by_project) when is_map(epics_by_project),
    do: project_total(project, Map.get(epics_by_project, project.key, []))

  defp project_total(project, []), do: project.open_count
  defp project_total(_project, epics), do: epics |> Enum.map(&epic_total/1) |> Enum.sum()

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

      not Enum.all?(epics, &(project_of(&1) in projects)) ->
        add_error(changeset, :epics, "is not in a chosen project", validation: :inclusion)

      true ->
        changeset
    end
  end

  # -- JQL -----------------------------------------------------------------------

  defp build_jql(%{"projects" => projects, "epics" => epics}) do
    clauses =
      [
        in_clause("project", whole_projects(projects, epics)),
        in_clause("key", epics),
        in_clause("parent", epics)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" OR ")

    "(#{clauses}) AND #{JiraCloud.open_and_unrestricted()}"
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
