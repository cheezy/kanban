defmodule KanbanWeb.GoalLive.Show do
  @moduledoc """
  Per-goal view page rendered at `/boards/:id/goals/:goal_id`. Scaffold
  introduced in W551 — body composition (header / child tree / metadata
  panel / activity log) is wired up in W552.

  Mounts inside the `:require_authenticated_user` live_session, looks
  the board up scope-aware via `Kanban.Boards.get_board/2`, then loads
  the goal via `Kanban.Tasks.get_task_for_view/1` while verifying the
  goal belongs to that board and is of type `:goal`. Unauthorized or
  type-mismatched access redirects back to `/boards` with a flash —
  matching the contract that `BoardLive.Show.handle_board_not_found/1`
  uses for every other scope-protected board route.

  Once connected, the page follows its board's PubSub topics through
  `KanbanWeb.GoalLive.LiveUpdates` and reloads when the goal or one of its
  children changes (D457). The goal's own files show in the same Attachments
  section a task's details have, above the activity log (W3444).
  """
  use KanbanWeb, :live_view

  alias Kanban.Boards
  alias Kanban.Tasks
  alias KanbanWeb.AvatarPalette
  alias KanbanWeb.GoalChildRow
  alias KanbanWeb.GoalLive.LiveUpdates
  alias KanbanWeb.GoalLive.SidebarVelocity
  alias KanbanWeb.GoalProgressHeader
  alias KanbanWeb.GoalSidebar
  alias KanbanWeb.TaskActivityLog
  alias KanbanWeb.TaskLive.AttachmentsComponent

  # Section render order — mirrors the column flow on the board. Children
  # are bucketed by `bucket_for/1`, which reads the preloaded
  # `task.column.name`, so blocked tasks land in their own column's
  # bucket (with the per-card "Blocked" pill flagging state) rather than
  # surfacing in a separate section.
  @status_order [:backlog, :ready, :in_progress, :review, :completed]

  @impl true
  def mount(%{"id" => board_id, "goal_id" => goal_id}, _session, socket) do
    case load_goal_view(socket, board_id, goal_id) do
      {:ok, board, goal, children} ->
        {:ok,
         socket
         |> LiveUpdates.subscribe(board.id)
         |> assign_goal_view(board, goal, children)}

      {:error, _reason} ->
        {:ok, redirect_not_found(socket)}
    end
  end

  @impl true
  def handle_event("open_child", %{"id" => id}, socket) do
    {:noreply,
     push_navigate(socket,
       to: ~p"/boards/#{socket.assigns.board}/tasks/#{id}/edit"
     )}
  end

  # Board-topic messages go to LiveUpdates, which schedules :refresh_goal for
  # the ones that change this goal and ignores the rest.
  @impl true
  def handle_info(:refresh_goal, socket),
    do: {:noreply, socket |> LiveUpdates.refreshed() |> reload_goal_view()}

  # The Attachments section is a live component, which cannot keep its own flash.
  def handle_info({AttachmentsComponent, {:flash, kind, message}}, socket),
    do: {:noreply, put_flash(socket, kind, message)}

  def handle_info(message, socket), do: {:noreply, LiveUpdates.handle(message, socket)}

  # The reload repeats mount's own lookups, access check included, so it
  # never renders anything from a broadcast payload.
  defp reload_goal_view(%{assigns: %{goal_gone?: true}} = socket), do: socket

  defp reload_goal_view(socket) do
    %{board: board, goal: goal} = socket.assigns

    case load_goal_view(socket, board.id, goal.id) do
      {:ok, board, goal, children} -> assign_goal_view(socket, board, goal, children)
      {:error, :board} -> LiveUpdates.access_lost(socket)
      {:error, :goal} -> LiveUpdates.goal_deleted(socket)
    end
  end

  defp load_goal_view(socket, board_id, goal_id) do
    user = socket.assigns.current_scope.user

    case Boards.get_board(board_id, user) do
      {:ok, board} -> load_goal(user, board, goal_id)
      {:error, _reason} -> {:error, :board}
    end
  end

  defp load_goal(user, board, goal_id) do
    case fetch_goal(goal_id, board.id) do
      {:ok, goal} -> {:ok, board, goal, Tasks.list_children_for_goal(user, goal.id)}
      :error -> {:error, :goal}
    end
  end

  defp assign_goal_view(socket, board, goal, children) do
    contributors = contributors_for(goal, children)

    socket
    |> assign(:board, board)
    |> assign(:goal, goal)
    |> assign(:children, children)
    |> assign(:page_title, page_title(goal))
    |> assign_grouping(children)
    |> assign(:contributors, contributors)
    |> assign(:metrics, sidebar_metrics(goal, children, contributors))
  end

  defp assign_grouping(socket, children) do
    by_status = group_by_status(children)

    socket
    |> assign(:children_by_status, by_status)
    |> assign(:flow, build_flow(by_status))
    |> assign(:status_sections, status_sections(by_status))
  end

  defp redirect_not_found(socket) do
    socket
    |> put_flash(:error, gettext("Goal not found"))
    |> push_navigate(to: ~p"/boards")
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} board={@board}>
      <:breadcrumbs>
        <.link navigate={~p"/boards"} style="color: var(--ink-3); text-decoration: none;">
          {gettext("Workspace")}
        </.link>
        <span style="color: var(--ink-4);">/</span>
        <.link navigate={~p"/boards"} style="color: var(--ink-3); text-decoration: none;">
          {gettext("Boards")}
        </.link>
        <span style="color: var(--ink-4);">/</span>
        <.link
          navigate={~p"/boards/#{@board}"}
          style="color: var(--ink-3); text-decoration: none;"
        >
          {@board.name}
        </.link>
        <span style="color: var(--ink-4);">/</span>
        <span class="ident" style="color: var(--ink); font-weight: 500;">
          {@goal.identifier}
        </span>
      </:breadcrumbs>

      <div data-goal-show class="stride-screen">
        <header style={[
          "padding: 18px 28px 4px;",
          "display: flex; align-items: baseline; gap: 12px; flex-wrap: wrap;"
        ]}>
          <span style="flex: 1;" />
          <.link
            navigate={~p"/boards/#{@board}"}
            style={[
              "display: inline-flex; align-items: center; gap: 4px;",
              "font-size: 12px; color: var(--ink-2); text-decoration: none;"
            ]}
          >
            <.icon name="hero-arrow-left" class="w-3 h-3" /> {gettext("Back to Board")}
          </.link>
        </header>

        <GoalProgressHeader.goal_progress_header
          goal={@goal}
          flow={@flow}
          contributors={@contributors}
        />

        <div class="goal-detail-layout" style="display: flex; align-items: stretch; min-height: 0;">
          <section
            data-goal-hierarchy
            style={[
              "flex: 1; min-width: 0; padding: 14px 24px; overflow-y: auto;",
              "background: var(--surface);"
            ]}
          >
            <div style="display: flex; align-items: center; gap: 10px; margin-bottom: 8px;">
              <span class="ucase" style="font-size: 10px; color: var(--ink-3);">
                {gettext("Hierarchy")}
              </span>
              <span class="ident" style="font-size: 11px; color: var(--ink-3);">
                {ngettext("%{count} child", "%{count} children", length(@children),
                  count: length(@children)
                )}
              </span>
            </div>

            <div
              :if={@children == []}
              style={[
                "padding: 24px; text-align: center;",
                "background: var(--surface-sunken); border-radius: 8px;",
                "color: var(--ink-3); font-size: 12px; font-style: italic;"
              ]}
            >
              {gettext("This goal has no children yet.")}
            </div>

            <div
              :if={@children != []}
              style={[
                "background: var(--surface); border: 1px solid var(--line);",
                "border-radius: 8px; overflow: hidden;"
              ]}
            >
              <div :for={{status, items} <- @status_sections} data-goal-section={status}>
                <div style={[
                  "padding: 7px 14px; display: flex; align-items: center; gap: 8px;",
                  "background: var(--surface-sunken);",
                  "border-bottom: 1px solid var(--line);"
                ]}>
                  <span
                    aria-hidden="true"
                    style={[
                      "width: 6px; height: 6px; border-radius: 50%;",
                      "background: #{status_dot(status)};"
                    ]}
                  ></span>
                  <span style="font-size: 11.5px; font-weight: 600; color: var(--ink);">
                    {status_label(status)}
                  </span>
                  <span class="ident" style="font-size: 11px; color: var(--ink-3);">
                    {length(items)}
                  </span>
                </div>
                <GoalChildRow.goal_child_row
                  :for={child <- items}
                  task={child}
                  on_click="open_child"
                />
              </div>
            </div>
          </section>

          <GoalSidebar.goal_sidebar metrics={@metrics} />
        </div>

        <div
          data-goal-attachments
          style="padding: 0 24px 18px; border-top: 1px solid var(--line); background: var(--surface);"
        >
          <.live_component
            module={AttachmentsComponent}
            id={AttachmentsComponent.dom_id(:view, @goal.id)}
            task_id={@goal.id}
            board_id={@board.id}
            current_scope={@current_scope}
          />
        </div>

        <section
          data-goal-activity
          style={[
            "padding: 14px 24px; border-top: 1px solid var(--line);",
            "background: var(--surface);"
          ]}
        >
          <TaskActivityLog.activity_log histories={@goal.task_histories || []} />
        </section>
      </div>
    </Layouts.app>
    """
  end

  # --- Private -----------------------------------------------------------

  defp fetch_goal(goal_id, board_id) do
    case parse_id(goal_id) do
      {:ok, id} ->
        case Tasks.get_task_for_view(id) do
          %{type: :goal, column: %{board_id: ^board_id}} = goal -> {:ok, goal}
          _ -> :error
        end

      :error ->
        :error
    end
  end

  defp parse_id(value) when is_integer(value), do: {:ok, value}

  defp parse_id(value) when is_binary(value) do
    case Integer.parse(value) do
      {n, ""} -> {:ok, n}
      _ -> :error
    end
  end

  defp parse_id(_), do: :error

  defp page_title(%{identifier: id, title: title}) when is_binary(id) and is_binary(title),
    do: "#{id} · #{title}"

  defp page_title(_), do: gettext("Goal")

  # Group children by the workflow column they currently live in rather
  # than by `Task.status`. This way a `:blocked` task surfaces under the
  # column where it actually sits (Backlog / Doing / Review / etc.) with
  # the per-card "Blocked" pill flagging its state — instead of being
  # split off into a dedicated section that fragments the goal view.
  defp group_by_status(children) do
    Enum.group_by(children, &bucket_for/1)
  end

  defp bucket_for(%{column: %{name: name}}) when is_binary(name) do
    case String.downcase(name) do
      "backlog" -> :backlog
      "ready" -> :ready
      "doing" -> :in_progress
      "review" -> :review
      "done" -> :completed
      _ -> :backlog
    end
  end

  defp bucket_for(_), do: :backlog

  defp status_sections(by_status) do
    Enum.flat_map(@status_order, fn status ->
      case Map.get(by_status, status, []) do
        [] -> []
        items -> [{status, items}]
      end
    end)
  end

  defp build_flow(by_status) do
    counts =
      Map.new(@status_order, fn status ->
        {flow_key(status), length(Map.get(by_status, status, []))}
      end)

    Map.put(counts, :total, Enum.sum(Map.values(counts)))
  end

  defp flow_key(:in_progress), do: :doing
  defp flow_key(:completed), do: :done
  defp flow_key(other), do: other

  defp status_label(:backlog), do: gettext("Backlog")
  defp status_label(:ready), do: gettext("Ready")
  defp status_label(:in_progress), do: gettext("Doing")
  defp status_label(:review), do: gettext("Review")
  defp status_label(:completed), do: gettext("Done")
  defp status_label(_), do: gettext("Open")

  defp status_dot(:backlog), do: "var(--st-backlog)"
  defp status_dot(:ready), do: "var(--st-ready)"
  defp status_dot(:in_progress), do: "var(--st-doing)"
  defp status_dot(:review), do: "var(--st-review)"
  defp status_dot(:completed), do: "var(--st-done)"
  defp status_dot(_), do: "var(--ink-4)"

  # Distinct list of humans + agents who touched the goal or any of its
  # children — drives the "Working on it" MemberStack in the hero band.
  # Order: humans (in goal-first, child-position order) then agents.
  defp contributors_for(goal, children) do
    tasks = [goal | children]
    human_avatars(tasks) ++ agent_avatars(tasks)
  end

  defp human_avatars(tasks) do
    tasks
    |> Enum.flat_map(&users_from/1)
    |> Enum.uniq_by(& &1.id)
    |> Enum.map(&user_to_avatar/1)
  end

  defp agent_avatars(tasks) do
    tasks
    |> Enum.flat_map(&agents_from/1)
    |> Enum.uniq()
    |> Enum.map(&agent_to_avatar/1)
  end

  defp users_from(task) do
    Enum.reject(
      [Map.get(task, :assigned_to), Map.get(task, :created_by)],
      &(is_nil(&1) or match?(%Ecto.Association.NotLoaded{}, &1))
    )
  end

  defp agents_from(task) do
    [Map.get(task, :created_by_agent), Map.get(task, :completed_by_agent)]
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  defp user_to_avatar(user) do
    %{
      kind: :human,
      name: user.name || user.email || "?",
      palette: AvatarPalette.for_human(user.id)
    }
  end

  defp agent_to_avatar(name) do
    %{kind: :agent, name: name, palette: AvatarPalette.for_agent(name)}
  end

  # --- Sidebar metric pack ---------------------------------------------

  defp sidebar_metrics(goal, children, contributors) do
    counts = sidebar_counts(children, length(contributors))

    counts
    |> Map.merge(sidebar_time_metrics(goal, children))
    |> Map.merge(SidebarVelocity.build(goal, children))
  end

  # Ready, in-flight and backlog come from the column a child sits in, the
  # same buckets the hierarchy sections use: `Task.status` has no :ready or
  # :review value, so a task in the Ready column is :open and one in Review
  # may be :open or :in_progress. A blocked child still counts in its
  # column's bucket, because the section for that column lists it, and
  # Blocked counts it again: Blocked overlaps the other rows rather than
  # being a bucket of its own. Done stays the children whose status is
  # :completed.
  defp sidebar_counts(children, contributor_count) do
    done = Enum.count(children, &(Map.get(&1, :status) == :completed))
    blocked = Enum.count(children, &(Map.get(&1, :status) == :blocked))
    total = length(children)

    children
    |> column_bucket_counts()
    |> Map.merge(%{
      percent: completion_percent(done, total),
      done: done,
      total: total,
      blocked: blocked,
      contributor_count: contributor_count
    })
  end

  defp column_bucket_counts(children) do
    buckets = Enum.frequencies_by(children, &bucket_for/1)

    %{
      backlog: Map.get(buckets, :backlog, 0),
      ready: Map.get(buckets, :ready, 0),
      in_flight: Map.get(buckets, :in_progress, 0) + Map.get(buckets, :review, 0)
    }
  end

  defp completion_percent(_done, 0), do: 0
  defp completion_percent(done, total), do: round(done / total * 100)

  defp sidebar_time_metrics(goal, children) do
    completed = Enum.filter(children, &(Map.get(&1, :status) == :completed))
    total_minutes = sum_time_spent(children)
    done_count = length(completed)

    %{
      days_in_flight: days_in_flight(goal, children),
      time_spent_minutes: total_minutes,
      avg_cycle_minutes: avg_minutes(sum_time_spent(completed), done_count),
      last_activity: last_activity(goal, children)
    }
  end

  defp days_in_flight(goal, children) do
    earliest =
      [goal | children]
      |> Enum.map(&Map.get(&1, :claimed_at))
      |> Enum.reject(&is_nil/1)
      |> Enum.min(DateTime, fn -> nil end)

    case earliest do
      nil -> nil
      %DateTime{} = dt -> max(DateTime.diff(DateTime.utc_now(), dt, :second) |> div(86_400), 0)
    end
  end

  defp sum_time_spent(tasks) do
    tasks
    |> Enum.map(&Map.get(&1, :time_spent_minutes))
    |> Enum.reject(&is_nil/1)
    |> Enum.sum()
  end

  defp avg_minutes(_total, 0), do: nil
  defp avg_minutes(total, count), do: div(total, count)

  defp last_activity(goal, children) do
    [goal | children]
    |> Enum.map(&Map.get(&1, :updated_at))
    |> Enum.reject(&is_nil/1)
    |> Enum.max(NaiveDateTime, fn -> nil end)
  end
end
