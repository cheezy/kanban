defmodule KanbanWeb.ImportLive.Mapping do
  @moduledoc """
  The **Mapping** page (`/imports/:id/mapping`) of a fetched Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 10, 11.4 and 11.5): the
  column each status goes to, what each issue type and priority becomes, whether
  stories with sub-tasks become goals, and the names, colours and merges of the
  labels.

  Hidden behind the `:jira_import` flag like the other import pages; anyone but
  an org-admin who may import into the destination workspace is redirected on
  mount, and the run is loaded through `Kanban.Imports.get_run/2`.

  The lists come from the staged issues (`Kanban.Imports.load_mapping/2`), read in
  a task under `Kanban.TaskSupervisor`, since a large run takes a while; only the
  lists are kept. Every save goes through `Kanban.Imports.save_mapping/5`, which
  reads the role again and checks the change against the staged issues, so what
  the browser offers is only a hint. A refusal says why and keeps what was
  picked.

  Each save names the mapping version the page shows. When the mapping is changed
  on another page, this one loads it, unless something here is not saved yet:
  then it says so and leaves the picks alone, and a save is refused until the new
  mapping is loaded. A save that arrives while the lists are read again is not
  made, and the page says that too; what was picked then is kept. Once the run
  leaves `fetched` the page says why the mapping can no longer be changed, and
  whether picks were dropped. Leaving a label that is being edited, for another
  tab, label or search, drops the edit and says so.

  The run is loaded again, and with it the caller's rights, before the page sends
  Jira names the browser may not have: on a search, an edit and another tab.

  The tabs are in the address (`?tab=`), one form at a time.
  `KanbanWeb.ImportLive.MappingForm` reads the forms,
  `KanbanWeb.ImportLive.MappingParts` renders them and
  `KanbanWeb.ImportLive.MappingMessages` holds the words. The People tab, where
  unmatched people are invited, changes nothing of the mapping and keeps its own
  state (`KanbanWeb.ImportLive.MappingPeople`).
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias KanbanWeb.ImportLive.MappingForm
  alias KanbanWeb.ImportLive.MappingMessages
  alias KanbanWeb.ImportLive.MappingParts
  alias KanbanWeb.ImportLive.MappingPeople
  alias KanbanWeb.ImportLive.MappingPeopleParts
  alias KanbanWeb.ImportLive.Refusal

  # The most labels shown at once. The search finds the others.
  @label_limit 50

  # The tabs with a table to pick in, saved as one form.
  @tables [:status, :types, :priority]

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
    with {:ok, id} <- KanbanWeb.ImportLive.Scope.parse_id(params["id"]),
         {:ok, run} <- open_run(socket, id) do
      {:ok, show_run(socket, run)}
    else
      _missing -> {:ok, missing(socket)}
    end
  end

  defp mount_state(socket, not_admin, _params), do: {:ok, Refusal.to_imports(socket, not_admin)}

  # Subscribed before the run is read, so a change made in between still
  # reaches the page. subscribe_run/2 checks the scope itself.
  defp open_run(socket, id) do
    scope = socket.assigns.current_scope
    if connected?(socket), do: Imports.subscribe_run(scope, id)
    Imports.get_run(scope, id)
  end

  defp show_run(socket, run) do
    socket
    |> assign(
      page_title: gettext("Mapping"),
      run: run,
      tab: :status,
      overview: nil,
      version: run.mapping_version,
      drafts: %{},
      query: "",
      labels: [],
      found: 0
    )
    |> MappingPeople.init()
    |> close_editor()
    |> load()
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = socket |> assign(:tab, MappingForm.tab(params["tab"])) |> leave_editor()

    {:noreply,
     if(socket.assigns.overview,
       do: with_rights(socket, &MappingPeople.open/1),
       else: MappingPeople.open(socket)
     )}
  end

  # Runs `show` on the socket when the caller may still see the run. The lists
  # are in memory, so nothing else would notice that they no longer may.
  defp with_rights(socket, show) do
    case Imports.get_run(socket.assigns.current_scope, socket.assigns.run.id) do
      {:ok, _run} -> show.(socket)
      {:error, :not_found} -> socket |> forget() |> missing_navigate()
    end
  end

  defp forget(socket), do: assign(socket, overview: nil, labels: [], people: nil)

  # A load still running is stopped first, so a page never runs two at once.
  defp load(%{assigns: %{run: %{status: :fetched, id: id}}} = socket) do
    scope = socket.assigns.current_scope

    socket
    |> assign(loading?: true, failed?: false, changed_elsewhere?: false)
    |> cancel_async(:overview)
    |> start_async(:overview, fn -> Imports.load_mapping(scope, id) end,
      supervisor: Kanban.TaskSupervisor
    )
  end

  defp load(socket) do
    socket
    |> cancel_async(:overview)
    |> forget()
    |> assign(drafts: %{}, loading?: false, failed?: false, changed_elsewhere?: false)
    |> close_editor()
  end

  @impl true
  def handle_async(:overview, {:ok, {:ok, %{run: run, overview: nil}}}, socket),
    do: {:noreply, socket |> assign(:run, run) |> settled()}

  def handle_async(:overview, {:ok, {:ok, %{run: run, overview: overview}}}, socket) do
    {:noreply,
     socket
     |> assign(run: run, overview: overview, loading?: false)
     |> assign_version(run.mapping_version)
     |> assign_labels()}
  end

  def handle_async(:overview, {:ok, {:error, :not_found}}, socket),
    do: {:noreply, missing_navigate(socket)}

  # Stopped by load/1.
  def handle_async(:overview, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:overview, {:exit, _reason}, socket),
    do: {:noreply, assign(socket, overview: nil, loading?: false, failed?: true)}

  def handle_async(:people, {:ok, {:ok, view}}, socket),
    do: {:noreply, MappingPeople.loaded(view, socket)}

  def handle_async(:people, {:ok, {:error, :not_found}}, socket),
    do: {:noreply, socket |> forget() |> missing_navigate()}

  def handle_async(:people, {:exit, _reason}, socket),
    do: {:noreply, MappingPeople.failed(socket)}

  # Picks stay on the version they were made on, so when the mapping was changed
  # elsewhere while the lists were read, saving them is refused.
  defp assign_version(%{assigns: %{version: shown}} = socket, version) do
    if version != shown and unsaved?(socket.assigns),
      do: assign(socket, :changed_elsewhere?, true),
      else: assign(socket, :version, version)
  end

  defp assign_labels(%{assigns: %{overview: %{labels: labels}, query: query}} = socket) do
    {shown, found} = MappingForm.search(labels, query, @label_limit)
    assign(socket, labels: shown, found: found)
  end

  # Nothing can be changed while the lists are missing or being read again.
  @impl true
  def handle_event(_event, _params, %{assigns: %{overview: nil}} = socket),
    do: {:noreply, socket}

  # Inviting changes nothing of the mapping, so it does not wait for the lists.
  def handle_event("invite", params, %{assigns: %{tab: :people}} = socket) do
    case MappingPeople.invite(params["id"], socket) do
      {:ok, socket} -> {:noreply, socket}
      {:error, reason, socket} -> not_invited(reason, socket)
    end
  end

  def handle_event("search_people", params, %{assigns: %{tab: :people}} = socket),
    do: {:noreply, with_rights(socket, &MappingPeople.search(params, &1))}

  # A search only looks, so it does not wait either. The labels are searched
  # again once the new lists are there.
  def handle_event("search", params, socket) do
    socket = socket |> assign(:query, MappingForm.query(params, "search")) |> leave_editor()
    {:noreply, with_rights(socket, &assign_labels/1)}
  end

  def handle_event(event, params, %{assigns: %{loading?: true}} = socket),
    do: {:noreply, not_saved(event, params, socket)}

  def handle_event("reload", _params, socket), do: {:noreply, start_over(socket)}

  def handle_event(event, params, %{assigns: %{tab: :labels}} = socket),
    do: handle_label(event, params, socket)

  # The People tab has no table to pick in or save.
  def handle_event(_event, _params, %{assigns: %{tab: :people}} = socket), do: {:noreply, socket}

  # Picks from a form of an older version would undo what was saved since.
  def handle_event("change", %{"mapping" => %{} = params}, socket) do
    if MappingForm.version(params) == socket.assigns.version,
      do: {:noreply, put_drafts(socket, params)},
      else: {:noreply, socket}
  end

  def handle_event("save", %{"mapping" => %{} = params}, socket) do
    %{tab: tab, overview: overview} = socket.assigns
    socket = put_drafts(socket, params)

    case MappingForm.change(tab, params, overview) do
      {:ok, change} -> save(socket, MappingForm.version(params), change)
      :error -> saved({:error, {:refused, [:unknown_value]}}, socket)
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # A click that crossed the start of a load. The picks of a table are kept, to
  # be saved once the lists are back; a form of an older version was sent twice,
  # and its first save is why the lists are being read.
  defp not_saved(event, %{"mapping" => %{} = params}, %{assigns: %{tab: tab}} = socket)
       when event in ["save", "change"] and tab in @tables do
    if MappingForm.version(params) == socket.assigns.version,
      do: socket |> put_drafts(params) |> kept(event),
      else: socket
  end

  defp not_saved("separate_label", _params, socket), do: put_not_saved(socket)
  defp not_saved(_event, _params, socket), do: socket

  # Picking asks for no save. The page marks the pick as not saved, and says so
  # once the lists are back if the mapping was changed elsewhere.
  defp kept(socket, "save"),
    do: if(unsaved?(socket.assigns), do: put_not_saved(socket), else: socket)

  defp kept(socket, "change"), do: socket

  defp put_not_saved(socket) do
    put_flash(
      socket,
      :error,
      gettext("The mapping was being read again, so your last change may not be saved. Check it.")
    )
  end

  defp handle_label("edit_label", params, socket) do
    case MappingForm.label(params["id"], socket.assigns.overview) do
      %{into: nil} = label -> {:noreply, with_rights(socket, &open_editor(&1, label))}
      _merged_or_gone -> {:noreply, socket}
    end
  end

  defp handle_label("cancel_label", _params, socket), do: {:noreply, close_editor(socket)}

  defp handle_label("change_label", params, %{assigns: %{editing: id}} = socket)
       when is_binary(id) do
    form = params["label"] |> MappingForm.label_params() |> label_form()
    {:noreply, assign(socket, label_form: form, merge_into: nil, errors: [])}
  end

  defp handle_label("save_label", params, %{assigns: %{editing: id}} = socket)
       when is_binary(id) do
    label = MappingForm.label_params(params["label"])

    socket
    |> assign(:label_form, label_form(label))
    |> save_label(id, &{:label, &1.key, label})
  end

  defp handle_label("merge_label", _params, %{assigns: %{editing: id, merge_into: into}} = socket)
       when is_binary(id) and is_map(into),
       do: save_label(socket, id, &{:merge_label, &1.key, into.key})

  # An open editor is about another label: a refusal here must not offer to merge
  # that one.
  defp handle_label("separate_label", params, socket),
    do: socket |> leave_editor() |> save_label(params["id"], &{:separate_label, &1.key})

  defp handle_label(_event, _params, socket), do: {:noreply, socket}

  defp save_label(socket, id, change) do
    case MappingForm.label(id, socket.assigns.overview) do
      nil -> saved({:error, {:refused, [:unknown_value]}}, socket)
      label -> save(socket, socket.assigns.version, change.(label))
    end
  end

  defp save(socket, version, change) do
    %{current_scope: scope, run: run} = socket.assigns

    scope
    |> Imports.save_mapping(run, version, change, surface: :live_view)
    |> saved(socket)
  end

  # The save was made on the version shown, so the picks on the other tabs are
  # good for the version it made.
  defp saved({:ok, run}, socket) do
    drafts = Map.delete(socket.assigns.drafts, socket.assigns.tab)

    {:noreply,
     socket
     |> assign(run: run, version: run.mapping_version, drafts: drafts)
     |> close_editor()
     |> put_flash(:info, gettext("Mapping saved."))
     |> load()}
  end

  defp saved({:error, {:refused, reasons}}, socket) do
    hidden = MappingForm.hidden_names(socket.assigns.overview)

    {:noreply,
     assign(socket,
       errors: Enum.map(reasons, &MappingMessages.reason(&1, hidden)),
       merge_into: merge_target(reasons, socket.assigns)
     )}
  end

  defp saved({:error, :mapping_changed}, socket) do
    {:noreply,
     socket
     |> put_flash(
       :error,
       gettext("The mapping was changed on another page. It is shown here now: change it again.")
     )
     |> start_over()}
  end

  # The run has moved on: show it as it is now.
  defp saved({:error, reason}, socket) when reason in [:not_fetched, :stale] do
    message =
      if unsaved?(socket.assigns),
        do: dropped_message(),
        else: gettext("The mapping can no longer be changed.")

    socket = put_flash(socket, :error, message)

    case Imports.get_run(socket.assigns.current_scope, socket.assigns.run.id) do
      {:ok, run} -> {:noreply, socket |> assign(:run, run) |> start_over()}
      {:error, :not_found} -> {:noreply, missing_navigate(socket)}
    end
  end

  defp saved({:error, :workspace_archived}, socket),
    do: {:noreply, put_flash(socket, :error, gettext("This workspace is archived."))}

  defp saved({:error, :forbidden}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can change the mapping."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp saved({:error, {:plan_required, :imports}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp saved({:error, _hidden}, socket), do: {:noreply, refuse_hidden(socket)}

  # The page reacts as to a refused save, with words about the invitation.
  defp not_invited(reason, socket) when reason in [:forbidden, :not_fetched, :stale] do
    message =
      if reason != :forbidden and unsaved?(socket.assigns),
        do: MappingMessages.not_invited_and_dropped(),
        else: MappingMessages.not_invited(reason)

    {:noreply, socket} = saved({:error, reason}, socket)
    {:noreply, put_flash(socket, :error, message)}
  end

  defp not_invited(reason, socket), do: saved({:error, reason}, socket)

  # The label that already has the name, so the page can offer to merge into it.
  defp merge_target(reasons, %{editing: id, overview: overview}) when is_binary(id) do
    Enum.find_value(reasons, fn
      {:label_taken, _name, key, _other} -> Enum.find(overview.labels, &(&1.key == key))
      _other -> nil
    end)
  end

  defp merge_target(_reasons, _assigns), do: nil

  # The run is read again, so access is checked again.
  @impl true
  def handle_info({:import_run_updated, %{id: id}}, %{assigns: %{run: %{id: id}}} = socket) do
    case Imports.get_run(socket.assigns.current_scope, id) do
      {:ok, run} -> {:noreply, run_updated(assign(socket, :run, run), socket.assigns.run)}
      {:error, :not_found} -> {:noreply, missing_navigate(socket)}
    end
  end

  def handle_info(:refresh_people, socket), do: {:noreply, MappingPeople.refresh(socket)}
  def handle_info(_message, socket), do: {:noreply, socket}

  defp run_updated(%{assigns: %{run: run}} = socket, shown) do
    cond do
      # The People tab of a run that was still being fetched had nobody to load.
      run.status != shown.status -> socket |> settled() |> MappingPeople.open()
      # Somebody was invited, or an invitation was sent.
      run.mapping_version == shown.mapping_version -> MappingPeople.open(socket)
      true -> mapping_changed(socket)
    end
  end

  # assign_version/2 decides about the picks once the lists are read.
  defp mapping_changed(%{assigns: assigns} = socket) do
    if unsaved?(assigns) and not assigns.loading?,
      do: assign(socket, :changed_elsewhere?, true),
      else: load(socket)
  end

  defp unsaved?(%{editing: editing, drafts: drafts}),
    do: editing != nil or Enum.any?(drafts, fn {_tab, picks} -> picks != %{} end)

  # The run has another status now, so what was not saved is dropped.
  defp settled(%{assigns: assigns} = socket) do
    if unsaved?(assigns),
      do: socket |> put_flash(:error, dropped_message()) |> start_over(),
      else: start_over(socket)
  end

  defp dropped_message do
    gettext("The mapping can no longer be changed. What you had not saved here was dropped.")
  end

  # Drops what is not saved and reads the lists again.
  defp start_over(socket), do: socket |> assign(:drafts, %{}) |> close_editor() |> load()

  defp put_drafts(socket, params) do
    %{tab: tab, overview: overview, drafts: drafts} = socket.assigns

    assign(socket,
      drafts: Map.put(drafts, tab, MappingForm.drafts(tab, params, overview)),
      errors: []
    )
  end

  defp open_editor(socket, label) do
    socket
    |> leave_editor()
    |> assign(editing: label.id, label_form: label |> MappingForm.label_values() |> label_form())
  end

  # Closes the editor from elsewhere on the page. Cancel closes it too, but
  # says itself that what was typed goes.
  defp leave_editor(%{assigns: %{editing: id, label_form: form, overview: overview}} = socket) do
    socket = close_editor(socket)

    if is_binary(id) and MappingForm.label_edited?(id, form.params, overview),
      do: put_flash(socket, :error, gettext("Your label change was not saved.")),
      else: socket
  end

  defp close_editor(socket),
    do: assign(socket, editing: nil, label_form: label_form(), merge_into: nil, errors: [])

  defp label_form(label \\ %{name: "", color: "gray"}),
    do: to_form(%{"name" => label.name, "color" => label.color}, as: :label)

  defp missing(socket) do
    socket
    |> put_flash(:error, gettext("That import no longer exists."))
    |> redirect(to: ~p"/imports")
  end

  defp missing_navigate(socket) do
    socket
    |> put_flash(:error, gettext("That import no longer exists."))
    |> push_navigate(to: ~p"/imports")
  end

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end
end
