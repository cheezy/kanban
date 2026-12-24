defmodule KanbanWeb.ImportLive.Show do
  @moduledoc """
  The run page (`/imports/:id`) of a Jira import
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 4 and 18).

  It shows where the run is: a draft links back to its Scope page; while
  fetching, a progress bar counts the issues fetched against the total Jira
  estimated, updated live from the run's broadcasts
  (`Kanban.Imports.subscribe_run/2`); a fetched run says it is ready; a
  failed run says why from its fixed error code. Once Import is pressed, it
  lists each destination board as waiting, written (with **Open board**) or
  not written (with why, from the board's fixed code), with how many are
  done, updated live as each board's job finishes. **Cancel** stops a draft,
  fetching or fetched run and deletes what it fetched
  (`Kanban.Imports.cancel_run/3`).

  Once boards are written, it lists the run's rewrites
  (`Kanban.Imports.list_rewrites/2`, rendered by
  `KanbanWeb.ImportLive.RewriteList`), reloaded on each run broadcast, with
  the agent command of each `pending` or `drafted` one and **Leave in
  Jira**: a confirmation that names the epic's not-started issues and asks
  for a reason, then `Kanban.Imports.leave_rewrite_in_jira/5`, which re-reads
  the user and the role first.

  Once Import is pressed, it also shows the import report
  (`Kanban.Imports.run_report/2`, rendered by
  `KanbanWeb.ImportLive.ReportSection`), built again on each run broadcast:
  every fetched issue counted once by outcome, the boards, the work left in
  Jira with why, who and when, every Jira file counted once by outcome, and
  the people not matched. **Retry failed files** there copies the files that
  failed again, through `Kanban.Imports.retry_failed_files/3`, which re-reads
  the user and the role first.

  While the run is `imported`, **Undo import** opens a confirmation
  (`KanbanWeb.ImportLive.UndoDialog`, from `Kanban.Imports.undo_preview/2`)
  naming the boards it deletes with their task counts and what has changed
  on them in Stride, asking for the first board's name when anything has;
  then `Kanban.Imports.undo_run/3` re-reads the user and the role and undoes
  it. A run that moves on while the dialog is open closes it.

  Hidden behind the `:jira_import` flag like the other import pages. Anyone
  but an org-admin who may import into the destination workspace is
  redirected on mount, and the run is loaded through
  `Kanban.Imports.get_run/2`, scoped to that workspace, before the page
  subscribes to it. Cancel re-reads the user and the role first. A broadcast
  carries the run's status, progress counts and error code only.
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias KanbanWeb.ImportLive.RewriteList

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
         {:ok, run} <- Imports.get_run(socket.assigns.current_scope, id) do
      {:ok, show_run(socket, run)}
    else
      _missing -> {:ok, missing(socket)}
    end
  end

  defp mount_state(socket, _not_admin, _params) do
    {:ok,
     socket
     |> put_flash(:error, gettext("Imports are run by an org-admin of this Organization."))
     |> redirect(to: ~p"/imports")}
  end

  # Subscribed only once the run is loaded through get_run/2, which decides
  # who may see it.
  defp show_run(socket, run) do
    if connected?(socket), do: Imports.subscribe_run(socket.assigns.current_scope, run.id)

    socket
    |> assign(:page_title, gettext("Jira import"))
    |> assign(:run, run)
    |> assign(rewrites: [], rewrite_groups: %{}, report: nil)
    |> close_leave()
    |> close_undo()
    |> load_lists()
  end

  # Only a run past Import has rewrites. The groups' staging details are
  # kept, so a reload reads staging only when a new group appears.
  defp load_rewrites(%{assigns: %{run: %{status: status}}} = socket)
       when status in [:importing, :imported, :failed] do
    %{current_scope: scope, run: run, rewrite_groups: known} = socket.assigns

    case Imports.list_rewrites(scope, run.id, known) do
      {:ok, %{rewrites: rewrites, groups: groups}} ->
        socket |> assign(rewrites: rewrites, rewrite_groups: groups) |> keep_leaving()

      {:error, :not_found} ->
        socket
    end
  end

  # A run undone in another tab has no rewrites left to show.
  defp load_rewrites(socket),
    do: socket |> assign(rewrites: [], rewrite_groups: %{}) |> close_leave()

  defp load_lists(socket), do: socket |> load_rewrites() |> load_report()

  # Only a run past Import has a report; it is built again on each run
  # broadcast, so it follows the boards as they finish.
  defp load_report(%{assigns: %{run: %{status: status} = run}} = socket)
       when status in [:importing, :imported, :failed] do
    case Imports.run_report(socket.assigns.current_scope, run.id) do
      {:ok, report} -> assign(socket, :report, report)
      {:error, :not_found} -> socket
    end
  end

  defp load_report(socket), do: assign(socket, :report, nil)

  # A rewrite being confirmed that has since moved on closes its dialog.
  defp keep_leaving(%{assigns: %{leaving: %{id: id}}} = socket) do
    case find_open(socket, id) do
      {:ok, rewrite} -> assign(socket, :leaving, rewrite)
      :error -> close_leave(socket)
    end
  end

  defp keep_leaving(socket), do: socket

  defp find_open(socket, id) do
    case Enum.find(socket.assigns.rewrites, &(&1.id == id and RewriteList.open?(&1.status))) do
      nil -> :error
      rewrite -> {:ok, rewrite}
    end
  end

  defp open_leave(socket, rewrite) do
    {shown, more} = KanbanWeb.ImportLive.Paths.confirm_keys(rewrite.not_started)

    assign(socket,
      leaving: rewrite,
      leave_shown: shown,
      leave_more: more,
      leave_error: nil,
      leave_form: leave_form()
    )
  end

  defp close_leave(socket) do
    assign(socket,
      leaving: nil,
      leave_shown: [],
      leave_more: 0,
      leave_error: nil,
      leave_form: leave_form()
    )
  end

  defp leave_form(reason \\ nil), do: to_form(%{"reason" => reason || ""}, as: :leave)

  defp close_undo(socket),
    do: assign(socket, undoing: nil, undo_error: nil, undo_form: undo_form())

  defp undo_form(typed \\ nil), do: to_form(%{"confirm_name" => typed || ""}, as: :undo)

  # A run that has moved on while its Undo dialog is open closes it.
  defp keep_undoing(%{assigns: %{undoing: %{}, run: %{status: :imported}}} = socket), do: socket
  defp keep_undoing(socket), do: close_undo(socket)

  defp missing(socket) do
    socket
    |> put_flash(:error, gettext("That import no longer exists."))
    |> redirect(to: ~p"/imports")
  end

  @impl true
  def handle_event("cancel", _params, socket) do
    socket.assigns.current_scope
    |> Imports.cancel_run(socket.assigns.run, surface: :live_view)
    |> cancelled(socket)
  end

  def handle_event("confirm_leave_rewrite", %{"rewrite" => id}, socket) when is_binary(id) do
    with {id, ""} <- Integer.parse(id),
         {:ok, rewrite} <- find_open(socket, id) do
      {:noreply, open_leave(socket, rewrite)}
    else
      _unknown -> {:noreply, socket}
    end
  end

  def handle_event("cancel_leave_rewrite", _params, socket),
    do: {:noreply, close_leave(socket)}

  def handle_event("leave_rewrite", params, %{assigns: %{leaving: %{id: id}}} = socket) do
    reason = submitted_reason(params)
    %{current_scope: scope, run: run} = socket.assigns

    scope
    |> Imports.leave_rewrite_in_jira(run, id, reason, surface: :live_view)
    |> left(socket, reason)
  end

  def handle_event("confirm_undo", _params, socket) do
    %{current_scope: scope, run: run} = socket.assigns

    case Imports.undo_preview(scope, run) do
      {:ok, preview} -> {:noreply, socket |> close_undo() |> assign(:undoing, preview)}
      {:error, reason} -> undone({:error, reason}, socket, nil)
    end
  end

  def handle_event("cancel_undo", _params, socket), do: {:noreply, close_undo(socket)}

  def handle_event("undo", params, %{assigns: %{undoing: %{}}} = socket) do
    typed = submitted_name(params)
    %{current_scope: scope, run: run} = socket.assigns

    scope
    |> Imports.undo_run(run, surface: :live_view, confirm_name: typed)
    |> undone(socket, typed)
  end

  def handle_event("retry_failed_files", _params, socket) do
    socket.assigns.current_scope
    |> Imports.retry_failed_files(socket.assigns.run, surface: :live_view)
    |> retried(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(
        {:import_run_updated, %{id: id} = update},
        %{assigns: %{run: %{id: id}}} = socket
      ) do
    run = Map.merge(socket.assigns.run, Map.take(update, [:status, :progress, :error]))
    {:noreply, socket |> assign(:run, run) |> keep_undoing() |> load_lists()}
  end

  # A rewrite's bundle is ready once its files are copied, after the import.
  def handle_info({:import_rewrite_updated, _update}, socket), do: {:noreply, load_lists(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp cancelled({:ok, run}, socket) do
    {:noreply,
     socket
     |> assign(:run, run)
     |> put_flash(:info, gettext("Import cancelled. The data it fetched was deleted."))}
  end

  defp cancelled({:error, reason}, socket) when reason in [:invalid_transition, :stale],
    do: moved_on(socket, gettext("This import can no longer be cancelled."))

  defp cancelled({:error, :forbidden}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can cancel an import."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp cancelled({:error, {:plan_required, :imports}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp cancelled({:error, _hidden}, socket), do: {:noreply, refuse_hidden(socket)}

  defp left({:ok, _rewrite}, socket, _reason) do
    {:noreply,
     socket
     |> close_leave()
     |> put_flash(:info, gettext("Left in Jira. Its not-started work will not be imported."))
     |> load_lists()}
  end

  defp left({:error, reason}, socket, typed)
       when reason in [:reason_required, :reason_too_long] do
    {:noreply, assign(socket, leave_error: reason_error(reason), leave_form: leave_form(typed))}
  end

  defp left({:error, :forbidden}, socket, _reason) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can leave an epic in Jira."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp left({:error, {:plan_required, :imports}}, socket, _reason),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The rewrite has moved on, or is not this run's: show it as it is now.
  defp left({:error, reason}, socket, _reason)
       when reason in [:stale, :invalid_transition, :not_found, :invalid_changes] do
    {:noreply,
     socket
     |> close_leave()
     |> put_flash(:error, gettext("This rewrite can no longer be left in Jira."))
     |> load_lists()}
  end

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp left({:error, _hidden}, socket, _reason), do: {:noreply, refuse_hidden(socket)}

  # The boards are gone, and with them the rewrites and the report.
  defp undone({:ok, run}, socket, _typed) do
    {:noreply,
     socket
     |> close_undo()
     |> assign(:run, run)
     |> load_lists()
     |> put_flash(:info, gettext("Import undone. The boards it created were deleted."))}
  end

  # Something changed in Stride since the dialog opened, or the name typed
  # is not the board's: show what is there now and ask again.
  defp undone({:error, :confirmation_required}, socket, typed) do
    %{current_scope: scope, run: run} = socket.assigns

    case Imports.undo_preview(scope, run) do
      {:ok, preview} ->
        {:noreply,
         assign(socket,
           undoing: preview,
           undo_form: undo_form(typed),
           undo_error: gettext("Type the board's name exactly as shown to confirm.")
         )}

      {:error, reason} ->
        undone({:error, reason}, socket, typed)
    end
  end

  defp undone({:error, :legal_hold}, socket, _typed) do
    {:noreply,
     socket
     |> close_undo()
     |> put_flash(
       :error,
       gettext("A board of this import is under a legal hold, so the import cannot be undone.")
     )}
  end

  defp undone({:error, :workspace_archived}, socket, _typed) do
    {:noreply,
     socket |> close_undo() |> put_flash(:error, gettext("This workspace is archived."))}
  end

  defp undone({:error, reason}, socket, _typed) when reason in [:invalid_transition, :stale],
    do: moved_on(socket, gettext("This import can no longer be undone."))

  defp undone({:error, :forbidden}, socket, _typed) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can undo an import."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp undone({:error, {:plan_required, :imports}}, socket, _typed),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The flag is off, the user is gone or disabled, the workspace is out of
  # reach, or (from the preview) the role is gone.
  defp undone({:error, _hidden}, socket, _typed), do: {:noreply, refuse_hidden(socket)}

  # The files tried again now wait to be copied, and the button goes.
  defp retried({:ok, count}, socket) do
    message =
      if count > 0,
        do: ngettext("Trying %{count} file again.", "Trying %{count} files again.", count),
        else: gettext("No failed file can be tried again.")

    {:noreply, socket |> put_flash(:info, message) |> load_lists()}
  end

  defp retried({:error, reason}, socket) when reason in [:invalid_transition, :stale],
    do: moved_on(socket, gettext("The files of this import can no longer be copied."))

  defp retried({:error, :forbidden}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can retry the files of an import."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp retried({:error, {:plan_required, :imports}}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  defp retried({:error, :workspace_archived}, socket),
    do: retried({:error, {:copy_refused, "workspace_archived"}}, socket)

  defp retried({:error, {:copy_refused, code}}, socket),
    do: {:noreply, put_flash(socket, :error, error_message(code))}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp retried({:error, _hidden}, socket), do: {:noreply, refuse_hidden(socket)}

  # The run has moved on, or is gone: show it as it is now, with `message`.
  defp moved_on(socket, message) do
    %{current_scope: scope, run: run} = socket.assigns

    case Imports.get_run(scope, run.id) do
      {:ok, current} ->
        {:noreply,
         socket
         |> close_undo()
         |> assign(:run, current)
         |> put_flash(:error, message)
         |> load_lists()}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That import no longer exists."))
         |> push_navigate(to: ~p"/imports")}
    end
  end

  defp submitted_name(%{"undo" => %{"confirm_name" => name}}) when is_binary(name), do: name
  defp submitted_name(_params), do: nil

  # Only a string is a reason; any other shape from a hand-made event is
  # treated as none, so it is refused and never echoed back into the form.
  defp submitted_reason(%{"leave" => %{"reason" => reason}}) when is_binary(reason), do: reason
  defp submitted_reason(_params), do: nil

  defp reason_error(:reason_required), do: gettext("Say why this work stays in Jira.")

  defp reason_error(:reason_too_long),
    do: gettext("Keep the reason to %{count} characters or fewer.", count: Paths.reason_max())

  @doc false
  def cancellable?(%{status: status}), do: status in [:draft, :fetching, :fetched]

  @doc false
  def undoable?(%{status: status}), do: status == :imported

  @doc false
  def status_label(:draft), do: gettext("Choosing what to import")
  def status_label(:fetching), do: gettext("Fetching from Jira")
  def status_label(:fetched), do: gettext("Fetched")
  def status_label(:importing), do: gettext("Importing")
  def status_label(:imported), do: gettext("Imported")
  def status_label(:failed), do: gettext("Failed")
  def status_label(:cancelled), do: gettext("Cancelled")
  def status_label(:undone), do: gettext("Undone")

  @doc false
  # Why a failed run failed, from its fixed error code.
  def error_message("staging_limit"),
    do:
      gettext(
        "The issues chosen are more than one import can hold. Start a new import and choose less, by project, epic or date."
      )

  def error_message(code) when code in ["unauthorized", "token_missing"],
    do:
      gettext(
        "Jira did not accept the saved API token. Save a new token on the Connect page and start a new import."
      )

  def error_message("forbidden"),
    do: gettext("The Jira account cannot read some of the chosen work.")

  def error_message("invalid_query"),
    do:
      gettext(
        "Jira refused the query for the chosen work. Something chosen may have been deleted or hidden in Jira. Start a new import and check the choice."
      )

  def error_message("connection_missing"),
    do: gettext("This import's Jira connection was deleted. Start a new import.")

  def error_message("not_allowed"),
    do:
      gettext(
        "The person who started this import can no longer import into this workspace. An org-admin can start a new import."
      )

  def error_message("rate_limited"),
    do: gettext("Jira kept asking Stride to slow down. Try again later.")

  def error_message("workspace_archived"), do: gettext("This workspace is archived.")

  def error_message("import_failed"),
    do:
      gettext(
        "No board could be written. The reason for each board is listed below. Start a new import to try again."
      )

  def error_message(_code),
    do: gettext("The fetch from Jira could not finish. Try again with a new import.")

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end
end
