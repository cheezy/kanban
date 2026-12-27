defmodule Kanban.Imports.Scope do
  @moduledoc """
  What a Jira import run fetches: the chosen work, and how much of its done
  part (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18).

  Work is chosen in one of four ways, `by`:

    * `"projects"` - projects, and optionally epics inside them;
    * `"boards"` - Jira boards, each meaning what its saved filter matches;
    * `"filters"` - saved filters;
    * `"jql"` - a query the importer typed.

  A run stores its scope in `Kanban.Imports.Run`'s `scope` map with string
  keys, as jsonb returns it: `%{"projects" => ["STRA"], "epics" => ["STRB-3"],
  "closed_work" => "recent"}` for projects, which has no `by` because scopes
  saved before the other ways existed have none, and for instance
  `%{"by" => "jql", "jql" => "labels = api", "closed_work" => "recent"}` for
  another way, with only that way's choice. `new/1` validates a selection into
  that map, and `to_jql/1` turns it into the one JQL query the fetch sends.

  A chosen project with no chosen epic brings all of its work. A project
  with chosen epics brings only those epics and the issues directly under
  them, so choosing an epic narrows its project.

  Whatever is chosen, and however, the query is `(the choice) AND the run's
  rules`: the done work below, and no issue with a security level set
  (a restricted issue) unless the importer opted in to importing those.

  That opt-in is `restricted`, stored as `"restricted" => true` and not at all
  when it is off, so a scope saved without it reads and asks Jira exactly what
  it did before the choice existed. It only lets the issues be imported; what
  may go to the agent is another choice (`Kanban.Imports.RestrictedOptIn`).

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
  A board or filter reaches it as its filter's id, digits only, never as the
  filter's own query or a name. Typed JQL is the one free text in it. It is
  put in parentheses, so the rules hold for all of it, and is refused unless
  it closes every quote and parenthesis it opens and no other
  (`Kanban.Imports.Jql.closed?/1`). The date is always formatted from a
  `Date`, never copied from stored text.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Kanban.Imports.Jql
  alias Kanban.Imports.Sources.JiraCloud

  @typedoc "A validated scope, as a run stores it."
  @type stored :: %{String.t() => [String.t()] | [ref()] | String.t() | true}

  @typedoc """
  A chosen board (`"id"`, `"name"` and its `"filter_id"`) or saved filter
  (`"id"` and `"name"`). The name is only for showing the choice again.
  """
  @type ref :: %{String.t() => String.t()}

  @ways ~w(projects boards filters jql)
  @default_way "projects"

  @closed_work ~w(none recent all)
  @default_closed_work "recent"

  # Stored only when the importer opted in to restricted issues.
  @restricted_key "restricted"

  # The window of "recent", in days (the design's decision 9).
  @recent_days 90

  # What is kept of a chosen board and of a chosen filter.
  @ref_keys %{boards: [:id, :name, :filter_id], filters: [:id, :name]}

  # A Jira filter's or board's id, as Kanban.Imports.Sources.JiraCloud.Boards
  # reads it.
  @id ~r/\A[1-9][0-9]{0,17}\z/
  @max_name_length 255

  @primary_key false
  embedded_schema do
    field :by, :string, default: @default_way
    field :projects, {:array, :string}, default: []
    field :epics, {:array, :string}, default: []
    field :boards, {:array, :map}, default: []
    field :filters, {:array, :map}, default: []
    field :jql, :string
    field :closed_work, :string, default: @default_closed_work
    field :restricted, :boolean, default: false
  end

  @doc """
  The changeset of a selection: `by` (`"projects"` when not given), the choice
  of that way, `closed_work`, `"recent"` when not given, and `restricted`,
  false when not given.

  At least one project, board or filter must be chosen. Project and epic keys
  are deduplicated and sorted, must match their Jira patterns, and every epic
  must belong to a chosen project. Boards and filters are maps with an `id`
  and a `name`, a board with a `filter_id` too, each id a number. `jql` is
  prepared (`Kanban.Imports.Jql.prepare/1`) and must be closed. `by` and
  `closed_work` must be one of `ways/0` and `closed_work_choices/0`. What
  another way than `by` holds is not checked, and `new/1` leaves it out.
  """
  @spec changeset(map()) :: Ecto.Changeset.t()
  def changeset(attrs) when is_map(attrs) do
    %__MODULE__{}
    |> cast(attrs, [:projects, :epics, :boards, :filters, :jql, :restricted])
    # A blank choice is refused like any other unknown one, not read as the
    # default.
    |> cast(attrs, [:by, :closed_work], empty_values: [])
    |> validate_required([:by, :closed_work])
    |> validate_inclusion(:by, @ways)
    |> validate_inclusion(:closed_work, @closed_work)
    |> validate_choice()
  end

  @doc "The ways to choose work, in the order the Scope page shows them."
  @spec ways() :: [String.t()]
  def ways, do: @ways

  @doc "The choices of `closed_work`, in the order the Scope page shows them."
  @spec closed_work_choices() :: [String.t()]
  def closed_work_choices, do: @closed_work

  @doc """
  Validates a selection (`changeset/1`) and returns it as a run stores it (see
  the moduledoc), or `{:error, changeset}`.
  """
  @spec new(map()) :: {:ok, stored()} | {:error, Ecto.Changeset.t()}
  def new(attrs) when is_map(attrs) do
    with {:ok, scope} <- apply_action(changeset(attrs), :validate) do
      {:ok,
       scope
       |> chosen_as_stored()
       |> Map.put("closed_work", scope.closed_work)
       |> put_restricted(scope.restricted)}
    end
  end

  defp put_restricted(stored, true), do: Map.put(stored, @restricted_key, true)
  defp put_restricted(stored, _off), do: stored

  @doc """
  Whether a stored scope opted in to importing issues with a security level.
  Only the value `new/1` stores counts, so anything else skips them.
  """
  @spec restricted?(term()) :: boolean()
  def restricted?(%{@restricted_key => true}), do: true
  def restricted?(_scope), do: false

  defp chosen_as_stored(%{by: "projects"} = scope),
    do: %{"projects" => scope.projects, "epics" => scope.epics}

  defp chosen_as_stored(%{by: "boards"} = scope),
    do: %{"by" => "boards", "boards" => scope.boards}

  defp chosen_as_stored(%{by: "filters"} = scope),
    do: %{"by" => "filters", "filters" => scope.filters}

  defp chosen_as_stored(%{by: "jql"} = scope), do: %{"by" => "jql", "jql" => scope.jql}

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
  The JQL for a stored scope: the choice in parentheses, then the done work
  `closed_work` lets in, and `level is EMPTY` unless the scope opted in to
  restricted issues (`restricted?/1`). The choice is the projects without a
  chosen epic, then the chosen epics and the issues under them, joined with
  `OR`; or the filters of the chosen boards or the chosen filters, by id; or
  the typed JQL. No `ORDER BY`, so the query can be combined with other
  clauses.

  A `"recent"` scope that `freeze/2` has not fixed yet gets the window it
  would have now. The scope is validated again (it may come back from the
  database), so a scope `new/1` would refuse, or a `closed_since` that is not
  a date, gives `{:error, :invalid_scope}`.
  """
  @spec to_jql(term()) :: {:ok, String.t()} | {:error, :invalid_scope}
  def to_jql(stored), do: jql(stored, if(!restricted?(stored), do: "level is EMPTY"))

  @doc """
  The JQL of only the restricted issues a stored scope would bring if it
  opted in, whether or not it has: the same choice and done work, with
  `level is not EMPTY`. For telling the importer how many there are.
  """
  @spec restricted_jql(term()) :: {:ok, String.t()} | {:error, :invalid_scope}
  def restricted_jql(stored), do: jql(stored, "level is not EMPTY")

  defp jql(%{"by" => _way} = stored, level), do: stored_jql(stored, level)

  defp jql(%{"projects" => _projects, "epics" => _epics} = stored, level),
    do: stored_jql(stored, level)

  defp jql(_scope, _level), do: {:error, :invalid_scope}

  defp stored_jql(stored, level) do
    with {:ok, scope} <- stored |> Map.put_new("closed_work", "none") |> new(),
         {:ok, since} <- closed_since(stored) do
      {:ok,
       [
         "(#{choice_clause(scope)})",
         closed_work_clause(scope["closed_work"], since),
         level
       ]
       |> Enum.reject(&is_nil/1)
       |> Enum.join(" AND ")}
    else
      {:error, _reason} -> {:error, :invalid_scope}
    end
  end

  @doc """
  The choice a stored scope holds, for showing it again: `by`, the project and
  epic keys, the boards and filters (`t:ref/0`), the typed `jql` (`""` when
  there is none), `closed_work` and `restricted` (`restricted?/1`). A key or a
  board that is not what this module stores is left out. A scope nobody has
  saved yet reads as the default `closed_work`; a saved one without a known
  choice reads as `"none"`, as `to_jql/1` reads one saved before the choice
  existed.
  """
  @spec chosen(term()) :: %{
          by: String.t(),
          projects: [String.t()],
          epics: [String.t()],
          boards: [ref()],
          filters: [ref()],
          jql: String.t(),
          closed_work: String.t(),
          restricted: boolean()
        }
  def chosen(scope) when is_map(scope) do
    scope
    |> chosen_work()
    |> Map.merge(%{
      by: chosen_way(scope["by"]),
      closed_work: chosen_closed_work(scope),
      restricted: restricted?(scope)
    })
  end

  def chosen(_scope), do: chosen(%{})

  defp chosen_work(scope) do
    %{
      projects: strings(scope["projects"]),
      epics: strings(scope["epics"]),
      boards: refs(scope["boards"], :boards),
      filters: refs(scope["filters"], :filters),
      jql: chosen_jql(scope["jql"])
    }
  end

  defp chosen_way(way) when way in @ways, do: way
  defp chosen_way(_unknown), do: @default_way

  defp chosen_jql(jql) when is_binary(jql), do: jql
  defp chosen_jql(_none), do: ""

  defp chosen_closed_work(%{"closed_work" => choice}) when choice in @closed_work, do: choice
  defp chosen_closed_work(%{"projects" => _saved}), do: "none"
  defp chosen_closed_work(%{"by" => _saved}), do: "none"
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

  defp validate_choice(changeset) do
    case get_field(changeset, :by) do
      "boards" -> validate_refs(changeset, :boards, "choose at least one board")
      "filters" -> validate_refs(changeset, :filters, "choose at least one filter")
      "jql" -> validate_jql(changeset)
      _projects -> validate_projects_and_epics(changeset)
    end
  end

  defp validate_refs(changeset, field, none_chosen) do
    sent = get_field(changeset, field) || []
    refs = refs(sent, field)

    cond do
      sent == [] -> add_error(changeset, field, none_chosen, validation: :required)
      length(refs) != length(sent) -> add_error(changeset, field, "is invalid")
      true -> put_change(changeset, field, refs |> Enum.uniq_by(& &1["id"]) |> sort_refs())
    end
  end

  defp sort_refs(refs), do: Enum.sort_by(refs, &String.to_integer(&1["id"]))

  defp validate_jql(changeset) do
    with {:ok, jql} <- changeset |> get_field(:jql) |> Jql.prepare(),
         true <- Jql.closed?(jql) do
      put_change(changeset, :jql, jql)
    else
      {:error, nothing} when nothing in [:blank, :only_order] ->
        add_error(changeset, :jql, "can't be blank", validation: :required)

      _unusable ->
        add_error(changeset, :jql, "is invalid")
    end
  end

  defp validate_projects_and_epics(changeset) do
    changeset
    |> update_change(:projects, &sort_projects/1)
    |> update_change(:epics, &sort_epics/1)
    |> validate_projects()
    |> validate_epics()
  end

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

  defp choice_clause(%{"by" => "boards", "boards" => boards}),
    do: filter_clause(boards, "filter_id")

  defp choice_clause(%{"by" => "filters", "filters" => filters}), do: filter_clause(filters, "id")

  defp choice_clause(%{"by" => "jql", "jql" => jql}), do: jql

  defp choice_clause(%{"projects" => projects, "epics" => epics}) do
    [
      in_clause("project", whole_projects(projects, epics)),
      in_clause("key", epics),
      in_clause("parent", epics)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" OR ")
  end

  # Not quoted: Jira could read a quoted id as another filter's name. Two
  # boards can show the same filter.
  defp filter_clause(refs, id_key) do
    ids = refs |> Enum.map(& &1[id_key]) |> Enum.uniq()
    "filter in (#{Enum.join(ids, ", ")})"
  end

  # nil when all of it comes.
  defp closed_work_clause("none", _since), do: "statusCategory != Done"
  defp closed_work_clause("all", _since), do: nil

  # An issue with no resolution date has no `resolved` to compare, so it is
  # placed by when it moved into the Done category.
  defp closed_work_clause("recent", %Date{} = since) do
    date = ~s("#{Date.to_iso8601(since)}")

    "(statusCategory != Done OR resolved >= #{date} OR " <>
      "(resolved is EMPTY AND statusCategoryChangedDate >= #{date}))"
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

  # The boards or filters in `list` that are what is stored of one, with
  # string keys; read from the page (atom keys) or from a stored scope.
  defp refs(list, field) when is_list(list), do: Enum.flat_map(list, &ref(&1, field))
  defp refs(_other, _field), do: []

  defp ref(%{} = item, field) do
    ref = Map.new(@ref_keys[field], &{Atom.to_string(&1), ref_value(item, &1)})
    if Enum.all?(ref, &ref_value?/1), do: [ref], else: []
  end

  defp ref(_not_a_map, _field), do: []

  defp ref_value(item, :name) do
    case Map.get(item, :name, item["name"]) do
      name when is_binary(name) -> name |> String.replace(~r/\p{Cc}/u, " ") |> cut_name()
      _no_name -> nil
    end
  end

  defp ref_value(item, key), do: Map.get(item, key, item[Atom.to_string(key)])

  defp cut_name(name), do: String.slice(name, 0, @max_name_length)

  defp ref_value?({"name", name}), do: is_binary(name)
  defp ref_value?({_id_key, id}), do: is_binary(id) and Regex.match?(@id, id)

  defp strings(list) when is_list(list), do: Enum.filter(list, &is_binary/1)
  defp strings(_other), do: []
end
