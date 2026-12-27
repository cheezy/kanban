defmodule KanbanWeb.ImportLive.Paths do
  @moduledoc """
  The **Rewrite or import** page (`/imports/:id/paths`) of a fetched Jira
  import run (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 6A.2, 6A.3
  and 18).

  One row per epic and one per project's issues with no epic, as
  `Kanban.Imports.Rewrite.Split` splits the run's staged items, with the
  not-started, started and done counts and what will happen to the row. Until
  Import is pressed, a row also says how thin its issues to rewrite are in
  Jira (`Kanban.Imports.Rewrite.Signals`): counts only, never their text.
  Not-started work is rewritten, not imported field by field, except a
  sub-task of a started story; an org-admin may instead choose **Leave in Jira** for a row, with a required
  reason, after a confirmation that names the not-started issues staying in
  Jira. The choice, who made it and when are stored in the run's `options`
  (`Kanban.Imports.leave_in_jira/5`) and can be put back
  (`Kanban.Imports.undo_leave/4`) until Import is pressed. The files of the
  issues to rewrite are copied after Import
  (`Kanban.Imports.Rewrite.FileCopy`), as a note on the page says; the choice
  to leave them in Jira is on the Preview page.

  Restricted issues that have not started are kept from the agent until an
  org-admin lets it have them, after a confirmation that says where their text
  goes (`KanbanWeb.ImportLive.PathsRestricted`,
  `Kanban.Imports.allow_restricted_rewrite/4`); that can be taken back until
  Import is pressed. The confirmation covers the issues it lists, so when they
  have changed it says so and asks again.

  Hidden behind the `:jira_import` flag like the other import pages. Anyone
  but an org-admin who may import into the destination workspace is
  redirected on mount, and the run is loaded through
  `Kanban.Imports.list_paths/2`, scoped to that workspace. The confirmation
  is held on the server: the row comes from the rows the page loaded, never
  from the browser's word, and confirming re-reads the user and the role, so
  someone demoted while the confirmation was open is refused. Once the run
  leaves `fetched` the page shows the rows read-only.
  """
  use KanbanWeb, :live_view

  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Rewrite.Signals
  alias KanbanWeb.ImportLive.PathsRestricted
  alias KanbanWeb.ImportLive.Refusal
  alias KanbanWeb.ImportLive.RewriteList
  alias KanbanWeb.ImportLive.RunUpdates
  alias KanbanWeb.ImportLive.ScopeMessages

  # The confirmation names at most this many issues, then "and N more".
  @confirm_list_max 50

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
         {:ok, paths} <- load(socket, id) do
      {:ok, show_paths(socket, paths)}
    else
      _missing -> {:ok, missing(socket)}
    end
  end

  defp mount_state(socket, not_admin, _params), do: {:ok, Refusal.to_imports(socket, not_admin)}

  # Subscribed before the rows are read, so a change made in between still
  # reaches the page. subscribe_run/2 checks the scope itself.
  defp load(socket, id) do
    scope = socket.assigns.current_scope
    if connected?(socket), do: Imports.subscribe_run(scope, id)
    Imports.list_paths(scope, id)
  end

  defp show_paths(socket, paths) do
    socket
    |> assign(:page_title, gettext("Rewrite or import"))
    |> close_confirmation()
    |> assign_paths(paths)
  end

  defp assign_paths(socket, %{run: run, rows: rows, signals: signals, restricted: restricted}) do
    socket
    |> assign(run: run, rows: rows, signals: signals, editable?: run.status == :fetched)
    |> assign_restricted(restricted)
    |> keep_confirming()
  end

  # Its confirmation stays open only while there is something to confirm, and
  # says when that is no longer what it opened with.
  defp assign_restricted(%{assigns: assigns} = socket, restricted) do
    confirming? = assigns.confirming_restricted? and assigns.editable? and restricted.held != []

    assign(socket,
      restricted: restricted,
      confirming_restricted?: confirming?,
      restricted_changed?:
        confirming? and
          (assigns.restricted_changed? or assigns.restricted.held != restricted.held)
    )
  end

  # A confirmation stays open only while its row can still be left.
  defp keep_confirming(%{assigns: %{confirming: %{id: id}}} = socket) do
    case find_leavable(socket, id) do
      {:ok, row} -> assign_confirming(socket, row)
      :error -> close_confirmation(socket)
    end
  end

  defp keep_confirming(socket), do: socket

  @impl true
  def handle_event("confirm_leave", %{"group" => group}, socket) when is_binary(group) do
    case find_leavable(socket, group) do
      {:ok, row} ->
        {:noreply,
         socket
         |> assign(leave_error: nil, leave_form: leave_form())
         |> assign_confirming(row)}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("cancel_leave", _params, socket), do: {:noreply, close_confirmation(socket)}

  def handle_event("leave", params, %{assigns: %{confirming: %{id: group}}} = socket) do
    reason = submitted_reason(params)
    %{current_scope: scope, run: run} = socket.assigns

    scope
    |> Imports.leave_in_jira(run, group, reason, surface: :live_view)
    |> saved(
      socket,
      gettext("Left in Jira. The issues that were to be rewritten will not be imported."),
      reason
    )
  end

  def handle_event("put_back", %{"group" => group}, %{assigns: %{editable?: true}} = socket)
      when is_binary(group) do
    %{current_scope: scope, run: run} = socket.assigns

    scope
    |> Imports.undo_leave(run, group, surface: :live_view)
    |> saved(socket, gettext("Put back. The issues left in Jira will be rewritten."), nil)
  end

  def handle_event(
        "confirm_restricted",
        _params,
        %{assigns: %{editable?: true, restricted: %{held: [_ | _]}}} = socket
      ),
      do: {:noreply, assign(socket, :confirming_restricted?, true)}

  def handle_event("cancel_restricted", _params, socket),
    do: {:noreply, close_confirmation(socket)}

  def handle_event("allow_restricted", _params, %{assigns: assigns} = socket)
      when assigns.confirming_restricted? do
    assigns.current_scope
    |> Imports.allow_restricted_rewrite(assigns.run, assigns.restricted.held, surface: :live_view)
    |> saved(socket, gettext("Restricted issues will be rewritten."), nil)
  end

  def handle_event("keep_restricted_out", _params, %{assigns: %{editable?: true}} = socket) do
    socket.assigns.current_scope
    |> Imports.keep_restricted_out(socket.assigns.run, surface: :live_view)
    |> saved(socket, gettext("Restricted issues are kept away from the agent."), nil)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info({:import_run_updated, %{id: id}}, %{assigns: %{run: %{id: id}}} = socket),
    do: {:noreply, reload(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  defp saved({:ok, _run}, socket, message, _reason) do
    {:noreply, socket |> close_confirmation() |> put_flash(:info, message) |> reload()}
  end

  defp saved({:error, reason}, socket, _message, typed)
       when reason in [:reason_required, :reason_too_long] do
    {:noreply,
     assign(socket,
       leave_error: reason_error(reason),
       leave_form: leave_form(typed)
     )}
  end

  defp saved({:error, :forbidden}, socket, _message, _reason) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Only an org-admin can choose what is rewritten."))
     |> push_navigate(to: ~p"/imports")}
  end

  defp saved({:error, {:plan_required, :imports}}, socket, _message, _reason),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # Other issues are held now than the confirmation listed: it stays open with
  # the new list.
  defp saved({:error, :unconfirmed}, socket, _message, _reason),
    do: {:noreply, socket |> assign(:restricted_changed?, true) |> reload()}

  defp saved({:error, :not_recorded}, socket, _message, _reason) do
    {:noreply, socket |> close_confirmation() |> put_flash(:error, ScopeMessages.not_recorded())}
  end

  # The run or the row has moved on: show it as it is now.
  defp saved({:error, reason}, socket, _message, _reason)
       when reason in [
              :not_fetched,
              :stale,
              :unknown_group,
              :nothing_restricted,
              :workspace_archived
            ] do
    {:noreply,
     socket
     |> close_confirmation()
     |> put_flash(:error, gettext("This choice can no longer be changed."))
     |> reload()}
  end

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp saved({:error, _hidden}, socket, _message, _reason), do: {:noreply, refuse_hidden(socket)}

  defp reload(%{assigns: %{current_scope: scope, run: %{id: id}}} = socket) do
    RunUpdates.drop_waiting(id)

    case Imports.list_paths(scope, id) do
      {:ok, paths} -> assign_paths(socket, paths)
      {:error, :not_found} -> missing_navigate(socket)
    end
  end

  defp find_leavable(%{assigns: %{editable?: true, rows: rows}}, group) do
    case Enum.find(rows, &(&1.id == group and &1.leavable?)) do
      nil -> :error
      row -> {:ok, row}
    end
  end

  defp find_leavable(_socket, _group), do: :error

  defp assign_confirming(socket, row) do
    {shown, more} = confirm_keys(row.rewrite)
    assign(socket, confirming: row, confirm_shown: shown, confirm_more: more)
  end

  defp close_confirmation(socket) do
    assign(socket,
      confirming: nil,
      confirming_restricted?: false,
      restricted_changed?: false,
      confirm_shown: [],
      confirm_more: 0,
      leave_error: nil,
      leave_form: leave_form()
    )
  end

  # Only a string is a reason; any other shape from a hand-made event is
  # treated as none, so it is refused and never echoed back into the form.
  defp submitted_reason(%{"leave" => %{"reason" => reason}}) when is_binary(reason), do: reason
  defp submitted_reason(_params), do: nil

  defp leave_form(reason \\ nil), do: to_form(%{"reason" => reason || ""}, as: :leave)

  defp reason_error(:reason_required), do: gettext("Say why this work stays in Jira.")

  defp reason_error(:reason_too_long),
    do: gettext("Keep the reason to %{count} characters or fewer.", count: Paths.reason_max())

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

  @doc false
  def confirm_list_max, do: @confirm_list_max

  @doc """
  The not-started issues the confirmation names: the first
  `confirm_list_max/0` keys, and how many more there are.
  """
  @spec confirm_keys([String.t()]) :: {[String.t()], non_neg_integer()}
  def confirm_keys(keys) when is_list(keys) do
    {shown, rest} = Enum.split(keys, @confirm_list_max)
    {shown, length(rest)}
  end

  @doc """
  The DOM id suffix of a row: its id with anything but letters, digits, `_`
  and `-` replaced by `-` (`no_epic:STRA` becomes `no_epic-STRA`), so it is
  a plain CSS selector. The row id itself still goes in `phx-value-group`.
  """
  @spec dom_id(String.t()) :: String.t()
  def dom_id(id) when is_binary(id), do: String.replace(id, ~r/[^A-Za-z0-9_-]/, "-")

  @doc "The row's name: the epic's key and title, or the project's no-epic group."
  @spec row_name(Paths.row()) :: String.t()
  def row_name(row), do: RewriteList.rewrite_name(row)

  @doc "What will happen to the row."
  @spec path_label(Paths.row()) :: String.t()
  def path_label(%{left_in_jira: %{}, path: :import_and_rewrite}),
    do: gettext("Import started work, leave the rest in Jira")

  def path_label(%{left_in_jira: %{}}), do: gettext("Left in Jira")
  def path_label(%{path: :rewrite}), do: gettext("Rewrite")

  def path_label(%{path: :import_and_rewrite}),
    do: gettext("Import started work, rewrite the rest")

  def path_label(%{path: :import}), do: gettext("Import")

  def path_label(%{path: :closed}),
    do: gettext("Not imported: closed in Jira without being done")

  def path_label(%{path: :held}),
    do: gettext("Not imported: restricted, not sent to the agent")

  @doc """
  The issues a row's signals count. They can be fewer than its not-started
  ones: a not-started sub-task of a started story is imported with it. An epic
  that has only itself to rewrite says so.
  """
  @spec signals_label(Paths.row()) :: String.t()
  def signals_label(row) do
    cond do
      Signals.epic_alone?(row) and row.restricted_held == [] ->
        gettext("The epic has no issues that are not started, so this is about the epic itself:")

      row.left_in_jira ->
        gettext("Of the issues that stay in Jira:")

      true ->
        gettext("Of the issues to rewrite:")
    end
  end

  @doc "How many of the issues `signals_label/1` names have a quality signal."
  @spec signal_text({Signals.signal(), pos_integer()}) :: String.t()
  def signal_text({:thin_description, count}) do
    ngettext(
      "%{count} has no description, or one under %{length} characters",
      "%{count} have no description, or one under %{length} characters",
      count,
      length: Signals.min_description_length()
    )
  end

  def signal_text({:no_acceptance_criteria, count}) do
    ngettext(
      "%{count} has no acceptance criteria in its description",
      "%{count} have no acceptance criteria in their descriptions",
      count
    )
  end

  def signal_text({:stale, count}) do
    ngettext(
      "%{count} has not been updated in Jira for %{days} days or more",
      "%{count} have not been updated in Jira for %{days} days or more",
      count,
      days: Signals.stale_days()
    )
  end

  def signal_text({:no_estimate, count}),
    do: ngettext("%{count} has no estimate", "%{count} have no estimate", count)

  def signal_text({:repeated_title, count}) do
    ngettext(
      "%{count} has nearly the same title as an issue in another epic or group",
      "%{count} have nearly the same title as an issue in another epic or group",
      count
    )
  end

  def signal_text({:many_sub_tasks, count}) do
    ngettext(
      "%{count} has %{limit} sub-tasks or more",
      "%{count} have %{limit} sub-tasks or more",
      count,
      limit: Signals.many_sub_tasks()
    )
  end

  @doc "Who left the row in Jira and when."
  @spec left_by(Paths.left()) :: String.t()
  def left_by(%{by_name: name, at: %DateTime{} = at}) when is_binary(name),
    do: gettext("Left by %{name} on %{time}", name: name, time: format_time(at))

  def left_by(%{at: %DateTime{} = at}),
    do: gettext("Left on %{time}", time: format_time(at))

  def left_by(_left), do: ""

  defp format_time(at), do: KanbanWeb.LocalTime.format(at, :datetime)
end
