defmodule KanbanWeb.ImportLive.Scope do
  @moduledoc """
  The Scope page (`/imports/:id/scope`) of a Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6 and 18).

  An org-admin chooses the projects to import, each shown with its count of
  open issues, and optionally epics inside them; a running total adds up
  what is chosen, and the count of restricted issues in the chosen projects
  says how many are skipped. A select says how much done work comes too:
  none, the last 90 days (the default) or all. Notes say that boards and
  filters come later and that choosing an epic narrows its project. **Save**
  stores the choice on the run (`Kanban.Imports.save_scope/4`) while the run
  is still a draft; `Kanban.Imports.Scope.to_jql/1` turns it into the fetch's
  query.
  **Save and fetch** saves it the same way, then starts the fetch
  (`Kanban.Imports.start_fetch/3`) and opens the run page
  (`KanbanWeb.ImportLive.Show`), which shows its progress.

  Hidden behind the `:jira_import` flag like the other import pages. Anyone
  but an org-admin who may import into the destination workspace is
  redirected on mount, the run is loaded through `Kanban.Imports.get_run/2`
  (scoped to that workspace), and every Jira read and the save go through
  `Kanban.Imports`, which re-reads the user and the role first. The lists
  come from Jira one request per project and epic, so they load in tasks
  (`start_async/3`); a result for a choice that has since changed is
  dropped. Keys sent by the browser are kept only when the page offered
  them; those of a form sent again after a reconnect, before the lists have
  loaded, are kept until the lists arrive: a project Jira does not list is
  then dropped, and an epic it does not list is shown as such. The form names the
  checkboxes it showed, so a box that was not on the page is never read as
  unticked. A chosen epic that Jira does not list stays chosen and is shown
  apart, since dropping it would import its whole project.
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias KanbanWeb.ImportLive.ConnectionMessages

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
      {:ok, socket |> assign_run(run) |> maybe_load_projects()}
    else
      _missing ->
        {:ok,
         socket
         |> put_flash(:error, gettext("That import no longer exists."))
         |> redirect(to: ~p"/imports")}
    end
  end

  defp mount_state(socket, _not_admin, _params) do
    {:ok,
     socket
     |> put_flash(:error, gettext("Imports are run by an org-admin of this Organization."))
     |> redirect(to: ~p"/imports")}
  end

  defp assign_run(socket, run) do
    chosen = Imports.Scope.chosen(run.scope)

    socket
    |> assign(:page_title, gettext("Choose what to import"))
    |> assign(run: run, draft?: run.status == :draft, form: to_form(%{}, as: :scope))
    |> assign(projects: nil, projects_error: nil, epics: [], restricted_count: nil)
    |> assign(details_for: [], details_loading: false, details_error: nil)
    |> assign_chosen(chosen)
  end

  # `chosen` is what `Kanban.Imports.Scope.chosen/1` or selection/2 returns.
  defp assign_chosen(socket, chosen) do
    assign(socket,
      chosen_projects: chosen.projects,
      chosen_epics: chosen.epics,
      closed_work: chosen.closed_work
    )
  end

  # A run past its draft keeps its scope, so the page asks Jira nothing.
  defp maybe_load_projects(%{assigns: %{draft?: true}} = socket) do
    if connected?(socket), do: load_projects(socket), else: socket
  end

  defp maybe_load_projects(socket), do: socket

  defp load_projects(socket) do
    %{current_scope: scope, run: run} = socket.assigns

    socket
    |> assign(projects: nil, projects_error: nil)
    |> start_async(:projects, fn ->
      Imports.list_scope_projects(scope, run, surface: :live_view)
    end)
  end

  @impl true
  def handle_event("change", params, socket) do
    chosen = selection(socket, params)

    {:noreply,
     socket
     |> assign_chosen(chosen)
     |> maybe_load_details(chosen.projects)}
  end

  # Save is disabled until the projects load; the choice is not checked
  # against them yet.
  def handle_event("save", _params, %{assigns: %{draft?: true, projects: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("save", params, socket) do
    chosen = selection(socket, params)
    socket = assign_chosen(socket, chosen)

    socket.assigns.current_scope
    |> Imports.save_scope(socket.assigns.run, chosen, surface: :live_view)
    |> then(&if(params["intent"] == "fetch", do: fetch(&1, socket), else: saved(&1, socket)))
  end

  def handle_event("retry_projects", _params, %{assigns: %{draft?: true}} = socket),
    do: {:noreply, load_projects(socket)}

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:projects, {:ok, {:ok, projects}}, socket) do
    keys = Enum.map(projects, & &1.key)
    chosen = Enum.filter(socket.assigns.chosen_projects, &(&1 in keys))

    {:noreply,
     socket
     |> assign(projects: projects, chosen_projects: chosen)
     |> update(:chosen_epics, &Imports.Scope.epics_in(&1, chosen))
     |> load_details(chosen)}
  end

  def handle_async(:projects, {:ok, {:error, reason}}, socket),
    do: {:noreply, load_failed(socket, :projects_error, reason)}

  def handle_async(:projects, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:projects, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, :projects_error, load_failed_message())}

  def handle_async(:details, {:ok, {keys, result}}, %{assigns: %{details_for: keys}} = socket),
    do: {:noreply, details_loaded(socket, result)}

  # A result for a choice that has since changed.
  def handle_async(:details, {:ok, _stale}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:details, {:exit, _reason}, socket) do
    {:noreply, assign(socket, details_loading: false, details_error: load_failed_message())}
  end

  defp details_loaded(socket, {:ok, %{epics: epics, restricted_count: count}}) do
    assign(socket, epics: epics, restricted_count: count, details_loading: false)
  end

  defp details_loaded(socket, {:error, reason}) do
    socket
    |> assign(:details_loading, false)
    |> load_failed(:details_error, reason)
  end

  defp load_failed(socket, field, {:source, reason}),
    do: assign(socket, field, source_message(reason))

  defp load_failed(socket, field, :connection_not_found) do
    assign(
      socket,
      field,
      gettext("This import's Jira connection no longer exists. Start a new import.")
    )
  end

  defp load_failed(socket, _field, reason), do: refusal(socket, reason)

  # Starts loading the epics and restricted count when the chosen projects
  # changed. The projects' own load starts it for the ones chosen before.
  defp maybe_load_details(%{assigns: %{projects: nil}} = socket, _projects), do: socket

  defp maybe_load_details(%{assigns: %{details_for: projects}} = socket, projects), do: socket
  defp maybe_load_details(socket, projects), do: load_details(socket, projects)

  defp load_details(socket, []) do
    socket
    |> cancel_async(:details)
    |> assign(details_for: [], details_loading: false, details_error: nil)
    |> assign(epics: [], restricted_count: nil, chosen_epics: [])
  end

  defp load_details(socket, projects) do
    %{current_scope: scope, run: run} = socket.assigns

    socket
    |> cancel_async(:details)
    |> assign(details_for: projects, details_loading: true, details_error: nil)
    |> start_async(:details, fn ->
      {projects, Imports.scope_choices(scope, run, projects, surface: :live_view)}
    end)
  end

  # The projects and epics the browser sent, kept only when the page offered
  # them, in the page's order; an epic only while its project is chosen. A
  # done-work choice the page does not offer leaves the current one.
  #
  # The form is not always drawn from what this process holds now: the lists
  # may have been loading or have failed, or may have arrived while the event
  # was on its way. So it names the checkboxes it showed, and a chosen key
  # stays unless its checkbox was shown unticked: losing the chosen epics
  # would import the whole project.
  defp selection(socket, params) do
    %{projects: listed, chosen_projects: chosen_projects} = assigns = socket.assigns
    sent = Map.get(params, "scope", %{})
    projects = kept(listed, chosen_projects, sent["projects"], sent["projects_shown"])

    %{
      projects: projects,
      epics:
        assigns
        |> listed_epics()
        |> kept(assigns.chosen_epics, sent["epics"], sent["epics_shown"])
        |> Imports.Scope.epics_in(projects),
      closed_work: closed_work(sent["closed_work"], assigns.closed_work)
    }
  end

  # Until the projects and then their epics have loaded, there is no list to
  # check the epics against.
  defp listed_epics(%{projects: nil}), do: nil
  defp listed_epics(%{details_loading: true, epics: []}), do: nil
  defp listed_epics(%{epics: epics}), do: epics

  # The keys chosen after an event: those ticked, and those already chosen
  # whose checkbox the form did not show.
  defp kept(listed, chosen, ticked, shown) do
    ticked = keys(ticked)
    staying = ticked ++ (chosen -- keys(shown))

    listed |> known(chosen, ticked) |> Enum.filter(&(&1 in staying))
  end

  # The keys a checkbox can stand for. With no list yet (nil), the ticked
  # ones are the form of an earlier connection, sent again.
  defp known(nil, chosen, ticked), do: Enum.uniq(chosen ++ ticked)

  defp known(listed, chosen, _ticked) do
    listed = Enum.map(listed, & &1.key)
    listed ++ (chosen -- listed)
  end

  # Without the empty value that keeps the key in every submit.
  defp keys(sent) when is_list(sent), do: Enum.filter(sent, &(is_binary(&1) and &1 != ""))
  defp keys(_sent), do: []

  defp closed_work(sent, current),
    do: if(sent in Imports.Scope.closed_work_choices(), do: sent, else: current)

  # Save and fetch: the scope is saved first, then the fetch starts from it
  # and the run page shows its progress.
  defp fetch({:ok, run}, socket) do
    socket.assigns.current_scope
    |> Imports.start_fetch(run, surface: :live_view)
    |> started(assign(socket, :run, run))
  end

  defp fetch(result, socket), do: saved(result, socket)

  defp started({:ok, fetching}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports/#{fetching.id}")}

  # Another request started or moved the run since the page opened.
  defp started({:error, reason}, socket) when reason in [:invalid_transition, :stale],
    do: saved({:error, :not_draft}, socket)

  defp started(error, socket), do: saved(error, socket)

  defp saved({:ok, run}, socket) do
    {:noreply, socket |> assign(:run, run) |> put_flash(:info, gettext("Scope saved."))}
  end

  defp saved({:error, reason}, socket)
       when reason == :invalid_scope or is_struct(reason, Ecto.Changeset) do
    {:noreply, put_flash(socket, :error, gettext("Choose at least one project to import."))}
  end

  # The run has moved on: show the scope it holds, not the refused choice.
  defp saved({:error, :not_draft}, socket) do
    {:noreply,
     socket
     |> show_stored_scope()
     |> put_flash(:error, not_draft_message())}
  end

  defp saved({:error, :workspace_archived}, socket) do
    {:noreply, put_flash(socket, :error, gettext("This workspace is archived."))}
  end

  defp saved({:error, reason}, socket), do: {:noreply, refusal(socket, reason)}

  defp show_stored_scope(socket) do
    %{current_scope: scope, run: run} = socket.assigns

    run =
      case Imports.get_run(scope, run.id) do
        {:ok, stored} -> stored
        {:error, :not_found} -> %{run | scope: %{}}
      end

    chosen = Imports.Scope.chosen(run.scope)

    socket
    |> cancel_async(:details)
    |> assign(run: run, draft?: false, details_loading: false)
    |> assign_chosen(chosen)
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

  # The Connect page's message for a client error, unless it is that page's
  # "could not be tested" fallback (a refused query included).
  defp source_message(reason) do
    message = ConnectionMessages.source_error(reason)
    if message == ConnectionMessages.test_failed(), do: load_failed_message(), else: message
  end

  defp load_failed_message,
    do: gettext("The projects could not be loaded from Jira. Please try again.")

  @doc false
  def not_draft_message,
    do: gettext("This import is past choosing its scope, so its scope can no longer change.")

  @doc false
  # The done-work select's options, as {label, value}.
  def closed_work_options,
    do: Enum.map(Imports.Scope.closed_work_choices(), &{closed_work_label(&1), &1})

  @doc false
  def closed_work_label("none"), do: gettext("None: leave done work in Jira")
  def closed_work_label("recent"), do: gettext("Done in the last 90 days")
  def closed_work_label("all"), do: gettext("All done work")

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
