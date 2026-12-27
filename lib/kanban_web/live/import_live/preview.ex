defmodule KanbanWeb.ImportLive.Preview do
  @moduledoc """
  The **Preview** page (`/imports/:id/preview`) of a fetched Jira import run
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 16.3 and 18): per
  destination board, the tasks Import would write by column and type, the
  goals, a few sample cards (`KanbanWeb.ImportLive.PreviewSamples`), the
  dependency links it would drop, the epics rewritten and left in Jira,
  credential-shaped text found in the issues, and the blocking errors that
  keep **Import** disabled.

  The plan is built by `Kanban.Imports.preview/2` (`Kanban.Imports.Planner`)
  in a task under `Kanban.TaskSupervisor` with `assign_async`, since a large
  run takes a while; the page shows a loading state until it arrives. It is
  built only while the run is fetched, and again when the run's status, its
  mapping (`KanbanWeb.ImportLive.Mapping`) or what is left in Jira
  (`KanbanWeb.ImportLive.Paths`) changes; the fetch's per-page progress
  broadcasts rebuild nothing. While it is built again the page keeps the
  outdated plan, says so and keeps **Import** disabled, and a press that
  was already on its way starts nothing and leaves the build running. A plan
  that cannot be built again is not shown any more.

  Hidden behind the `:jira_import` flag like the other import pages; anyone
  but an org-admin who may import into the destination workspace is
  redirected on mount, and the run is loaded through
  `Kanban.Imports.get_run/2`. Every Jira value is shown escaped.

  **Import** is enabled only when the plan is `importable?`: the run is
  fetched and has no blocking error. Its `"import"` event calls
  `Kanban.Imports.start_import/3`, which builds the plan again on the server
  (a disabled button is only a hint to the browser) before moving the run to
  `importing` and enqueuing one job per board, then opens the run page,
  which shows each board's progress. The plan on the page is passed along, and
  when the new one differs nothing starts: the page says so and shows it, so
  Import never writes a plan nobody saw. A second Import, from another tab,
  finds the run already moved and opens the run page too.

  **Link to Jira only**, off unless ticked, leaves every file of the import in
  Jira. Its `"choose_files"` event stores the choice on the run at once
  (`Kanban.Imports.choose_files/4`), so Import reads it from there and it is
  still ticked when the page is opened again. A page open in another tab shows
  the new choice at once.
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias Kanban.Imports.Mapping
  alias Kanban.Imports.RestrictedOptIn
  alias KanbanWeb.ImportLive.PreviewSamples
  alias KanbanWeb.ImportLive.Refusal
  alias KanbanWeb.ImportLive.RunUpdates

  # What the plan's task builds, all assigned together.
  @plan_keys [:plan, :built_from, :source_site]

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
         {:ok, run} <- load(socket, id) do
      {:ok, show_run(socket, run)}
    else
      _missing -> {:ok, missing(socket)}
    end
  end

  defp mount_state(socket, not_admin, _params), do: {:ok, Refusal.to_imports(socket, not_admin)}

  # Subscribed before the run is read, so a change made in between still
  # reaches the page. subscribe_run/2 checks the scope itself.
  defp load(socket, id) do
    scope = socket.assigns.current_scope
    if connected?(socket), do: Imports.subscribe_run(scope, id)
    Imports.get_run(scope, id)
  end

  defp show_run(socket, run) do
    socket
    |> assign(page_title: gettext("Preview"), run: run)
    |> load_plan()
  end

  # A plan is built only for a fetched run: until then staging is still
  # filling and Import cannot be pressed, and once Import is pressed the
  # plan no longer applies. A build still running is stopped first, so a
  # page never runs two at once.
  defp load_plan(%{assigns: %{run: %{status: :fetched, id: id}}} = socket) do
    scope = socket.assigns.current_scope

    socket
    |> cancel_async(@plan_keys)
    |> assign_async(@plan_keys, fn -> async_plan(Imports.preview(scope, id)) end,
      supervisor: Kanban.TaskSupervisor
    )
  end

  defp load_plan(socket),
    do: socket |> cancel_async(@plan_keys) |> assign(plan: nil, built_from: nil, source_site: nil)

  defp async_plan({:ok, %{run: run, plan: plan, source_site: site}}),
    do: {:ok, %{plan: plan, built_from: plan_choices(run), source_site: site}}

  defp async_plan({:error, reason}), do: {:error, reason}

  # Pressed before the page heard that its plan is outdated. Refusing it through
  # start_import/3 would only start the build again.
  @impl true
  def handle_event("import", _params, %{assigns: %{plan: %{loading: loading}}} = socket)
      when loading != nil do
    {:noreply,
     put_flash(
       socket,
       :error,
       gettext(
         "Nothing was imported: the new preview is still being built. Look at it once it is here, then press Import."
       )
     )}
  end

  def handle_event("import", _params, socket) do
    %{current_scope: scope, run: run, plan: plan, built_from: built_from} = socket.assigns
    choices = built_from && built_from.result
    shown = %{plan: plan && plan.result, mapping_version: choices && choices.mapping_version}

    scope
    |> Imports.start_import(run, surface: :live_view, shown: shown)
    |> imported(socket)
  end

  def handle_event("choose_files", params, socket) do
    choice = if params["link_only"] == "true", do: :link_only, else: :copy

    socket.assigns.current_scope
    |> Imports.choose_files(socket.assigns.run, choice, surface: :live_view)
    |> chosen(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # The stored run can carry a mapping saved since this page read it.
  defp chosen({:ok, _run}, socket), do: {:noreply, refresh(socket)}
  defp chosen({:error, :not_fetched}, socket), do: imported({:error, :stale}, socket)

  # Opened again, so that the box shows what is stored.
  defp chosen({:error, :workspace_archived} = error, socket) do
    {:noreply, socket} = imported(error, socket)
    {:noreply, push_navigate(socket, to: ~p"/imports/#{socket.assigns.run.id}/preview")}
  end

  defp chosen(error, socket), do: imported(error, socket)

  defp imported({:ok, run}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports/#{run.id}")}

  # Another tab pressed Import first, or the run moved on: show where it is.
  defp imported({:error, reason}, socket) when reason in [:stale, :invalid_transition] do
    {:noreply,
     socket
     |> put_flash(:info, gettext("This import has already started."))
     |> push_navigate(to: ~p"/imports/#{socket.assigns.run.id}")}
  end

  # The plan changed since the page built it: build it again.
  defp imported({:error, :not_importable}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("This import cannot start yet. Fix what the preview lists."))
     |> load_plan()}
  end

  defp imported({:error, :plan_changed}, socket) do
    {:noreply,
     socket
     |> put_flash(
       :error,
       gettext(
         "Nothing was imported: the import has changed since this preview was built. Look at the new preview, then press Import again."
       )
     )
     |> load_plan()}
  end

  defp imported({:error, :workspace_archived}, socket),
    do: {:noreply, put_flash(socket, :error, gettext("This workspace is archived."))}

  defp imported({:error, :forbidden}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can import."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp imported({:error, {:plan_required, :imports}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp imported({:error, _hidden}, socket),
    do: {:noreply, refuse_hidden(socket)}

  # The run's status changed, or a choice about the fetched run. The fetch
  # broadcasts after every staged page too, which changes nothing here.
  @impl true
  def handle_info(
        {:import_run_updated, %{id: id, status: status}},
        %{assigns: %{run: %{id: id, status: current}}} = socket
      )
      when status != current or current == :fetched,
      do: {:noreply, refresh(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # The run is read again, so access is checked again.
  defp refresh(%{assigns: %{current_scope: scope, run: %{id: id}}} = socket) do
    RunUpdates.drop_waiting(id)

    case Imports.get_run(scope, id) do
      {:ok, run} -> socket |> assign(:run, run) |> refresh_plan()
      {:error, :not_found} -> missing_navigate(socket)
    end
  end

  # The choice about the files leaves the plan as it is; a new mapping changes
  # it, and so do what is left in Jira and what the agent may have.
  defp refresh_plan(%{assigns: %{run: %{status: :fetched} = run}} = socket) do
    if built_from?(socket.assigns.built_from, plan_choices(run)),
      do: socket,
      else: load_plan(socket)
  end

  defp refresh_plan(socket), do: load_plan(socket)

  # Compared with the run the plan was built from, not the one the page read
  # last: a choice made and put back meanwhile looks unchanged to the page. What
  # a build still running has read is not known, so it is started again, and so is
  # one that failed, which still holds what the plan before it was built from.
  defp built_from?(%{loading: nil, failed: nil, result: choices}, choices), do: true
  defp built_from?(_built_from, _choices), do: false

  defp plan_choices(run) do
    %{
      mapping_version: run.mapping_version,
      left_in_jira: Imports.left_choices(run),
      restricted_rewrite: RestrictedOptIn.rewrite_keys(run)
    }
  end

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

  # -- helpers for the template ---------------------------------------------------

  defp columns, do: Mapping.columns()

  # assign_async keeps the last plan when a later build fails. It is outdated,
  # so the page shows the failure in its place.
  defp current_plan(%{failed: failed} = plan) when failed != nil, do: %{plan | ok?: false}
  defp current_plan(plan), do: plan

  defp group_name(%{epic_key: nil, project: project}),
    do: gettext("%{project}: issues with no epic", project: project)

  defp group_name(%{epic_key: key}), do: key

  defp issue_count(count), do: pngettext("Jira", "%{count} issue", "%{count} issues", count)

  defp reason_label(:not_imported), do: gettext("the other issue is not imported")
  defp reason_label(:not_a_task), do: gettext("a goal or initiative cannot be a dependency")
  defp reason_label(:not_written), do: gettext("the other issue cannot be written")
  defp reason_label(:other_board), do: gettext("the issues land on different boards")
  defp reason_label(:self), do: gettext("the issue blocks itself")
  defp reason_label(:cycle), do: gettext("removed to break a cycle")

  defp link_text(%{blocker_key: blocker, blocked_key: blocked, blocker_id: blocker_id} = link),
    do:
      gettext("%{blocker} blocks %{blocked}",
        blocker: blocker || blocker_id,
        blocked: blocked || link.blocked_id
      )

  defp credential_text(%{key: key, field: :title}),
    do: gettext("%{key}: the title looks like it holds a credential.", key: key)

  defp credential_text(%{key: key, field: :description}),
    do: gettext("%{key}: the description looks like it holds a credential.", key: key)

  defp credential_text(%{key: key, field: :comments}),
    do: gettext("%{key}: a comment looks like it holds a credential.", key: key)

  defp credential_text(%{key: key, field: :labels}),
    do: gettext("%{key}: a label looks like it holds a credential.", key: key)

  defp credential_text(%{key: key, field: :custom, name: name}),
    do:
      gettext("%{key}: the field %{field} looks like it holds a credential.",
        key: key,
        field: name
      )

  # Only an issue to rewrite: something else its bundle would send.
  defp credential_text(%{key: key, field: :other}),
    do:
      gettext("%{key}: a file name or another field looks like it holds a credential.", key: key)

  defp error_text(%{code: :undecodable, key: key}),
    do: gettext("%{key} could not be read from the fetched data. Fetch again.", key: key)

  defp error_text(%{code: :invalid, key: key, field: nil}),
    do: gettext("%{key} cannot be written as a task.", key: key)

  defp error_text(%{code: :invalid, key: key, field: field}),
    do:
      gettext("%{key} cannot be written as a task: %{field} is refused.", key: key, field: field)

  defp error_text(%{code: :nothing_to_import}),
    do:
      gettext(
        "Nothing would be imported or rewritten: every epic is left in Jira or nothing was fetched."
      )

  defp all_errors(plan),
    do: plan.blocking_errors ++ Enum.flat_map(plan.boards, & &1.blocking_errors)

  defp board_dom_id(project), do: KanbanWeb.ImportLive.Paths.dom_id(project)
end
