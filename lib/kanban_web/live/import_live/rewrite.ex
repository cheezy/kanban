defmodule KanbanWeb.ImportLive.Rewrite do
  @moduledoc """
  The **Rewrite** page (`/imports/:id/rewrites/:rewrite_id`) of one epic's
  rewrite in an imported Jira run (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 6A.6, 6A.7, 18 and 20): the person signing sees exactly what an
  agent will later read. It shows the agent's draft as task cards with every
  agent-facing field in full under each card, command-shaped text and the
  tasks the reviewer reported as holding text aimed at an agent highlighted;
  the coverage report with its warnings; the reviewer's findings under
  **Reported by the agent**; each Jira issue with its text, the tasks citing
  it and a **Reviewed** tick; and the Jira assignees. A signed-off rewrite
  also lists the files that are not on their tasks yet, with **Retry files**
  to copy them now (`Kanban.Imports.retry_files/3`).

  While the rewrite is `drafted` the person can tick issues as reviewed,
  **Leave out** a task, **Mark dropped** an uncovered key or source id with a
  reason, **Send back** the draft with a note, or **Leave in Jira** with a
  reason. There is no tick-all: each issue is ticked after reading it.
  **Discard draft** is not offered: the rewrite's state table has no such
  move yet (it arrives with Phase 1b), and Send back already returns the
  rewrite to the agent.

  **Sign off** is enabled only once every Jira issue is ticked, nothing is
  left uncovered and at least one task is kept
  (`Kanban.Imports.Review.View.signable?/1`). Its form carries the draft
  version the page shows (`draft_sha256`): a version that is no longer the
  one loaded is refused as stale. The sign-off itself
  (`Kanban.Imports.sign_off/3`) re-reads the role and checks everything
  again, writes the tasks to the board's Backlog and returns to the run.

  The page is loaded through `Kanban.Imports.rewrite_page/3` (an org-admin
  who may import into the destination workspace; anyone else is redirected
  on mount) and every action goes through `Kanban.Imports`, which re-reads
  the role and refuses a draft that changed since the page loaded it
  (`:stale`). The page listens on the run's topic, so a tick from another
  tab, a new draft from the agent or a rewrite left in Jira elsewhere loads the
  rewrite again, as does a change of the run while files wait for their tasks.
  A dialog that closes because the rewrite moved on says why. Every Jira and
  agent value is shown escaped.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.ImportLive.RewriteParts

  alias Kanban.Imports
  alias Kanban.Imports.Paths
  alias Kanban.Imports.Review.View
  alias KanbanWeb.ImportLive.Refusal
  alias KanbanWeb.ImportLive.RewriteList
  alias KanbanWeb.ImportLive.RunMessages
  alias KanbanWeb.ImportLive.Scope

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
    case load(socket, params) do
      {:ok, page} -> {:ok, show_page(socket, page)}
      _missing -> {:ok, missing(socket, params)}
    end
  end

  defp mount_state(socket, not_admin, _params), do: {:ok, Refusal.to_imports(socket, not_admin)}

  # Subscribed before the rewrite is read, so a change made in between, such as
  # a file's last copy, still reaches the page.
  defp load(socket, params) do
    scope = socket.assigns.current_scope

    with {:ok, run_id} <- Scope.parse_id(params["id"]),
         {:ok, rewrite_id} <- Scope.parse_id(params["rewrite_id"]) do
      if connected?(socket), do: Imports.subscribe_run(scope, run_id)
      Imports.rewrite_page(scope, run_id, rewrite_id)
    end
  end

  defp show_page(socket, page) do
    socket
    |> assign(page_title: gettext("Review the draft"), page: page)
    |> close_drop()
    |> close_leave()
    |> assign(send_back_form: note_form(), send_back_error: nil, sign_off_error: nil)
  end

  # -- events ----------------------------------------------------------------------

  @impl true
  def handle_event("tick", %{"key" => key, "reviewed" => reviewed}, socket)
      when is_binary(key) do
    case boolean(reviewed) do
      {:ok, reviewed?} ->
        socket.assigns.current_scope
        |> Imports.tick(rewrite(socket), key, reviewed?, surface: :live_view)
        |> acted(socket, :mark)

      :error ->
        {:noreply, socket}
    end
  end

  def handle_event("leave_out", %{"index" => index, "left_out" => left_out}, socket)
      when is_binary(index) do
    with {index, ""} <- Integer.parse(index),
         {:ok, left_out?} <- boolean(left_out) do
      socket.assigns.current_scope
      |> Imports.leave_out_task(rewrite(socket), index, left_out?, surface: :live_view)
      |> acted(socket, :mark)
    else
      _invalid -> {:noreply, socket}
    end
  end

  def handle_event("open_drop", %{"key" => key} = params, socket) when is_binary(key) do
    id = if is_binary(params["id"]) and params["id"] != "", do: params["id"]

    if droppable?(socket.assigns.page, key, id),
      do: {:noreply, assign(socket, dropping: %{key: key, id: id}, drop_error: nil)},
      else: {:noreply, socket}
  end

  def handle_event("cancel_drop", _params, socket), do: {:noreply, close_drop(socket)}

  def handle_event("drop", params, %{assigns: %{dropping: %{key: key, id: id}}} = socket) do
    reason = submitted(params, "drop", "reason")

    socket.assigns.current_scope
    |> Imports.mark_dropped(rewrite(socket), key, id, reason, surface: :live_view)
    |> acted(socket, {:drop, reason})
  end

  def handle_event("send_back", params, socket) do
    note = submitted(params, "send_back", "note")

    socket.assigns.current_scope
    |> Imports.send_back(rewrite(socket), note, surface: :live_view)
    |> acted(socket, {:send_back, note})
  end

  def handle_event("sign_off", params, socket) do
    %{current_scope: scope, page: page} = socket.assigns
    version = submitted(params, "sign_off", "draft_sha256")

    cond do
      version != page.rewrite.draft_sha256 -> acted({:error, :stale}, socket, :sign_off)
      not View.signable?(page) -> signed({:error, :not_signable}, socket)
      true -> scope |> Imports.sign_off(page.rewrite, surface: :live_view) |> signed(socket)
    end
  end

  def handle_event("confirm_leave", _params, socket) do
    if RewriteList.open?(socket.assigns.page.status),
      do: {:noreply, open_leave(socket)},
      else: {:noreply, socket}
  end

  def handle_event("cancel_leave", _params, socket), do: {:noreply, close_leave(socket)}

  def handle_event("leave", params, %{assigns: %{leaving: true}} = socket) do
    reason = submitted(params, "leave", "reason")
    %{current_scope: scope, page: page} = socket.assigns

    scope
    |> Imports.leave_rewrite_in_jira(page.rewrite.run, page.rewrite.id, reason,
      surface: :live_view
    )
    |> left(socket, reason)
  end

  def handle_event("retry_files", _params, socket) do
    socket.assigns.current_scope
    |> Imports.retry_files(rewrite(socket), surface: :live_view)
    |> retried(socket)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # -- messages --------------------------------------------------------------------

  @impl true
  def handle_info({:import_rewrite_updated, %{id: id}}, socket) do
    if id == socket.assigns.page.rewrite.id,
      do: {:noreply, reload(socket)},
      else: {:noreply, socket}
  end

  # The job that copies files onto the tasks tells the run when one arrived.
  def handle_info(
        {:import_run_updated, %{id: run_id}},
        %{assigns: %{page: %{waiting_files: [_ | _], rewrite: %{run_id: run_id}}}} = socket
      ),
      do: {:noreply, reload(socket)}

  def handle_info(_message, socket), do: {:noreply, socket}

  # -- results ---------------------------------------------------------------------

  defp acted({:ok, _rewrite}, socket, {:drop, _reason}),
    do: {:noreply, socket |> close_drop() |> reload()}

  defp acted({:ok, _rewrite}, socket, {:send_back, _note}) do
    {:noreply,
     socket
     |> assign(send_back_form: note_form(), send_back_error: nil)
     |> put_flash(
       :info,
       gettext("Sent back. The agent gets your note the next time the command runs.")
     )
     |> reload()}
  end

  defp acted({:ok, _rewrite}, socket, :mark), do: {:noreply, reload(socket)}

  defp acted({:error, reason}, socket, {:drop, typed})
       when reason in [:reason_required, :reason_too_long, :invalid_changes],
       do:
         {:noreply, assign(socket, drop_error: text_error(reason), drop_form: reason_form(typed))}

  defp acted({:error, reason}, socket, {:send_back, typed})
       when reason in [:reason_required, :reason_too_long, :invalid_changes] do
    {:noreply,
     assign(socket, send_back_error: text_error(reason), send_back_form: note_form(typed))}
  end

  # The draft changed, was sent back or closed since the page loaded it, or
  # names something it no longer holds: show it as it is now.
  defp acted({:error, reason}, socket, _action)
       when reason in [:stale, :unknown_target, :invalid_transition, :not_found] do
    {:noreply,
     socket
     |> close_drop()
     |> put_flash(:error, draft_changed())
     |> reload()}
  end

  defp acted({:error, :forbidden}, socket, _action), do: {:noreply, refuse_role(socket)}

  defp acted({:error, {:plan_required, :imports}}, socket, _action),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp acted({:error, _hidden}, socket, _action), do: {:noreply, refuse_hidden_navigate(socket)}

  defp signed({:ok, %{task_ids: task_ids}}, socket) do
    count = map_size(task_ids)

    {:noreply,
     socket
     |> put_flash(
       :info,
       ngettext(
         "Signed off. %{count} task was written to the board's Backlog.",
         "Signed off. %{count} tasks were written to the board's Backlog.",
         count
       )
     )
     |> push_navigate(to: ~p"/imports/#{socket.assigns.page.rewrite.run_id}")}
  end

  defp signed({:error, {:invalid_task, which, %Ecto.Changeset{} = changeset}}, socket),
    do: {:noreply, assign(socket, sign_off_error: invalid_task_error(which, changeset))}

  defp signed({:error, reason}, socket)
       when reason in [:not_signable, :uncovered, :unticked, :nothing_to_write] do
    {:noreply, socket |> put_flash(:error, refusal_text(reason)) |> reload()}
  end

  defp signed({:error, reason}, socket) when reason in [:goal_missing, :no_backlog_column],
    do: {:noreply, put_flash(socket, :error, refusal_text(reason))}

  defp signed(error, socket), do: acted(error, socket, :sign_off)

  # Closed first: the page hears its own broadcast before it is left.
  defp left({:ok, _rewrite}, socket, _reason) do
    {:noreply,
     socket
     |> close_leave()
     |> put_flash(
       :info,
       gettext("Left in Jira. The issues that were to be rewritten will not be imported.")
     )
     |> push_navigate(to: ~p"/imports/#{socket.assigns.page.rewrite.run_id}")}
  end

  defp left({:error, reason}, socket, typed)
       when reason in [:reason_required, :reason_too_long] do
    {:noreply,
     assign(socket, leave_error: text_error(reason), leave_form: reason_form(typed, :leave))}
  end

  defp left({:error, reason}, socket, _reason)
       when reason in [:stale, :invalid_transition, :not_found, :invalid_changes] do
    {:noreply,
     socket
     |> close_leave()
     |> put_flash(:error, RunMessages.leave_too_late())
     |> reload()}
  end

  defp left({:error, :forbidden}, socket, _reason), do: {:noreply, refuse_role(socket)}

  defp left({:error, {:plan_required, :imports}}, socket, _reason),
    do: {:noreply, push_navigate(socket, to: ~p"/imports")}

  defp left({:error, _hidden}, socket, _reason), do: {:noreply, refuse_hidden_navigate(socket)}

  defp retried({:ok, 0}, socket) do
    {:noreply,
     socket |> put_flash(:info, gettext("No file is waiting for its task any more.")) |> reload()}
  end

  defp retried({:ok, count}, socket) do
    message = ngettext("Trying %{count} file again.", "Trying %{count} files again.", count)
    {:noreply, socket |> put_flash(:info, message) |> reload()}
  end

  defp retried({:error, :stale}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("The files of this import can no longer be copied."))
     |> reload()}
  end

  defp retried({:error, :forbidden}, socket) do
    message = gettext("Only an org-admin can retry the files of an import.")
    {:noreply, refuse_role(socket, message)}
  end

  # The flag is off: a rewrite that is gone is `:stale`.
  defp retried({:error, :not_found}, socket), do: {:noreply, refuse_hidden_navigate(socket)}
  defp retried(error, socket), do: acted(error, socket, :retry)

  # -- state -----------------------------------------------------------------------

  defp rewrite(socket), do: socket.assigns.page.rewrite

  # Loads the rewrite again, so access is checked again too.
  defp reload(socket) do
    %{current_scope: scope, page: %{rewrite: rewrite}} = socket.assigns

    case Imports.rewrite_page(scope, rewrite.run_id, rewrite.id) do
      {:ok, page} ->
        socket |> assign(:page, page) |> close_dialogs_if_closed(page)

      # Mounting again says why: the role, the flag or the rewrite is gone.
      {:error, :not_found} ->
        push_navigate(socket, to: ~p"/imports/#{rewrite.run_id}/rewrites/#{rewrite.id}")
    end
  end

  # A dialog the rewrite's new status closes says why.
  defp close_dialogs_if_closed(socket, %{status: :drafted}), do: socket

  defp close_dialogs_if_closed(%{assigns: %{dropping: %{}}} = socket, page) do
    socket
    |> close_drop()
    |> put_flash(:error, draft_changed())
    |> close_dialogs_if_closed(page)
  end

  defp close_dialogs_if_closed(%{assigns: %{leaving: true}} = socket, %{status: status}) do
    if RewriteList.open?(status),
      do: socket,
      else: socket |> close_leave() |> put_flash(:error, RunMessages.leave_too_late())
  end

  defp close_dialogs_if_closed(socket, _page), do: socket

  defp draft_changed,
    do: gettext("This draft changed since you opened it. It is shown as it is now.")

  defp droppable?(page, key, nil), do: key in page.coverage.uncovered["keys"]

  defp droppable?(page, key, id),
    do: Enum.any?(page.coverage.uncovered["ids"], &(&1["key"] == key and &1["id"] == id))

  defp close_drop(socket),
    do: assign(socket, dropping: nil, drop_error: nil, drop_form: reason_form())

  defp open_leave(socket) do
    {shown, more} = KanbanWeb.ImportLive.Paths.confirm_keys(socket.assigns.page.not_started)

    assign(socket,
      leaving: true,
      leave_shown: shown,
      leave_more: more,
      leave_error: nil,
      leave_form: reason_form(nil, :leave)
    )
  end

  defp close_leave(socket) do
    assign(socket,
      leaving: false,
      leave_shown: [],
      leave_more: 0,
      leave_error: nil,
      leave_form: reason_form(nil, :leave)
    )
  end

  defp reason_form(reason \\ nil, as \\ :drop), do: to_form(%{"reason" => reason || ""}, as: as)
  defp note_form(note \\ nil), do: to_form(%{"note" => note || ""}, as: :send_back)

  # Only a string is a reason or a note; any other shape from a hand-made
  # event is treated as none, so it is refused and never echoed back.
  defp submitted(params, form, field) do
    case params do
      %{^form => %{^field => value}} when is_binary(value) -> value
      _other -> nil
    end
  end

  defp boolean("true"), do: {:ok, true}
  defp boolean("false"), do: {:ok, false}
  defp boolean(_value), do: :error

  defp text_error(:reason_required), do: gettext("Say why.")

  defp text_error(:reason_too_long),
    do: gettext("Keep it to %{count} characters or fewer.", count: Paths.reason_max())

  defp text_error(:invalid_changes),
    do: gettext("This text cannot be saved. Remove any odd characters.")

  defp refusal_text(:not_signable),
    do: gettext("Tick every Jira issue and cover or drop every key before signing off.")

  defp refusal_text(:unticked), do: gettext("Tick every Jira issue before signing off.")

  defp refusal_text(:uncovered),
    do: gettext("Some Jira text is not covered. Cover or drop it before signing off.")

  defp refusal_text(:nothing_to_write),
    do: gettext("Every task is left out, so there is nothing to sign off.")

  defp refusal_text(:goal_missing),
    do: gettext("The goal this epic's tasks belong to is no longer on the board.")

  defp refusal_text(:no_backlog_column),
    do: gettext("The board has no Backlog column to write the tasks to.")

  # Only the changeset's own messages are shown, never the agent's values.
  defp invalid_task_error(which, changeset) do
    errors =
      changeset
      |> Ecto.Changeset.traverse_errors(&translate_error/1)
      |> Enum.map_join("; ", &field_errors/1)

    case which do
      index when is_integer(index) ->
        gettext("Task %{number} cannot be written: %{errors}", number: index + 1, errors: errors)

      _goal ->
        gettext("The goal cannot be written: %{errors}", errors: errors)
    end
  end

  # An embed's errors come back nested: name the field only.
  defp field_errors({field, [message | _rest] = messages}) when is_binary(message),
    do: "#{field}: #{Enum.join(messages, ", ")}"

  defp field_errors({field, _nested}), do: to_string(field)

  defp missing(socket, params) do
    to =
      case Scope.parse_id(params["id"]) do
        {:ok, run_id} -> ~p"/imports/#{run_id}"
        :error -> ~p"/imports"
      end

    socket
    |> put_flash(:error, gettext("That rewrite no longer exists."))
    |> redirect(to: to)
  end

  defp refuse_role(socket, message \\ gettext("Only an org-admin can review a rewrite.")) do
    socket
    |> put_flash(:error, message)
    |> push_navigate(to: ~p"/imports")
  end

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end

  defp refuse_hidden_navigate(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> push_navigate(to: ~p"/boards")
  end
end
