defmodule KanbanWeb.TaskLive.ViewComponent do
  use KanbanWeb, :live_component

  import KanbanWeb.ReviewReportHelpers.ChangedFiles,
    only: [lookup_changed_file: 2]

  import KanbanWeb.ReviewReportHelpers.Explorer, only: [explorer_panel_visible?: 1]

  import KanbanWeb.ReviewReportHelpers.Panels,
    only: [
      review_panel_visible?: 1,
      completion_panel_visible?: 1
    ]

  import KanbanWeb.TaskLive.Components.ActualVsEstimatedSection
  import KanbanWeb.TaskLive.Components.BehaviourTestMatrixSection
  import KanbanWeb.TaskLive.Components.ChangedFilesSection
  import KanbanWeb.TaskLive.Components.ChecklistSection
  import KanbanWeb.TaskLive.Components.ChildTasksSection
  import KanbanWeb.TaskLive.Components.CompletionSection
  import KanbanWeb.TaskLive.Components.DependenciesSection
  import KanbanWeb.TaskLive.Components.ExplorerResultSection
  import KanbanWeb.TaskLive.Components.IntegrationPointsSection
  import KanbanWeb.TaskLive.Components.ReviewStatusSection
  import KanbanWeb.TaskLive.Components.TaskDetailAside
  import KanbanWeb.TaskLive.Components.TaskDetailBand
  import KanbanWeb.TaskLive.Components.TechnicalDetailsSection
  import KanbanWeb.TaskLive.Components.TextBlock
  import KanbanWeb.TaskLive.Components.WorkflowStepsSection

  alias Kanban.Organizations.CodeDiffPolicy
  alias Kanban.Plans
  alias Kanban.Tasks
  alias KanbanWeb.AcceptanceChecklist
  alias KanbanWeb.ReviewReportPanel
  alias KanbanWeb.SectionHead
  alias KanbanWeb.TaskActivityLog
  alias KanbanWeb.TaskLive.AttachmentsComponent
  alias KanbanWeb.TaskLive.CommentThreadComponent
  alias KanbanWeb.TaskLive.ImportedFromComponent

  @doc "The component's DOM id for the task `task_id`."
  def dom_id(task_id), do: "view-task-#{task_id}"

  @doc """
  Makes the open view of the task `task_id` read it again; one that is not open is
  skipped. Call it from the LiveView process that hosts the component.
  """
  def refresh(task_id), do: send_update(__MODULE__, id: dom_id(task_id), refresh: true)

  # Only the task is read again: what the caller passed, such as the viewer's rights,
  # and the file the user has open stay.
  @impl true
  def update(%{refresh: true}, socket) do
    %{task_id: task_id, board_id: board_id} = socket.assigns
    {:ok, put_task(socket, load_task_for_board(task_id, board_id))}
  end

  def update(%{task_id: task_id} = assigns, socket) do
    expected_board_id = Map.get(assigns, :board_id)
    task = load_task_for_board(task_id, expected_board_id)

    # Read the PREVIOUS task_id before `assign(assigns)` overwrites it below —
    # afterwards there is no evidence left that the task changed.
    same_task? = Map.get(socket.assigns, :task_id) == task_id

    # Selection is component-owned. Dropping the key here is what actually makes
    # that true: without it a caller could set :selected_changed_file through
    # the assigns map on a same-task update and `assign_new/3` below would
    # preserve it, bypassing the changed_files lookup entirely. The only way in
    # is handle_event/3, which resolves the path against the task's own list.
    incoming = Map.drop(assigns, [:selected_changed_file])

    {:ok,
     socket
     |> assign(incoming)
     |> put_task(task)
     |> assign(:board_id, expected_board_id)
     |> assign_caller_defaults(assigns)
     |> reset_or_keep_selection(same_task?)}
  end

  defp put_task(socket, task) do
    socket
    |> assign(:task, task)
    |> ReviewReportPanel.track_view(task)
    |> assign(:diffs_refused?, diffs_refused?(task))
  end

  # Callers may omit any of these; extracted from update/2 to keep it under the
  # ABC-size limit rather than because they are a meaningful group.
  defp assign_caller_defaults(socket, assigns) do
    socket
    |> assign(:ai_optimized_board, Map.get(assigns, :ai_optimized_board, false))
    |> assign(:can_modify, Map.get(assigns, :can_modify, false))
    |> assign(:field_visibility, Map.get(assigns, :field_visibility, %{}))
    |> assign(:current_scope, Map.get(assigns, :current_scope))
    |> assign(:telemetry_locked?, telemetry_locked?(socket.assigns.task))
  end

  # W2409: a locked board hides the stored paid telemetry fields; the
  # logging requirements stay visible.
  defp telemetry_locked?(%{column: %{board_id: board_id}}),
    do: not Plans.board_unlocked?(board_id)

  defp telemetry_locked?(_no_task), do: false

  defp observability_shown?(task, true), do: !!task.logging_requirements

  defp observability_shown?(task, false),
    do: !!(task.telemetry_event || task.metrics_to_track || task.logging_requirements)

  # A re-render for the SAME task (a changed can_modify, field_visibility, …)
  # must not close the file the user has open, so only initialise it.
  defp reset_or_keep_selection(socket, true),
    do: assign_new(socket, :selected_changed_file, fn -> nil end)

  # A different task clears the selection outright. This also runs on the very
  # first update, since a fresh socket has no stored task_id.
  defp reset_or_keep_selection(socket, false),
    do: assign(socket, :selected_changed_file, nil)

  @impl true
  # The policy is read again before a diff opens, and the diff too when the
  # policy deleted diffs since the task was loaded, so a view opened before an
  # org-admin turned refuse_code_diffs on (or on and off) never shows it.
  def handle_event("select_changed_file", %{"path" => path}, socket) when is_binary(path) do
    task = CodeDiffPolicy.refresh_cleared_diff(socket.assigns.task)
    refused? = diffs_refused?(task)

    selected =
      if refused?, do: nil, else: next_selection(socket.assigns.selected_changed_file, task, path)

    {:noreply,
     assign(socket, task: task, diffs_refused?: refused?, selected_changed_file: selected)}
  end

  # Fail closed on a missing or non-binary "path" rather than crashing the
  # parent LiveView; the current selection is left untouched.
  @impl true
  def handle_event("select_changed_file", _params, socket), do: {:noreply, socket}

  # Clicking the file that is already open collapses it, matching what the
  # Review queue does with the same panel and the same click.
  defp next_selection(%{"path" => path}, _task, path), do: nil

  # Otherwise resolve the caller-supplied path against THIS task's own
  # changed_files. An unknown path yields nil and renders nothing — the path is
  # never echoed back into a payload, never logged, and never touches the
  # filesystem or another task.
  defp next_selection(_current, task, path), do: lookup_changed_file(task, path)

  # Defense-in-depth: even if a caller forgets to scope the task lookup at the
  # parent LiveView, the component must not render a task that doesn't belong
  # to the supplied board_id. When no board_id is given (legacy callers), fall
  # back to the unscoped lookup — but callers SHOULD always pass one.
  # A task needing review on a board whose Organization refuses code diffs
  # (W2991) never has one, so the changed-files section explains why.
  defp diffs_refused?(%{needs_review: true, column: %{board_id: board_id}}),
    do: CodeDiffPolicy.refuses_code_diffs?(board_id)

  defp diffs_refused?(_task), do: false

  defp load_task_for_board(task_id, nil), do: Tasks.get_task_for_view(task_id)

  defp load_task_for_board(task_id, board_id) do
    case Tasks.get_task_for_view(task_id) do
      nil ->
        nil

      %{column: %{board_id: ^board_id}} = task ->
        task

      _other_board ->
        nil
    end
  end

  # Used inside the inline ~H render block; analyzer regex misses predicate `?` callers.
  defp field_visible?(field_visibility, field_name) do
    Map.get(field_visibility, field_name, false)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div data-task-detail class="stride-screen" style="display: flex; flex-direction: column;">
      <%= if @task == nil do %>
        <div style={[
          "padding: 24px; text-align: center;",
          "background: var(--st-blocked-soft); color: var(--st-blocked);",
          "border: 1px solid var(--st-blocked);",
          "border-radius: 8px;"
        ]}>
          <.icon name="hero-exclamation-triangle" class="w-10 h-10 mx-auto mb-4" />
          <h3 style="font-size: 16px; font-weight: 600; margin: 0 0 6px;">
            {gettext("Task Not Found")}
          </h3>
          <p style="margin: 0; font-size: 13px;">
            {gettext("This task may have been deleted or you may not have permission to view it.")}
          </p>
        </div>
      <% else %>
        <.detail_band task={@task} can_modify={@can_modify} board_id={@board_id} />

        <div class="task-detail-layout" style="display: flex; min-height: 0;">
          <div
            data-task-detail-main
            class="task-detail-main"
            style="flex: 1; min-width: 0; padding: 18px 22px; overflow: hidden;"
          >
            <h2 style="margin: 0; font-size: 19px; font-weight: 600; letter-spacing: -0.02em; line-height: 1.3; color: var(--ink); text-wrap: pretty;">
              {@task.title}
            </h2>

            <.live_component
              module={ImportedFromComponent}
              id={ImportedFromComponent.dom_id(@task.id)}
              task={@task}
              current_scope={@current_scope}
            />

            <p
              :if={@task.description}
              style="margin: 10px 0 0; font-size: 13.5px; line-height: 1.55; color: var(--ink-2); text-wrap: pretty; white-space: pre-wrap;"
            >
              {@task.description}
            </p>

            <div
              :if={
                (@task.why || @task.what || @task.where_context) &&
                  field_visible?(@field_visibility, "context")
              }
              style="display: flex; flex-direction: column; gap: 14px; margin-top: 20px;"
            >
              <.block :if={@task.why} label={gettext("Why")}>{@task.why}</.block>
              <.block :if={@task.what} label={gettext("What")}>{@task.what}</.block>
              <.block :if={@task.where_context} label={gettext("Where")} mono>
                {@task.where_context}
              </.block>
            </div>

            <%= if @task.acceptance_criteria && field_visible?(@field_visibility, "acceptance_criteria") do %>
              <SectionHead.section_head
                title={gettext("Acceptance criteria")}
                count_label={acceptance_count_label(@task.acceptance_criteria)}
              />
              <AcceptanceChecklist.acceptance_checklist acceptance_criteria={
                @task.acceptance_criteria
              } />
            <% end %>

            <%= if @task.key_files && !Enum.empty?(@task.key_files) && field_visible?(@field_visibility, "key_files") do %>
              <SectionHead.section_head
                title={gettext("Key files")}
                count_label={Integer.to_string(length(@task.key_files))}
              />
              <ul style="display: flex; flex-direction: column; gap: 2px; margin: 0; padding: 0; list-style: none;">
                <li
                  :for={kf <- @task.key_files}
                  style="display: flex; flex-direction: column; gap: 1px; padding: 3px 0;"
                >
                  <span style="display: inline-flex; align-items: flex-start; gap: 6px; min-width: 0; color: var(--ink-2); font-family: var(--font-mono); font-size: 11.5px;">
                    <.icon name="hero-document-text" class="w-3 h-3 flex-shrink-0 mt-0.5" />
                    <span style="overflow-wrap: anywhere; min-width: 0;">{kf.file_path}</span>
                  </span>
                  <span
                    :if={kf.note}
                    style="font-size: 11px; color: var(--ink-3); padding-left: 18px;"
                  >
                    {kf.note}
                  </span>
                </li>
              </ul>
            <% end %>

            <%= if @task.patterns_to_follow && field_visible?(@field_visibility, "technical_notes") do %>
              <SectionHead.section_head title={gettext("Patterns to follow")} />
              <p style="margin: 0; font-size: 12.5px; color: var(--ink); white-space: pre-wrap; text-wrap: pretty;">
                {@task.patterns_to_follow}
              </p>
            <% end %>

            <%= if @task.database_changes && field_visible?(@field_visibility, "technical_notes") do %>
              <SectionHead.section_head title={gettext("Database changes")} />
              <p style="margin: 0; font-size: 12.5px; color: var(--ink); font-family: var(--font-mono); white-space: pre-wrap;">
                {@task.database_changes}
              </p>
            <% end %>

            <%= if @task.validation_rules && field_visible?(@field_visibility, "technical_notes") do %>
              <SectionHead.section_head title={gettext("Validation rules")} />
              <p style="margin: 0; font-size: 12.5px; color: var(--ink); white-space: pre-wrap;">
                {@task.validation_rules}
              </p>
            <% end %>

            <%= if @task.verification_steps && !Enum.empty?(@task.verification_steps) && field_visible?(@field_visibility, "verification_steps") do %>
              <SectionHead.section_head title={gettext("Verification steps")} />
              <ol style="display: flex; flex-direction: column; gap: 6px; margin: 0; padding: 0; list-style: none;">
                <li
                  :for={{step, idx} <- Enum.with_index(@task.verification_steps, 1)}
                  style="display: grid; grid-template-columns: 24px 1fr; gap: 8px;"
                >
                  <span style="color: var(--ink-4); font-size: 11.5px; font-family: var(--font-mono);">
                    {idx}.
                  </span>
                  <div style="display: flex; flex-direction: column; gap: 3px; min-width: 0;">
                    <span style="font-size: 12px; color: var(--ink); font-family: var(--font-mono); overflow-wrap: anywhere;">
                      {step.step_text}
                    </span>
                    <span
                      :if={step.expected_result}
                      style="font-size: 11px; color: var(--ink-3); overflow-wrap: anywhere;"
                    >
                      → {step.expected_result}
                    </span>
                  </div>
                </li>
              </ol>
            <% end %>

            <%= if @task.behaviour_test_matrix && !Enum.empty?(@task.behaviour_test_matrix) &&
                     field_visible?(@field_visibility, "behaviour_test_matrix") do %>
              <SectionHead.section_head
                title={gettext("Behaviour/Test Matrix")}
                count_label={Integer.to_string(length(@task.behaviour_test_matrix))}
              />
              <.behaviour_test_matrix_section rows={@task.behaviour_test_matrix} />
            <% end %>

            <%= if @task.pitfalls && !Enum.empty?(@task.pitfalls) && field_visible?(@field_visibility, "pitfalls") do %>
              <SectionHead.section_head title={gettext("Pitfalls")} />
              <ul style="display: flex; flex-direction: column; gap: 4px; margin: 0; padding-left: 18px; font-size: 12.5px; color: var(--st-blocked);">
                <li :for={pitfall <- @task.pitfalls}>{pitfall}</li>
              </ul>
            <% end %>

            <%= if @task.out_of_scope && !Enum.empty?(@task.out_of_scope) && field_visible?(@field_visibility, "out_of_scope") do %>
              <SectionHead.section_head title={gettext("Out of scope")} />
              <ul style="display: flex; flex-direction: column; gap: 4px; margin: 0; padding-left: 18px; font-size: 12.5px; color: var(--ink-3);">
                <li :for={item <- @task.out_of_scope}>{item}</li>
              </ul>
            <% end %>

            <%= if @task.security_considerations && !Enum.empty?(@task.security_considerations) && field_visible?(@field_visibility, "security_considerations") do %>
              <SectionHead.section_head title={gettext("Security considerations")} />
              <ul style="display: flex; flex-direction: column; gap: 4px; margin: 0; padding-left: 18px; font-size: 12.5px; color: var(--ink);">
                <li :for={item <- @task.security_considerations}>{item}</li>
              </ul>
            <% end %>

            <%= if @task.technology_requirements && !Enum.empty?(@task.technology_requirements) && field_visible?(@field_visibility, "technology_requirements") do %>
              <SectionHead.section_head title={gettext("Technology requirements")} />
              <ul style="display: flex; flex-wrap: wrap; gap: 6px; margin: 0; padding: 0; list-style: none;">
                <li
                  :for={tech <- @task.technology_requirements}
                  style={[
                    "display: inline-flex; align-items: center;",
                    "padding: 2px 8px; border-radius: 999px;",
                    "background: var(--surface-sunken); color: var(--ink-2);",
                    "font-size: 11.5px; font-family: var(--font-mono);",
                    "border: 1px solid var(--line);"
                  ]}
                >
                  {tech}
                </li>
              </ul>
            <% end %>

            <%= if observability_shown?(@task, @telemetry_locked?) && field_visible?(@field_visibility, "observability") do %>
              <SectionHead.section_head title={gettext("Observability")} />
              <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 12px;">
                <.block
                  :if={@task.telemetry_event && !@telemetry_locked?}
                  label={gettext("Telemetry")}
                  mono
                >
                  {@task.telemetry_event}
                </.block>
                <.block
                  :if={@task.metrics_to_track && !@telemetry_locked?}
                  label={gettext("Metrics")}
                  mono
                >
                  {@task.metrics_to_track}
                </.block>
                <.block :if={@task.logging_requirements} label={gettext("Logging")} mono>
                  {@task.logging_requirements}
                </.block>
              </div>
            <% end %>

            <%= if (@task.error_user_message || @task.error_on_failure) && field_visible?(@field_visibility, "error_handling") do %>
              <SectionHead.section_head title={gettext("Error handling")} />
              <div style="display: flex; flex-direction: column; gap: 6px; font-size: 12.5px;">
                <div :if={@task.error_user_message} style="white-space: pre-wrap; color: var(--ink);">
                  {@task.error_user_message}
                </div>
                <div :if={@task.error_on_failure} style="font-size: 11.5px; color: var(--ink-3);">
                  {gettext("On failure")}: {@task.error_on_failure}
                </div>
              </div>
            <% end %>

            <%= if @task.dependencies && !Enum.empty?(@task.dependencies) do %>
              <SectionHead.section_head title={gettext("Dependencies")} />
              <.dependencies_section dependencies={@task.dependencies} />
            <% end %>

            <%= if @task.testing_strategy && map_size(@task.testing_strategy) > 0 && field_visible?(@field_visibility, "testing_strategy") do %>
              <SectionHead.section_head title={gettext("Testing strategy")} />
              <.checklist_section testing_strategy={@task.testing_strategy} />
            <% end %>

            <%= if @task.integration_points && map_size(@task.integration_points) > 0 && field_visible?(@field_visibility, "integration_points") do %>
              <SectionHead.section_head title={gettext("Integration points")} />
              <.integration_points_section integration_points={@task.integration_points} />
            <% end %>

            <%= if @task.technical_details && map_size(@task.technical_details) > 0 && field_visible?(@field_visibility, "technical_details") do %>
              <SectionHead.section_head title={gettext("Technical details")} />
              <.technical_details_section technical_details={@task.technical_details} />
            <% end %>

            <%= if @task.status == :completed && (@task.actual_complexity || @task.actual_files_changed || @task.time_spent_minutes) do %>
              <SectionHead.section_head title={gettext("Actual vs estimated")} />
              <.actual_vs_estimated_section task={@task} />
            <% end %>

            <%= if @task.needs_review && @task.review_status do %>
              <SectionHead.section_head title={gettext("Review status")} />
              <.review_status_section task={@task} />
            <% end %>

            <%= if review_panel_visible?(@task) do %>
              <SectionHead.section_head title={gettext("Review report")} />
              <ReviewReportPanel.review_report_panel task={@task} />
            <% end %>

            <%= if explorer_panel_visible?(@task) do %>
              <SectionHead.section_head title={gettext("Explorer result")} />
              <.explorer_result_section explorer_result={@task.explorer_result} />
            <% end %>

            <%= if @task.workflow_steps && @task.workflow_steps != [] do %>
              <SectionHead.section_head title={gettext("Workflow steps")} />
              <.workflow_steps_section steps={@task.workflow_steps} />
            <% end %>

            <%= if completion_panel_visible?(@task) do %>
              <SectionHead.section_head title={gettext("Completion")} />
              <.completion_section task={@task} />
            <% end %>

            <.changed_files_section
              task={@task}
              diffs_refused?={@diffs_refused?}
              selected_changed_file={@selected_changed_file}
              target={@myself}
            />

            <%= if @task.type == :goal && length(@task.children || []) > 0 do %>
              <SectionHead.section_head
                title={gettext("Children")}
                count_label={Integer.to_string(length(@task.children))}
              />
              <.child_tasks_section children={@task.children} />
            <% end %>

            <.live_component
              module={AttachmentsComponent}
              id={AttachmentsComponent.dom_id(:view, @task.id)}
              task_id={@task.id}
              board_id={@task.column.board_id}
              current_scope={@current_scope}
            />

            <SectionHead.section_head title={gettext("History")} />
            <%!-- The section head above is this block's heading; the log's own
            would repeat it. --%>
            <TaskActivityLog.activity_log histories={@task.task_histories} heading={false} />

            <.live_component
              module={CommentThreadComponent}
              id={CommentThreadComponent.dom_id(:view, @task.id)}
              task_id={@task.id}
              current_scope={@current_scope}
            />
          </div>

          <.task_detail_aside task={@task} can_modify={@can_modify} board_id={@board_id} />
        </div>
      <% end %>
    </div>
    """
  end

  # --- Helpers ------------------------------------------------------------

  defp acceptance_count_label(criteria) when is_binary(criteria) do
    total =
      criteria
      |> String.split("\n", trim: true)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> length()

    "0/#{total}"
  end

  defp acceptance_count_label(_), do: nil

  # The top band (TaskDetailBand, with pretty_meta/2) and the labelled text
  # block (TextBlock) moved to their own component modules for the same reason.
  #
  # The right-rail metadata aside — and the helpers only it used:
  # author_avatar/1, user_display_name/1, palette_for_user/1,
  # parent_goal_loaded?/1, board_name_for/1 and needs_review_pill_style/0 —
  # moved to KanbanWeb.TaskLive.Components.TaskDetailAside in W2006 to bring
  # this module back under the size guidance in AGENTS.md. Import from there,
  # not from here. The interactive surface deliberately stayed: handle_event/3
  # and the selected_changed_file state cannot live in a function component.
end
