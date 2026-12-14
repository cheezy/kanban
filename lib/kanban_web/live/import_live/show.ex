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
    |> assign(rewrites: [], rewrite_groups: %{})
    |> close_leave()
    |> load_rewrites()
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

  defp load_rewrites(socket), do: socket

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

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_info(
        {:import_run_updated, %{id: id} = update},
        %{assigns: %{run: %{id: id}}} = socket
      ) do
    run = Map.merge(socket.assigns.run, Map.take(update, [:status, :progress, :error]))
    {:noreply, socket |> assign(:run, run) |> load_rewrites()}
  end

  def handle_info(_message, socket), do: {:noreply, socket}

  defp cancelled({:ok, run}, socket) do
    {:noreply,
     socket
     |> assign(:run, run)
     |> put_flash(:info, gettext("Import cancelled. The data it fetched was deleted."))}
  end

  # The run has moved on, or is gone: show it as it is now.
  defp cancelled({:error, reason}, socket) when reason in [:invalid_transition, :stale] do
    %{current_scope: scope, run: run} = socket.assigns

    case Imports.get_run(scope, run.id) do
      {:ok, current} ->
        {:noreply,
         socket
         |> assign(:run, current)
         |> put_flash(:error, gettext("This import can no longer be cancelled."))}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("That import no longer exists."))
         |> push_navigate(to: ~p"/imports")}
    end
  end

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
     |> load_rewrites()}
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
     |> load_rewrites()}
  end

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp left({:error, _hidden}, socket, _reason), do: {:noreply, refuse_hidden(socket)}

  # Only a string is a reason; any other shape from a hand-made event is
  # treated as none, so it is refused and never echoed back into the form.
  defp submitted_reason(%{"leave" => %{"reason" => reason}}) when is_binary(reason), do: reason
  defp submitted_reason(_params), do: nil

  defp reason_error(:reason_required), do: gettext("Say why this work stays in Jira.")

  defp reason_error(:reason_too_long),
    do: gettext("Keep the reason to %{count} characters or fewer.", count: Paths.reason_max())

  @doc false
  def cancellable?(%{status: status}), do: status in [:draft, :fetching, :fetched]

  @doc """
  The fetch's progress bar: the issues fetched so far against Jira's
  estimate of the total, full once the run is fetched. The counts are
  computed from `run` here, not in template locals, so LiveView tracks the
  block's changes.
  """
  attr :run, :map, required: true

  def fetch_progress(assigns) do
    {done, total} = progress_counts(assigns.run)
    width = if assigns.run.status == :fetched, do: 100, else: percent({done, total}) || 0

    assigns =
      assign(assigns, done: done, total: total, percent: percent({done, total}), width: width)

    ~H"""
    <div id="import-run-progress" style="margin-top: 14px;">
      <p
        id="import-run-count"
        style="margin: 0 0 8px; font-size: 13px; color: var(--ink); font-variant-numeric: tabular-nums;"
      >
        <%= if @total do %>
          {gettext("%{done} of about %{total} issues fetched", done: @done, total: @total)}
        <% else %>
          {ngettext("%{count} issue fetched", "%{count} issues fetched", @done)}
        <% end %>
      </p>
      <span
        role="progressbar"
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@percent}
        aria-label={gettext("Issues fetched")}
        style="display: block; width: 100%; height: 8px; border-radius: 4px; background: var(--surface-2); border: 1px solid var(--line); overflow: hidden;"
      >
        <span style={"display: block; height: 100%; width: #{@width}%; background: var(--st-doing);"}></span>
      </span>
    </div>
    """
  end

  @doc """
  The import's progress, once Import is pressed: how many destination boards
  are done, and each board with where it is, why a failed one failed, and
  **Open board** for a written one (`Kanban.Imports.import_boards/1`).
  Computed from `run` here, so LiveView tracks the block's changes, and
  updated live as the run's broadcasts merge its progress in. Renders
  nothing for a run with no boards yet.
  """
  attr :run, :map, required: true

  def board_progress(assigns) do
    boards = Imports.import_boards(assigns.run)
    done = Enum.count(boards, &(&1.status != :pending))
    total = length(boards)

    assigns =
      assign(assigns,
        boards: boards,
        done: done,
        total: total,
        width: if(total > 0, do: div(done * 100, total), else: 0)
      )

    ~H"""
    <div :if={@boards != []} id="import-run-board-progress" style="margin-top: 14px;">
      <p
        id="import-run-board-count"
        style="margin: 0 0 8px; font-size: 13px; color: var(--ink); font-variant-numeric: tabular-nums;"
      >
        {gettext("%{done} of %{total} boards done", done: @done, total: @total)}
      </p>
      <span
        role="progressbar"
        aria-valuemin="0"
        aria-valuemax="100"
        aria-valuenow={@width}
        aria-label={gettext("Boards imported")}
        style="display: block; width: 100%; height: 8px; border-radius: 4px; background: var(--surface-2); border: 1px solid var(--line); overflow: hidden;"
      >
        <span style={"display: block; height: 100%; width: #{@width}%; background: var(--st-doing);"}></span>
      </span>
      <ul
        id="import-run-boards"
        aria-label={gettext("Boards")}
        style="list-style: none; margin: 12px 0 0; padding: 0;"
      >
        <li
          :for={board <- @boards}
          :key={board.key}
          id={"import-board-#{KanbanWeb.ImportLive.Paths.dom_id(board.key)}"}
          data-status={board.status}
          style="display: flex; flex-wrap: wrap; align-items: baseline; gap: 4px 12px; padding: 8px 0; border-top: 1px solid var(--line); font-size: 13px; line-height: 1.5;"
        >
          <span style="font-weight: 600; color: var(--ink); overflow-wrap: anywhere;">
            {board.key}
          </span>
          <span style="color: var(--ink-2);">{board_status_label(board.status)}</span>
          <span
            :if={board.status == :failed}
            style="flex-basis: 100%; color: var(--ink);"
          >
            {board_error_message(board.error)}
          </span>
          <.link
            :if={board.status == :written and is_integer(board.board_id)}
            navigate={~p"/boards/#{board.board_id}"}
            id={"open-board-#{board.board_id}"}
            style="margin-left: auto; color: var(--color-primary);"
          >
            {gettext("Open board")}
          </.link>
        </li>
      </ul>
    </div>
    """
  end

  @doc false
  def board_status_label(:pending), do: gettext("Waiting")
  def board_status_label(:written), do: gettext("Written")
  def board_status_label(:failed), do: gettext("Not written")

  @doc false
  # Why a board was not written, from its fixed error code.
  def board_error_message("not_allowed"),
    do: gettext("The person who started this import can no longer import into this workspace.")

  def board_error_message("workspace_refused"),
    do: gettext("The workspace was archived or left before this board was written.")

  def board_error_message("connection_missing"),
    do: gettext("This import's Jira connection was deleted.")

  def board_error_message("not_importable"),
    do: gettext("An issue for this board cannot be written as a task.")

  def board_error_message("nothing_to_write"),
    do: gettext("Nothing was left to write to this board.")

  def board_error_message("invalid_row"),
    do: gettext("An issue for this board was refused when it was written.")

  def board_error_message(_code), do: gettext("This board could not be written.")

  @doc false
  # Whether any board of the run failed.
  def failed_boards?(run),
    do: run |> Imports.import_boards() |> Enum.any?(&(&1.status == :failed))

  @doc false
  # The issues fetched so far and Jira's estimate of the total (nil until
  # counted).
  def progress_counts(%{progress: progress}) when is_map(progress) do
    done = progress |> Map.get("done", 0) |> count()
    total = progress |> Map.get("total") |> count()
    {done, if(total > 0, do: total)}
  end

  def progress_counts(_run), do: {0, nil}

  @doc false
  def percent({_done, nil}), do: nil
  def percent({done, total}), do: min(100, div(done * 100, total))

  defp count(value) when is_integer(value) and value >= 0, do: value
  defp count(_value), do: 0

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
        "The issues chosen are more than one import can hold. Choose fewer projects or epics and start a new import."
      )

  def error_message(code) when code in ["unauthorized", "token_missing"],
    do:
      gettext(
        "Jira did not accept the saved API token. Save a new token on the Connect page and start a new import."
      )

  def error_message("forbidden"),
    do: gettext("The Jira account cannot read some of the chosen projects.")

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
