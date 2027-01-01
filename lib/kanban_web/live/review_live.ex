defmodule KanbanWeb.ReviewLive do
  @moduledoc """
  Workspace-level Review Queue at `/review`.

  Composes `KanbanWeb.ReviewQueueItem`, `KanbanWeb.ReviewDetailHeader`,
  `KanbanWeb.ReviewStatsStrip`, `KanbanWeb.ReviewDiffPanel`, and the
  existing `KanbanWeb.AcceptanceChecklist` into a two-pane page where
  the reviewer scans the queue on the left and inspects the selected
  task on the right. The oldest task is selected first, or the one named by
  `?task=ID` when it waits in the viewer's queue, which is how the iOS app's
  Approve on tablet or web opens a change too large to approve on a phone.

  All read data flows through `Kanban.Reviews.list_pending_reviews/1`,
  `Kanban.Reviews.queue_stats/1` and `Kanban.Reviews.reviewable_board_ids/2`,
  which says on which boards the viewer may decide reviews: a read-only
  member sees the review without the Approve and Request changes buttons,
  and `Kanban.Reviews` refuses the decision anyway. The approve and request-changes
  mutations route through `Kanban.Reviews.approve_review/3` and
  `Kanban.Reviews.request_changes_review/3`. No Ecto queries live in
  this module — the LiveView is a thin binding layer between the context
  and the presentational components.
  """
  use KanbanWeb, :live_view

  import KanbanWeb.ReviewLive.DiffPolicyState

  alias Kanban.Reviews
  alias Kanban.Reviews.MobileGuard
  alias Kanban.Tasks.ChangedFilesAudit
  alias Kanban.Tasks.Task
  alias KanbanWeb.AcceptanceChecklist
  alias KanbanWeb.CodeReviewPanel
  alias KanbanWeb.ReviewAcceptance
  alias KanbanWeb.ReviewBehaviourMatrix
  alias KanbanWeb.ReviewBehaviourMatrixPanel
  alias KanbanWeb.ReviewDetailHeader
  alias KanbanWeb.ReviewDiffPanel
  alias KanbanWeb.ReviewQueueItem
  alias KanbanWeb.ReviewQueueSubtitle
  alias KanbanWeb.ReviewReportHelpers
  alias KanbanWeb.ReviewReportHelpers.ChangedFiles
  alias KanbanWeb.ReviewReportHelpers.Tokens
  alias KanbanWeb.ReviewReportPanel
  alias KanbanWeb.ReviewStatsStrip

  @impl true
  def mount(params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Review queue"))
     |> load_queue(params["task"])}
  end

  @impl true
  def handle_event("select_item", %{"id" => id}, socket) do
    task = find_pending_by_id(socket.assigns.pending, id)

    {:noreply,
     socket
     |> emit_panel_closed_if_open()
     |> assign_diff_policy_state()
     |> assign(:selected, task)
     |> ReviewReportPanel.track_view(task)
     |> assign(:request_changes_open?, false)
     |> assign(:selected_changed_file, nil)}
  end

  @impl true
  def handle_event("deselect_item", _params, socket) do
    {:noreply,
     socket
     |> emit_panel_closed_if_open()
     |> assign(:selected, nil)
     |> ReviewReportPanel.track_view(nil)
     |> assign(:request_changes_open?, false)
     |> assign(:selected_changed_file, nil)}
  end

  @impl true
  def handle_event("select_changed_file", %{"path" => path}, socket) when is_binary(path) do
    if socket.assigns[:selected_changed_file] == path do
      # Toggle off — clicking the already-open file collapses the diff view.
      {:noreply,
       socket
       |> emit_panel_closed_if_open()
       |> assign(:selected_changed_file, nil)}
    else
      {:noreply,
       socket
       |> assign_diff_policy_state()
       |> refresh_selected_diff()
       |> emit_panel_opened_if_first(path)
       |> assign(:selected_changed_file, path)}
    end
  end

  @impl true
  def handle_event("approve", _params, socket) do
    case socket.assigns.selected do
      nil -> {:noreply, socket}
      %{} = task -> {:noreply, approve(socket, task)}
    end
  end

  # The button is only shown where the viewer may decide the review; the
  # form stays shut for anyone else, and the decision itself is refused by
  # Kanban.Reviews either way.
  @impl true
  def handle_event("request_changes", _params, socket) do
    %{reviewable_board_ids: board_ids, selected: selected} = socket.assigns

    {:noreply,
     socket
     |> assign(:request_changes_open?, can_review?(board_ids, selected))
     |> keep_notes("")}
  end

  # The counter is a convenience: the cap itself is enforced by
  # Kanban.Reviews.request_changes_review/3 whatever the browser sends.
  @impl true
  def handle_event("change_request_changes", params, socket) do
    {:noreply, keep_notes(socket, extract_notes(params))}
  end

  @impl true
  def handle_event("cancel_request_changes", _params, socket) do
    {:noreply, assign(socket, :request_changes_open?, false)}
  end

  @impl true
  def handle_event("submit_request_changes", params, socket) do
    do_submit_request_changes(socket, socket.assigns.selected, extract_notes(params))
  end

  @impl true
  def handle_event("refetch_diff", _params, socket) do
    do_refetch_diff(socket, socket.assigns.selected)
  end

  # --- Approve helpers -------------------------------------------------------

  defp approve(socket, task) do
    case Reviews.approve_review(socket.assigns.current_scope, task, via: :web) do
      {:ok, _approved} ->
        socket
        |> put_flash(:info, gettext("Approved %{ident}", ident: task.identifier))
        |> remove_from_queue(task)

      {:error, :resubmitted} ->
        show_new_version(socket, task)

      {:error, _reason} ->
        put_flash(socket, :error, gettext("Unable to approve task."))
    end
  end

  # --- Request-changes helpers ---------------------------------------------

  defp do_submit_request_changes(socket, nil, _notes), do: {:noreply, socket}

  defp do_submit_request_changes(socket, _task, notes) do
    if blank?(notes) do
      {:noreply, socket |> keep_notes(notes) |> notes_required_flash()}
    else
      apply_request_changes(socket, socket.assigns.selected, notes)
    end
  end

  defp apply_request_changes(socket, task, notes) do
    socket.assigns.current_scope
    |> Reviews.request_changes_review(task, review_notes: notes, via: :web)
    |> case do
      {:ok, _updated} ->
        {:noreply, request_changes_success(socket, task)}

      {:error, :resubmitted} ->
        {:noreply, socket |> keep_notes(notes) |> show_new_version(task)}

      {:error, reason} ->
        {:noreply, socket |> keep_notes(notes) |> refused_flash(reason)}
    end
  end

  # The agent sent the task for review again while the page was open, so the
  # decision was refused. The version that waits now takes its place, with the
  # form and its notes as they were, and the reviewer decides again.
  defp show_new_version(socket, %{id: id}) do
    case Reviews.get_pending_review(socket.assigns.current_scope, id) do
      {:ok, reloaded} ->
        socket
        |> emit_panel_closed_if_open()
        |> replace_task(reloaded)
        |> assign(:selected_changed_file, nil)
        |> put_flash(
          :error,
          gettext(
            "This task was sent for review again, so your decision was not recorded. Check the new version, then decide."
          )
        )

      {:error, :not_found} ->
        no_longer_available_flash(socket)
    end
  end

  # The form renders @notes, so a refused submit keeps what was typed and
  # the reviewer can shorten or fix the notes rather than retype them.
  defp keep_notes(socket, notes) do
    socket
    |> assign(:notes, notes)
    |> assign(:notes_length, Reviews.review_notes_length(notes))
  end

  defp refused_flash(socket, :review_notes_required), do: notes_required_flash(socket)
  defp refused_flash(socket, :review_notes_too_long), do: notes_too_long_flash(socket)
  defp refused_flash(socket, _reason), do: request_changes_failure_flash(socket)

  defp request_changes_success(socket, task) do
    # Request-changes leaves the task in the Review column (the agent will
    # move it back to Doing once they address the notes), but the row
    # drops out of the reviewer's queue — the human's job on this task is
    # done.
    socket
    |> put_flash(:info, gettext("Requested changes on %{ident}", ident: task.identifier))
    |> remove_from_queue(task)
  end

  defp notes_required_flash(socket) do
    put_flash(socket, :error, gettext("Notes are required when requesting changes."))
  end

  defp notes_too_long_flash(socket) do
    put_flash(
      socket,
      :error,
      gettext("Notes can be at most %{max} characters.", max: Reviews.review_notes_max_length())
    )
  end

  defp request_changes_failure_flash(socket) do
    put_flash(socket, :error, gettext("Unable to request changes on task."))
  end

  # --- Diff re-fetch --------------------------------------------------------
  #
  # When a review task arrived with its diff lost in transit — it changed
  # files but `changed_files` is empty, see
  # `Kanban.Tasks.ChangedFilesAudit.diff_missing?/1` — the reviewer can ask
  # the LiveView to reload the task from the database in case the diff has
  # since been (re-)uploaded. The reload routes through the same scoped
  # `Reviews.get_pending_review/2` used elsewhere, so it enforces the caller's
  # board authorization: a reviewer can only re-fetch a task on a board they
  # can access, and the returned task is exactly what the queue already shows.

  defp do_refetch_diff(socket, nil), do: {:noreply, socket}

  defp do_refetch_diff(socket, %{id: id}) do
    case Reviews.get_pending_review(socket.assigns.current_scope, id) do
      {:ok, reloaded} ->
        {:noreply, apply_refetched_task(socket, reloaded)}

      {:error, :not_found} ->
        {:noreply, no_longer_available_flash(socket)}
    end
  end

  defp no_longer_available_flash(socket),
    do: put_flash(socket, :error, gettext("This task is no longer available for review."))

  defp apply_refetched_task(socket, reloaded),
    do: socket |> replace_task(reloaded) |> refetch_result_flash(reloaded)

  # Puts the task as it is now where the queue and the page held it.
  defp replace_task(socket, reloaded) do
    new_pending =
      Enum.map(socket.assigns.pending, fn task ->
        if task.id == reloaded.id, do: reloaded, else: task
      end)

    socket
    |> assign(:pending, new_pending)
    |> assign_diff_policy_state()
    |> assign(:selected, reloaded)
    |> ReviewReportPanel.track_view(reloaded)
  end

  defp refetch_result_flash(socket, task) do
    if diff_missing?(task) and not diffs_refused?(task, socket.assigns.diffs_refused_board_ids) do
      put_flash(
        socket,
        :info,
        gettext(
          "The diff has not been re-uploaded yet — re-run the task's completion to send it."
        )
      )
    else
      put_flash(socket, :info, gettext("Diff reloaded."))
    end
  end

  # --- Diff panel telemetry -------------------------------------------------
  #
  # Two events, scoped to needs_review=true tasks only:
  #
  #   * `[:kanban, :review_diff_panel, :opened]` — fires once per task review
  #     session, the first time a reviewer selects a file in the diff panel.
  #     Re-selecting the same file or selecting a different file within the
  #     same task does not re-emit (the open/close pair is the session-level
  #     signal, not the per-file click).
  #   * `[:kanban, :review_diff_panel, :closed]` — fires when the open session
  #     ends: task switch, task deselect, or LiveView teardown (`terminate/2`).
  #
  # Measurements: `system_time` (monotonic-friendly System.system_time/0).
  # Metadata: `task_id`. Downstream subscribers compute open-rate (count of
  # :opened) and time-spent (matched :closed timestamp minus :opened).
  #
  # `diff_panel_opened_for_task_id` on the socket assigns is the open-session
  # marker — set to the task id when :opened fires, cleared when :closed
  # fires. A panel-opened for a task whose `needs_review` is false is never
  # emitted (the requirements metric is scoped to review-gated work).

  @impl true
  def terminate(_reason, socket) do
    emit_panel_closed_if_open(socket)
    :ok
  end

  defp emit_panel_opened_if_first(socket, _path) do
    case socket.assigns.selected do
      %{id: task_id, needs_review: true} ->
        if socket.assigns.diff_panel_opened_for_task_id == task_id do
          socket
        else
          Kanban.Telemetry.emit(
            [:kanban, :review_diff_panel, :opened],
            %{system_time: System.system_time(), count: 1},
            %{task_id: task_id}
          )

          assign(socket, :diff_panel_opened_for_task_id, task_id)
        end

      _ ->
        socket
    end
  end

  defp emit_panel_closed_if_open(socket) do
    case socket.assigns[:diff_panel_opened_for_task_id] do
      nil ->
        socket

      task_id ->
        Kanban.Telemetry.emit(
          [:kanban, :review_diff_panel, :closed],
          %{system_time: System.system_time(), count: 1},
          %{task_id: task_id}
        )

        assign(socket, :diff_panel_opened_for_task_id, nil)
    end
  end

  # --- Data loading ---------------------------------------------------------

  defp load_queue(socket, requested_id) do
    scope = socket.assigns.current_scope
    pending = Reviews.list_pending_reviews(scope: scope)
    stats = Reviews.queue_stats(scope: scope)
    selected = initial_selection(pending, requested_id)

    socket
    |> assign(:pending, pending)
    |> assign(:reviewable_board_ids, Reviews.reviewable_board_ids(scope, pending))
    |> assign_diff_policy_state()
    |> assign(:stats, stats)
    |> assign(:selected, selected)
    |> ReviewReportPanel.track_view(selected)
    |> assign(:request_changes_open?, false)
    |> keep_notes("")
    |> assign(:selected_changed_file, nil)
    |> assign(:diff_panel_opened_for_task_id, nil)
  end

  defp remove_from_queue(socket, %{id: id}) do
    scope = socket.assigns.current_scope
    new_pending = Enum.reject(socket.assigns.pending, &(&1.id == id))
    new_stats = Reviews.queue_stats(scope: scope)
    new_selected = next_selection(socket.assigns.selected, new_pending, id)

    socket
    |> emit_panel_closed_if_open()
    |> assign(:pending, new_pending)
    |> assign(:stats, new_stats)
    |> assign(:selected, new_selected)
    |> ReviewReportPanel.track_view(new_selected)
    |> assign(:request_changes_open?, false)
    |> assign(:selected_changed_file, nil)
  end

  defp next_selection(%{id: selected_id}, new_pending, removed_id)
       when selected_id == removed_id,
       do: List.first(new_pending)

  defp next_selection(selected, _new_pending, _removed_id), do: selected

  # `/review?task=ID`, which the iOS app's Approve on tablet or web opens for a
  # change too large to approve on a phone, starts on that task when it waits
  # in the viewer's queue, and on the oldest otherwise.
  defp initial_selection(pending, id) when is_binary(id),
    do: find_pending_by_id(pending, id) || List.first(pending)

  defp initial_selection(pending, _id), do: List.first(pending)

  defp find_pending_by_id(pending, id) when is_list(pending) do
    Enum.find(pending, fn task -> to_string(task.id) == to_string(id) end)
  end

  # Whether the viewer may approve or request changes on `task`: write access
  # to its board, worked out once per board when the queue loads.
  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp can_review?(board_ids, %Task{column: %{board_id: board_id}}),
    do: MapSet.member?(board_ids, board_id)

  defp can_review?(_board_ids, _task), do: false

  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp selected?(nil, _item), do: false
  defp selected?(%{id: a}, %{id: b}), do: a == b

  # --- Derived display values ----------------------------------------------

  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp summary_text(%{what: what}) when is_binary(what) and what != "", do: what
  defp summary_text(%{description: desc}) when is_binary(desc) and desc != "", do: desc
  defp summary_text(_), do: ""

  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp present_text?(s) when is_binary(s), do: String.trim(s) != ""
  defp present_text?(_), do: false

  # Whether the selected task's diff is missing — it changed files but no
  # `changed_files` diff arrived (the upload was lost in transit). Drives the
  # explicit "Diff not uploaded" banner that renders in place of the diff
  # panel. Delegates to the shared `ChangedFilesAudit.diff_missing?/1`
  # predicate (D128) so the UI and the server-side audit agree exactly on
  # what "missing" means.
  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp diff_missing?(%Task{} = task), do: ChangedFilesAudit.diff_missing?(task)
  defp diff_missing?(_), do: false

  # Builds the per-file payload passed to the diff panel. Looks up the
  # selected path in the task's persisted `changed_files` jsonb (see
  # `docs/diff-contract.md` for the shape). Falls back to a path-only
  # entry with `diff: nil` for legacy completion payloads that did not
  # carry per-file diff data — the panel renders "no diff available" in
  # that case.
  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  defp selected_file_payload(_task, nil), do: nil

  # The merge fallback is deliberately HERE and not in ChangedFiles: that
  # module's lookup returns nil for an unknown path so the task view fails
  # closed, and the Review queue needs the opposite only because task_files/1
  # below unions in legacy paths that have no entry to resolve (W2007).
  defp selected_file_payload(task, path) when is_binary(path) do
    entry = ChangedFiles.lookup_changed_file(task, path) || %{}
    Map.merge(%{"path" => path, "diff" => nil}, entry)
  end

  # Source of truth for the diff-panel file list. Unions the schema-1.0
  # `changed_files` jsonb array (`[%{"path", "diff", "diff_url"}]`) with
  # the legacy `actual_files_changed` string — paths from
  # `changed_files` come first (they have rich diff data), legacy-only
  # paths are appended afterwards so the panel still lists them even
  # when the new plugin omitted them from the structured payload.
  # Used in review_live.html.heex (analyzer does not scan HEEx files).
  # The structured half comes from ChangedFiles; only the legacy union below
  # is ReviewLive's own, because that module deliberately omits it (W2007).
  defp task_files(task) do
    structured_paths = ChangedFiles.changed_file_paths(task)
    legacy_paths = parse_files(Map.get(task, :actual_files_changed))

    structured_paths ++ Enum.reject(legacy_paths, &(&1 in structured_paths))
  end

  defp parse_files(nil), do: []
  defp parse_files(""), do: []

  # The list is read as the app reads it (MobileGuard.listed_files/1: comma,
  # semicolon, whitespace or newline separated, one entry per normalized
  # path), so /review and the app list the same files (D454). Text that is
  # not a list of paths, such as "14 files", is shown as written.
  defp parse_files(text) when is_binary(text) do
    case MobileGuard.listed_files(text) do
      {:ok, paths} ->
        paths

      :unknown ->
        text
        |> String.split(",", trim: true)
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
    end
  end

  defp parse_files(_), do: []

  # --- Param helpers --------------------------------------------------------

  defp extract_notes(%{"review" => %{"notes" => notes}}) when is_binary(notes), do: notes
  defp extract_notes(_), do: ""

  defp notes_over_limit?(length), do: length > Reviews.review_notes_max_length()

  defp notes_count_label(length) do
    max = Reviews.review_notes_max_length()

    if notes_over_limit?(length),
      do: gettext("%{used} / %{max} characters — too long", used: length, max: max),
      else: gettext("%{used} / %{max} characters", used: length, max: max)
  end

  # Announced once, when the notes cross the cap, rather than on every count.
  defp notes_over_limit_alert(length) do
    if notes_over_limit?(length),
      do:
        gettext("Notes can be at most %{max} characters.", max: Reviews.review_notes_max_length()),
      else: ""
  end

  defp blank?(nil), do: true
  defp blank?(s) when is_binary(s), do: String.trim(s) == ""
  defp blank?(_), do: true
end
