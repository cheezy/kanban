defmodule KanbanWeb.ImportLive.Scope do
  @moduledoc """
  The Scope page (`/imports/:id/scope`) of a Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18).

  An org-admin chooses the work to import in one of four tabs: projects, and
  optionally epics inside them; Jira boards; saved filters; or JQL typed in a
  box. Only the open tab's choice is saved; what the others hold is kept while
  the page is open. Projects, epics, boards and filters are shown with their
  count of open issues, and the count of restricted issues in the chosen
  projects says how many are skipped, or may be imported. A select says how
  much done work comes too: none, the last 90 days (the default) or all.

  Each change is counted again by Jira, the done work included
  (`Kanban.Imports.scope_total/4`). That is where typed JQL is checked first,
  when the importer leaves the box, and Jira's message is shown under it. A
  choice of more issues than one run may fetch shows a warning and cannot be
  fetched.

  **Save** stores the choice on the run (`Kanban.Imports.save_scope/4`) while
  the run is still a draft; `Kanban.Imports.Scope.to_jql/1` turns it into the
  fetch's query. Typed JQL is checked with Jira again there, so it saves in a
  task. What was saved is then counted again, since Jira may have changed.
  **Save and fetch** saves it the same way, waits for that count, then starts
  the fetch (`Kanban.Imports.start_fetch/3`) and opens the run page
  (`KanbanWeb.ImportLive.Show`), which shows its progress. Changing the choice
  in the meantime calls the fetch off, and so does another window that saves
  another choice on the run; the page says so.

  A checkbox imports restricted issues too. Such a choice is saved only after a
  confirmation (`KanbanWeb.ImportLive.ScopeRestricted`) that counts them and
  says who will read them; it is held on the server, and confirming saves the
  choice it was opened for. Refusing it unticks the box.

  Hidden behind the `:jira_import` flag like the other import pages. Anyone
  but an org-admin who may import into the destination workspace is
  redirected on mount, the run is loaded through `Kanban.Imports.get_run/2`
  (scoped to that workspace), and every Jira read and the save go through
  `Kanban.Imports`, which re-reads the user and the role first. The lists
  come from Jira one request per project, epic, board or filter, so they load
  in tasks (`KanbanWeb.ImportLive.ScopeLists`), each when its tab is first
  opened; a result for a choice that has since changed is dropped. A chosen
  project, board or filter that Jira does not list is dropped, and named; a
  chosen epic it does not list stays chosen and is shown apart, since dropping
  it would import its whole project. `KanbanWeb.ImportLive.ScopeSelection`
  reads the choice from the form, and `KanbanWeb.ImportLive.ScopeParts` draws
  the tabs.
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias KanbanWeb.ImportLive.Refusal
  alias KanbanWeb.ImportLive.ScopeLists
  alias KanbanWeb.ImportLive.ScopeMessages
  alias KanbanWeb.ImportLive.ScopeParts
  alias KanbanWeb.ImportLive.ScopeRestricted
  alias KanbanWeb.ImportLive.ScopeSelection

  @impl true
  def mount(params, _session, socket) do
    scope = socket.assigns.current_scope

    if Imports.enabled?(scope) do
      workspace = Imports.destination_workspace(scope)
      mount_state(socket, Imports.page_state(scope, workspace), params)
    else
      {:ok, refuse_hidden(socket)}
    end
  end

  defp mount_state(socket, :admin, params) do
    with {:ok, id} <- parse_id(params["id"]),
         {:ok, run} <- Imports.get_run(socket.assigns.current_scope, id) do
      {:ok, socket |> assign_run(run) |> load_when_connected()}
    else
      _missing ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That import no longer exists."))
         |> redirect(to: ~p"/imports")}
    end
  end

  defp mount_state(socket, not_admin, _params), do: {:ok, Refusal.to_imports(socket, not_admin)}

  defp assign_run(socket, run) do
    saved = Imports.Scope.chosen(run.scope)

    socket
    |> assign(:page_title, gettext("Choose what to import"))
    |> assign(run: run, draft?: run.status == :draft, form: to_form(%{}, as: :scope))
    |> assign(saved: saved, chosen: ScopeSelection.from_stored(saved))
    |> assign(projects: nil, projects_error: nil, projects_loading: false)
    |> assign(epics: [], restricted_count: nil)
    |> assign(details_for: [], details_loading: false, details_error: nil)
    |> assign(lists: %{boards: ScopeLists.empty(), filters: ScopeLists.empty()})
    |> assign(total: nil, total_for: nil, jql_refusal: nil)
    |> assign(saving: false, fetch_waiting: false, fetch_off: false)
    |> assign(confirming: nil, dropped: nothing_dropped())
  end

  defp nothing_dropped, do: %{projects: [], boards: [], filters: []}

  # A run past its draft keeps its scope, so the page asks Jira nothing.
  defp load_when_connected(%{assigns: %{draft?: true}} = socket),
    do:
      if(connected?(socket), do: socket |> ScopeLists.load_open() |> maybe_count(), else: socket)

  defp load_when_connected(socket), do: socket

  @impl true
  def handle_event("change", params, %{assigns: %{draft?: true}} = socket),
    do: {:noreply, choose(socket, params)}

  def handle_event("save", params, %{assigns: %{draft?: true, saving: false}} = socket) do
    chosen = ScopeSelection.from_params(socket.assigns, params)

    # Save is disabled until the open tab's list loads; the choice is not
    # checked against it yet.
    if ScopeSelection.ready?(%{socket.assigns | chosen: chosen}),
      do:
        socket
        |> choose(params)
        |> assign(:fetch_off, false)
        |> save(params["intent"] == "fetch"),
      else: {:noreply, socket}
  end

  def handle_event(
        "confirm_restricted",
        _params,
        %{assigns: %{draft?: true, saving: false, confirming: %{} = confirming}} = socket
      ) do
    socket
    |> assign(:confirming, nil)
    |> save(confirming.attrs, confirming.fetch?, confirmed: confirming.confirmation)
  end

  def handle_event("cancel_restricted", _params, %{assigns: %{confirming: %{}}} = socket) do
    {:noreply,
     socket
     |> assign(confirming: nil, chosen: %{socket.assigns.chosen | restricted: false})
     |> maybe_count()}
  end

  def handle_event("retry_projects", _params, %{assigns: %{draft?: true}} = socket),
    do: {:noreply, ScopeLists.load_projects(socket)}

  def handle_event("retry_epics", _params, %{assigns: %{draft?: true, chosen: chosen}} = socket),
    do: {:noreply, ScopeLists.load_details(socket, chosen.projects)}

  def handle_event("retry_list", _params, %{assigns: %{draft?: true, chosen: chosen}} = socket) do
    case chosen.by do
      "boards" -> {:noreply, ScopeLists.load_refs(socket, :boards)}
      "filters" -> {:noreply, ScopeLists.load_refs(socket, :filters)}
      _no_list -> {:noreply, socket}
    end
  end

  def handle_event("retry_total", _params, %{assigns: %{draft?: true}} = socket),
    do: {:noreply, socket |> assign(:total_for, nil) |> maybe_count()}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:projects, {:ok, {:ok, projects}}, socket) do
    socket =
      socket
      |> assign(projects: projects, projects_loading: false)
      |> keep_listed(:projects, projects)

    {:noreply, socket |> ScopeLists.load_details(socket.assigns.chosen.projects) |> maybe_count()}
  end

  def handle_async(:projects, {:ok, {:error, reason}}, socket) do
    {:noreply,
     socket |> assign(:projects_loading, false) |> load_failed(:projects_error, :projects, reason)}
  end

  def handle_async(:projects, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:projects, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket, projects_loading: false, projects_error: ScopeMessages.load_failed(:projects))}
  end

  def handle_async(field, {:ok, {:ok, items, skipped}}, socket)
      when field in [:boards, :filters] do
    {:noreply,
     socket
     |> ScopeLists.put(field, %{ScopeLists.empty() | items: items, skipped: skipped})
     |> keep_listed(field, items)
     |> maybe_count()}
  end

  def handle_async(field, {:ok, {:error, reason}}, socket) when field in [:boards, :filters] do
    case ScopeMessages.failure(reason, ScopeMessages.load_failed(field)) do
      nil -> {:noreply, refusal(socket, reason)}
      message -> {:noreply, ScopeLists.put(socket, field, %{ScopeLists.empty() | error: message})}
    end
  end

  def handle_async(field, {:exit, {:shutdown, :cancel}}, socket)
      when field in [:boards, :filters],
      do: {:noreply, socket}

  def handle_async(field, {:exit, _reason}, socket) when field in [:boards, :filters],
    do:
      {:noreply,
       ScopeLists.put(socket, field, %{
         ScopeLists.empty()
         | error: ScopeMessages.load_failed(field)
       })}

  def handle_async(:total, {:ok, {attrs, result}}, %{assigns: %{total_for: attrs}} = socket),
    do: counted(socket, result)

  # A count of a choice that has since changed.
  def handle_async(:total, {:ok, _stale}, socket), do: {:noreply, socket}

  def handle_async(:total, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:total, {:exit, _reason}, socket),
    do: {:noreply, not_counted(socket, ScopeMessages.count_failed())}

  def handle_async(:save, {:ok, {attrs, fetch?, result}}, socket),
    do: socket |> assign(:saving, false) |> saved(attrs, fetch?, result)

  def handle_async(:save, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:saving, false)
     |> put_flash(:error, ScopeMessages.not_saved())}
  end

  def handle_async(:details, {:ok, {keys, result}}, %{assigns: %{details_for: keys}} = socket),
    do: {:noreply, details_loaded(socket, result)}

  # A result for a choice that has since changed.
  def handle_async(:details, {:ok, _stale}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket, details_loading: false, details_error: ScopeMessages.load_failed(:epics))}
  end

  defp details_loaded(socket, {:ok, %{epics: epics, restricted_count: count}}) do
    assign(socket, epics: epics, restricted_count: count, details_loading: false)
  end

  defp details_loaded(socket, {:error, reason}) do
    socket
    |> assign(:details_loading, false)
    |> load_failed(:details_error, :epics, reason)
  end

  # Takes what Jira did not list out of the choice, and says so.
  defp keep_listed(%{assigns: %{chosen: chosen, saved: saved}} = socket, field, items) do
    dropped = ScopeSelection.dropped(chosen, field, items, saved)

    socket
    |> update(:dropped, &Map.put(&1, field, dropped))
    |> assign(:chosen, ScopeSelection.keep_listed(chosen, field, items))
  end

  defp load_failed(socket, field, what, reason) do
    case ScopeMessages.failure(reason, ScopeMessages.load_failed(what)) do
      nil -> refusal(socket, reason)
      message -> assign(socket, field, message)
    end
  end

  # -- the choice and its count ------------------------------------------------

  defp choose(socket, params) do
    chosen = ScopeSelection.from_params(socket.assigns, params)

    # An error or a confirmation shown so far is about an earlier choice.
    socket
    |> clear_flash(:error)
    |> assign(chosen: chosen, confirming: nil)
    |> ScopeLists.load_open()
    |> ScopeLists.refresh_details(chosen.projects)
    |> maybe_count()
  end

  # Counts the choice when it is another one than the last counted. Whatever
  # was waiting for the old one's count is called off.
  defp maybe_count(%{assigns: assigns} = socket) do
    attrs = countable(assigns)

    if attrs == assigns.total_for,
      do: socket,
      else: socket |> cancel_async(:total) |> call_off() |> count(attrs)
  end

  defp call_off(%{assigns: %{fetch_waiting: true}} = socket), do: assign(socket, :fetch_off, true)
  defp call_off(socket), do: socket

  # Counts the saved choice again, unless its count is on its way: what Jira
  # answered before may no longer hold.
  defp recount(%{assigns: %{total: :loading}} = socket), do: socket
  defp recount(socket), do: socket |> assign(:total_for, nil) |> maybe_count()

  defp count(socket, nil), do: reset_total(socket, nil, nil)

  defp count(%{assigns: %{current_scope: scope, run: run}} = socket, attrs) do
    opts = source_opts()

    socket
    |> reset_total(attrs, :loading)
    |> start_async(:total, fn -> {attrs, Imports.scope_total(scope, run, attrs, opts)} end)
  end

  defp countable(assigns) do
    if ScopeSelection.ready?(assigns) and ScopeSelection.any?(assigns.chosen),
      do: ScopeSelection.attrs(assigns)
  end

  defp reset_total(socket, attrs, total),
    do: assign(socket, total_for: attrs, total: total, jql_refusal: nil, fetch_waiting: false)

  # The locale is read here, not in the task, which is another process.
  defp source_opts, do: [surface: :live_view, locale: Gettext.get_locale(KanbanWeb.Gettext)]

  defp counted(socket, {:ok, total}) do
    waiting? = socket.assigns.fetch_waiting
    socket = assign(socket, total: {:ok, total}, fetch_waiting: false)
    if waiting?, do: fetch(socket, total), else: {:noreply, socket}
  end

  defp counted(socket, {:error, {:jql, reason}}),
    do: {:noreply, socket |> not_counted(nil) |> assign(:jql_refusal, reason)}

  # A board was given another filter in Jira since the boards were listed.
  defp counted(socket, {:error, :boards_changed}) do
    {:noreply,
     socket
     |> not_counted(nil)
     |> assign(:total_for, nil)
     |> put_flash(:error, ScopeMessages.boards_changed())
     |> ScopeLists.load_refs(:boards)}
  end

  # Counted only when something is chosen, so this is a choice Stride itself
  # refuses.
  defp counted(socket, {:error, %Ecto.Changeset{}}),
    do: {:noreply, not_counted(socket, ScopeMessages.count_failed())}

  defp counted(socket, {:error, reason}) do
    case ScopeMessages.failure(reason, ScopeMessages.count_failed()) do
      nil -> {:noreply, refusal(socket, reason)}
      message -> {:noreply, not_counted(socket, message)}
    end
  end

  defp not_counted(socket, message),
    do: assign(socket, total: message && {:error, message}, fetch_waiting: false)

  # -- saving and fetching -----------------------------------------------------

  defp save(socket, fetch?), do: save(socket, ScopeSelection.attrs(socket.assigns), fetch?, [])

  defp save(%{assigns: %{current_scope: scope, run: run}} = socket, attrs, fetch?, opts) do
    opts = opts ++ source_opts()

    if asks_jira?(attrs) do
      {:noreply,
       socket
       |> assign(:saving, true)
       |> start_async(:save, fn ->
         {attrs, fetch?, Imports.save_scope(scope, run, attrs, opts)}
       end)}
    else
      saved(socket, attrs, fetch?, Imports.save_scope(scope, run, attrs, opts))
    end
  end

  # Typed JQL is checked with Jira before it is saved, and restricted issues
  # are counted there, so such a choice saves in a task.
  defp asks_jira?(attrs), do: attrs.by == "jql" or is_map_key(attrs, :restricted)

  # The run holds what was saved. When the page has moved on since, neither the
  # count nor an error of Jira's is about what it shows now, so nothing is
  # fetched.
  defp saved(socket, attrs, fetch?, result) do
    if ScopeSelection.attrs(socket.assigns) == attrs,
      do: saved_current(socket, fetch?, result),
      else: saved_earlier(socket, result)
  end

  defp saved_current(socket, fetch?, {:ok, run}),
    do: {:noreply, socket |> hold(run) |> recount() |> after_save(fetch?)}

  defp saved_current(socket, fetch?, {:error, {:confirm_restricted, confirmation}}) do
    attrs = ScopeSelection.attrs(socket.assigns)
    confirming = %{attrs: attrs, fetch?: fetch?, confirmation: confirmation}
    {:noreply, assign(socket, :confirming, confirming)}
  end

  defp saved_current(socket, _fetch?, error), do: not_saved(error, socket)

  defp saved_earlier(socket, {:ok, run}),
    do: {:noreply, socket |> hold(run) |> changed_meanwhile()}

  defp saved_earlier(socket, {:error, {kind, _reason}})
       when kind in [:jql, :source, :confirm_restricted],
       do: {:noreply, changed_meanwhile(socket)}

  defp saved_earlier(socket, error), do: not_saved(error, socket)

  defp hold(socket, run) do
    assign(socket, run: run, saved: Imports.Scope.chosen(run.scope), dropped: nothing_dropped())
  end

  # The fetch starts once Jira has counted what was saved.
  defp after_save(socket, true), do: assign(socket, :fetch_waiting, true)
  defp after_save(socket, false), do: put_flash(socket, :info, gettext("Scope saved."))

  defp changed_meanwhile(socket),
    do: put_flash(socket, :error, ScopeMessages.changed_meanwhile())

  # Starts the fetch of the saved scope, now that Jira has counted it, unless it
  # is more than one run may fetch or the run no longer holds it.
  defp fetch(%{assigns: %{current_scope: scope, run: run}} = socket, total) do
    if ScopeParts.over_limit?({:ok, total}) do
      {:noreply, put_flash(socket, :error, ScopeParts.limit_message(total.limit))}
    else
      scope
      |> Imports.start_fetch(run, surface: :live_view, expected_scope: run.scope)
      |> started(socket)
    end
  end

  defp started({:ok, fetching}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports/#{fetching.id}")}

  # Another request started or moved the run since the page opened.
  defp started({:error, reason}, socket) when reason in [:invalid_transition, :stale],
    do: not_saved({:error, :not_draft}, socket)

  defp started({:error, :scope_changed}, socket),
    do: {:noreply, put_flash(socket, :error, ScopeMessages.saved_elsewhere())}

  defp started(error, socket), do: not_saved(error, socket)

  # A count still on its way would show beside the refusal.
  defp not_saved({:error, {:jql, reason}}, socket),
    do: {:noreply, socket |> cancel_async(:total) |> assign(jql_refusal: reason, total: nil)}

  defp not_saved({:error, reason}, socket)
       when reason == :invalid_scope or is_struct(reason, Ecto.Changeset),
       do:
         {:noreply,
          put_flash(socket, :error, ScopeMessages.nothing_chosen(socket.assigns.chosen.by))}

  # The run has moved on: show the scope it holds, not the refused choice.
  defp not_saved({:error, :not_draft}, socket) do
    {:noreply,
     socket
     |> show_stored_scope()
     |> put_flash(:error, ScopeMessages.not_draft())}
  end

  defp not_saved({:error, :workspace_archived}, socket) do
    {:noreply, put_flash(socket, :error, gettext("This workspace is archived."))}
  end

  defp not_saved({:error, reason}, socket) do
    case ScopeMessages.failure(reason, ScopeMessages.not_saved()) do
      nil -> {:noreply, refusal(socket, reason)}
      message -> {:noreply, put_flash(socket, :error, message)}
    end
  end

  defp show_stored_scope(socket) do
    %{current_scope: scope, run: run} = socket.assigns

    run =
      case Imports.get_run(scope, run.id) do
        {:ok, stored} -> stored
        {:error, :not_found} -> %{run | scope: %{}}
      end

    saved = Imports.Scope.chosen(run.scope)

    [:projects, :details, :total, :boards, :filters]
    |> Enum.reduce(socket, &cancel_async(&2, &1))
    |> assign(run: run, draft?: false, details_loading: false, fetch_waiting: false)
    |> assign(confirming: nil)
    |> assign(saved: saved, chosen: ScopeSelection.from_stored(saved))
  end

  defp refusal(socket, :forbidden) do
    socket
    |> put_flash(:error, gettext("Only an org-admin can choose what to import."))
    |> push_navigate(to: ~p"/imports")
  end

  defp refusal(socket, {:plan_required, :imports}), do: push_navigate(socket, to: ~p"/imports")

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp refusal(socket, _hidden), do: refuse_hidden(socket)

  @doc false
  # Whether the choice can be saved now. The JQL box is sent when it is left,
  # which clicking a button does, so a box that is still empty here does not
  # hold the button back; saving it empty shows why not.
  def savable?(%{saving: true}), do: false
  def savable?(%{chosen: %{by: "jql"}}), do: true

  def savable?(assigns),
    do: ScopeSelection.ready?(assigns) and ScopeSelection.any?(assigns.chosen)

  @doc false
  # The chosen epics' projects, in the page's order, each with its epics.
  def epic_groups(projects, epics) do
    by_project = Enum.group_by(epics, & &1.project_key)

    for project <- projects || [],
        Map.has_key?(by_project, project.key),
        do: {project, Map.fetch!(by_project, project.key)}
  end

  @doc false
  # The chosen epics Jira did not list: gone or out of reach since they were
  # chosen, or the list did not load.
  def unlisted_epics(chosen_epics, epics), do: chosen_epics -- Enum.map(epics, & &1.key)

  @doc false
  # A run id from the URL: a positive integer that fits a bigint. The run
  # page (`KanbanWeb.ImportLive.Show`) reads its id the same way.
  def parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} when id > 0 and id <= 9_223_372_036_854_775_807 -> {:ok, id}
      _other -> :error
    end
  end

  def parse_id(_id), do: :error

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end
end
