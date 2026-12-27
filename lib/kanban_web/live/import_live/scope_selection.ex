defmodule KanbanWeb.ImportLive.ScopeSelection do
  @moduledoc """
  What the importer has chosen on the Scope page
  (`KanbanWeb.ImportLive.Scope`), worked out from the form the browser sent
  and what the page holds. Plain functions on the page's assigns; nothing here
  asks Jira or saves.

  The form is not always drawn from what the page holds now: the lists may
  have been loading or have failed, or may have arrived while the event was on
  its way. So it names the checkboxes it showed (`projects_shown` and so on),
  and a chosen key stays unless its checkbox was shown unticked: losing the
  chosen epics would import the whole project. While a list is not on the page
  the form holds its choice in hidden fields
  (`KanbanWeb.ImportLive.ScopeParts.held/1`), as a reconnect brings back only
  what the form had. A key the page did not offer is dropped, except before its
  list has loaded, when the form may be the one of an earlier connection sent
  again. A way to choose, or a done-work choice, the page does not offer leaves
  the current one.
  """

  alias Kanban.Imports.Scope

  @typedoc """
  A choice: `by` (`Kanban.Imports.Scope.ways/0`), the keys or ids ticked under
  each way, the text of the JQL box, the done work, and whether restricted
  issues are imported too.
  """
  @type t :: %{
          by: String.t(),
          projects: [String.t()],
          epics: [String.t()],
          boards: [String.t()],
          filters: [String.t()],
          jql: String.t(),
          closed_work: String.t(),
          restricted: boolean()
        }

  @doc """
  The choice a run's stored scope holds, from `Kanban.Imports.Scope.chosen/1`:
  its boards and filters by id.
  """
  @spec from_stored(map()) :: t()
  def from_stored(chosen) do
    ids = &Enum.map(&1, fn ref -> ref["id"] end)
    chosen |> Map.update!(:boards, ids) |> Map.update!(:filters, ids)
  end

  @doc "The choice after the form sent `params`."
  @spec from_params(map(), map()) :: t()
  def from_params(%{chosen: chosen} = assigns, params) do
    sent = Map.get(params, "scope", %{})

    chosen
    |> Map.merge(ticked(assigns, sent))
    |> Map.merge(typed(chosen, sent))
    |> epics_of_projects()
  end

  @doc """
  The choice without the projects, boards or filters (`field`) that are not
  among those Jira listed, `items`, nor the epics of a project it drops.
  """
  @spec keep_listed(t(), :projects | :boards | :filters, [map()]) :: t()
  def keep_listed(chosen, field, items) do
    listed = listed_keys(items)

    chosen
    |> Map.update!(field, fn keys -> Enum.filter(keys, &(&1 in listed)) end)
    |> epics_of_projects()
  end

  @doc """
  The fields whose checkboxes are not on the page, their list still loading or
  not loaded, each as `{field, chosen, shown}`: the keys chosen, and those a
  form should name as shown, the saved ones included, so that a saved key
  unticked before does not come back with a reconnect.
  """
  @spec held(map()) :: [{atom(), [String.t()], [String.t()]}]
  def held(%{chosen: chosen, saved: saved} = assigns) do
    stored = from_stored(saved)

    for field <- [:projects, :epics, :boards, :filters], !on_page?(assigns, field) do
      keys = Map.fetch!(chosen, field)
      {field, keys, Enum.uniq(keys ++ Map.fetch!(stored, field))}
    end
  end

  defp on_page?(%{projects: projects}, :projects), do: projects != nil
  defp on_page?(%{details_loading: loading}, :epics), do: !loading
  defp on_page?(%{lists: lists}, field), do: lists[field].items != nil

  @doc """
  What `keep_listed/3` takes out of the choice, to tell the importer: a board
  or filter by the name it was saved with, when `saved`
  (`Kanban.Imports.Scope.chosen/1`) has it, and otherwise the key.
  """
  @spec dropped(t(), :projects | :boards | :filters, [map()], map()) :: [String.t()]
  def dropped(chosen, field, items, saved) do
    names = for %{"id" => id, "name" => name} <- saved[field], into: %{}, do: {id, name}

    for key <- Map.fetch!(chosen, field) -- listed_keys(items), do: Map.get(names, key, key)
  end

  defp listed_keys(items), do: Enum.map(items, &(&1[:key] || &1[:id]))

  defp epics_of_projects(chosen),
    do: %{chosen | epics: Scope.epics_in(chosen.epics, chosen.projects)}

  defp ticked(%{chosen: chosen, lists: lists} = assigns, sent) do
    %{
      projects: kept(project_keys(assigns), chosen.projects, sent, "projects"),
      epics: kept(epic_keys(assigns), chosen.epics, sent, "epics"),
      boards: kept(ids(lists.boards), chosen.boards, sent, "boards"),
      filters: kept(ids(lists.filters), chosen.filters, sent, "filters")
    }
  end

  defp typed(chosen, sent) do
    %{
      by: offered(sent["by"], Scope.ways(), chosen.by),
      # Trimmed, so that the box holds what Jira reads and the line and
      # character in Jira's messages are those of the box.
      jql: if(is_binary(sent["jql"]), do: String.trim(sent["jql"]), else: chosen.jql),
      closed_work: offered(sent["closed_work"], Scope.closed_work_choices(), chosen.closed_work),
      restricted:
        offered(sent["restricted"], ["true", "false"], chosen.restricted) in ["true", true]
    }
  end

  @doc """
  Whether what the chosen way offers has loaded, so the choice has been checked
  against it. Typed JQL needs no list.
  """
  @spec ready?(map()) :: boolean()
  def ready?(%{chosen: %{by: "projects"}, projects: projects}), do: projects != nil
  def ready?(%{chosen: %{by: "boards"}, lists: lists}), do: lists.boards.items != nil
  def ready?(%{chosen: %{by: "filters"}, lists: lists}), do: lists.filters.items != nil
  def ready?(%{chosen: %{by: "jql"}}), do: true

  @doc "Whether anything is chosen in the chosen way."
  @spec any?(t()) :: boolean()
  def any?(%{by: "projects", projects: projects}), do: projects != []
  def any?(%{by: "boards", boards: boards}), do: boards != []
  def any?(%{by: "filters", filters: filters}), do: filters != []
  def any?(%{by: "jql", jql: jql}), do: String.trim(jql) != ""

  @doc """
  The choice as `Kanban.Imports.save_scope/4` and `scope_total/4` take it: only
  what the chosen way holds, a board or filter with the name and filter the
  page listed for it, never what the browser sent. `restricted` is there only
  when it is chosen.
  """
  @spec attrs(map()) :: map()
  def attrs(%{chosen: %{by: by, closed_work: closed_work} = chosen} = assigns) do
    chosen
    |> choice(assigns)
    |> Map.merge(%{by: by, closed_work: closed_work})
    |> Map.merge(if chosen.restricted, do: %{restricted: true}, else: %{})
  end

  defp choice(%{by: "projects"} = chosen, _assigns), do: Map.take(chosen, [:projects, :epics])

  defp choice(%{by: "boards"} = chosen, assigns),
    do: %{boards: listed(assigns.lists.boards, chosen.boards)}

  defp choice(%{by: "filters"} = chosen, assigns),
    do: %{filters: listed(assigns.lists.filters, chosen.filters)}

  defp choice(%{by: "jql"} = chosen, _assigns), do: %{jql: chosen.jql}

  defp listed(%{items: items}, ids), do: Enum.filter(items || [], &(&1.id in ids))

  defp project_keys(%{projects: nil}), do: nil
  defp project_keys(%{projects: projects}), do: Enum.map(projects, & &1.key)

  # Until the projects and then their epics have loaded, there is no list to
  # check the epics against.
  defp epic_keys(%{projects: nil}), do: nil
  defp epic_keys(%{details_loading: true, epics: []}), do: nil
  defp epic_keys(%{epics: epics}), do: Enum.map(epics, & &1.key)

  defp ids(%{items: nil}), do: nil
  defp ids(%{items: items}), do: Enum.map(items, & &1.id)

  # The keys chosen after an event, in the page's order: those ticked, and
  # those already chosen whose checkbox the form did not show.
  defp kept(listed, chosen, sent, field) do
    ticked = keys(sent[field])
    staying = ticked ++ (chosen -- keys(sent[field <> "_shown"]))

    listed |> known(chosen, ticked) |> Enum.filter(&(&1 in staying))
  end

  # The keys a checkbox can stand for. With no list yet (nil), the ticked
  # ones are the form of an earlier connection, sent again.
  defp known(nil, chosen, ticked), do: Enum.uniq(chosen ++ ticked)
  defp known(listed, chosen, _ticked), do: listed ++ (chosen -- listed)

  # Without the empty value that keeps the key in every submit.
  defp keys(sent) when is_list(sent), do: Enum.filter(sent, &(is_binary(&1) and &1 != ""))
  defp keys(_sent), do: []

  defp offered(sent, choices, current), do: if(sent in choices, do: sent, else: current)
end
