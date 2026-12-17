defmodule KanbanWeb.TaskCard do
  @moduledoc """
  Rich task tile shown inside a kanban column. Mirrors the `TaskCard`
  JSX block at lines 45-188 of
  `design_handoff_stride/design_source/screens/board-kanban.jsx`.

  Renders type icon + identifier + priority dot + claimed/completed/
  author avatar + title + optional goal chip + per-column footer
  (doing-hook chip, review diff+tests, backlog/ready meta, done cycle
  time). A `dense` variant tightens padding for compact columns. When
  `task.type == :goal`, delegates to `KanbanWeb.GoalCard.goal_card/1`.

  ## Expected task shape

  The component uses `Map.get/3` so it works on both `%Kanban.Tasks.Task{}`
  structs (with the canonical fields `:identifier`, `:type`, `:priority`,
  `:title`) and on plain maps assembled by the LiveView for fields the
  schema doesn't carry directly (`:claimed_by`, `:completed_by`,
  `:author`, `:goal`, `:hook`, `:diff`, `:tests_passed`,
  `:tests_total`, `:labels`). `:labels` is a list of `%Kanban.Labels.Label{}`
  (or `%{name, color}` maps); up to three render as chips plus a `+N`
  overflow count, and a missing or unloaded value renders none. Each avatar field, when present, is a
  `%{kind, name, palette}` map ready to pass to
  `KanbanWeb.Avatar.avatar/1`.
  """
  use KanbanWeb, :html

  import KanbanWeb.TaskVisuals

  alias KanbanWeb.Avatar
  alias KanbanWeb.GoalCard
  alias KanbanWeb.LabelChip

  @doc """
  Renders a task card.

  ## Attrs

    * `task` — task struct or map (see module @moduledoc for fields).
      Required.
    * `column` — the column atom this card is rendered in
      (`:backlog | :ready | :doing | :review | :done`). Drives the
      per-column footer rendering. Default `:backlog`.
    * `dense` — when true, tighter padding and gap. Default false.
    * `show_move_to_ready` — when true, renders a right-aligned
      "Move to Ready" arrow button in the card's bottom row (sending the
      `move_task_to_ready` event). The caller decides eligibility (Backlog
      column by name, modify access, a Ready column exists); goal cards
      never render it. Default false.
    * `read_only` — when true, the card shows a plain cursor rather than a
      grab cursor, for a card that can never be dragged. A goal card passes
      it on to `KanbanWeb.GoalCard`. Default false.
    * `review_pill_in_review` — when true, a task that needs a human review
      keeps its "review" pill in the Review column too (the `/demo` board).
      Default false.
  """
  attr :task, :map, required: true
  attr :column, :atom, default: :backlog
  attr :dense, :boolean, default: false
  attr :board_id, :any, default: nil
  attr :show_move_to_ready, :boolean, default: false
  attr :read_only, :boolean, default: false
  attr :review_pill_in_review, :boolean, default: false

  def task_card(assigns) do
    if assigns.task.type == :goal do
      ~H"""
      <GoalCard.goal_card task={@task} column={@column} dense={@dense} read_only={@read_only} />
      """
    else
      regular_card(assigns)
    end
  end

  defp regular_card(assigns) do
    goal = Map.get(assigns.task, :goal)

    assigns =
      assigns
      |> assign(:goal, goal)
      |> assign(:padding, if(assigns.dense, do: "6px 8px", else: "8px 10px"))
      |> assign(:gap, if(assigns.dense, do: 4, else: 6))
      |> assign(:left_border, left_border_for(goal))

    ~H"""
    <article style={[
      "background: var(--surface); border: 1px solid var(--line);",
      "border-radius: 6px; padding: #{@padding};",
      "box-shadow: var(--shadow-sm);",
      "display: flex; flex-direction: column; gap: #{@gap}px;",
      "cursor: #{if @read_only, do: "default", else: "grab"};",
      "position: relative; overflow: visible;",
      "border-left: #{@left_border};"
    ]}>
      <.top_row task={@task} column={@column} />
      <.title_row task={@task} column={@column} />
      <LabelChip.label_chips labels={card_labels(@task)} max={3} size={:sm} />
      <p
        :if={Map.get(@task, :type) == :goal and present_text?(Map.get(@task, :description))}
        style={[
          "margin: 0; font-size: 11.5px; line-height: 1.45;",
          "color: var(--ink-3); text-wrap: pretty;",
          "display: -webkit-box; -webkit-line-clamp: 2; -webkit-box-orient: vertical;",
          "overflow: hidden;"
        ]}
      >
        {@task.description}
      </p>
      <.goal_chip :if={@goal} goal={@goal} board_id={@board_id} />
      <.review_footer :if={@column == :review} task={@task} pill={@review_pill_in_review} />
      <.done_footer :if={@column == :done} task={@task} />
      <.backlog_meta
        :if={(@column in [:backlog, :ready, :doing] and not @dense) or @show_move_to_ready}
        task={@task}
        show_move_to_ready={@show_move_to_ready}
      />
    </article>
    """
  end

  # --- Sub-renderers -------------------------------------------------------

  attr :task, :map, required: true
  attr :column, :atom, required: true

  defp top_row(assigns) do
    ~H"""
    <div style="display: flex; align-items: center; gap: 6px; min-height: 16px; padding-left: 10px;">
      <.type_icon type={@task.type} icon_class="w-3 h-3" />
      <span class="ident" style="font-size: 10.5px;">{@task.identifier}</span>
      <.priority_dot priority={@task.priority} />
      <span
        :if={Map.get(@task, :status) == :blocked}
        class="tooltip"
        style="display: inline-flex; align-items: center; color: var(--st-blocked);"
        data-tip={gettext("Blocked")}
        role="img"
        aria-label={gettext("Blocked")}
      >
        <.icon name="hero-no-symbol" class="w-2.5 h-2.5" />
      </span>
    </div>
    """
  end

  attr :task, :map, required: true
  attr :column, :atom, required: true

  defp title_row(assigns) do
    assigns = assign(assigns, :primary_avatar, primary_avatar(assigns.task, assigns.column))

    ~H"""
    <div style="display: flex; align-items: flex-start; gap: 6px;">
      <div style={[
        "flex: 1; min-width: 0;",
        "font-size: 12.5px; line-height: 1.35; letter-spacing: -0.005em;",
        "color: var(--ink); font-weight: 500; text-wrap: pretty;",
        "overflow-wrap: anywhere;"
      ]}>
        {@task.title}
      </div>
      <Avatar.avatar
        :if={@primary_avatar}
        kind={@primary_avatar.kind}
        name={@primary_avatar.name}
        palette={Map.get(@primary_avatar, :palette)}
        size={16}
      />
    </div>
    """
  end

  attr :goal, :map, required: true
  attr :board_id, :any, default: nil

  defp goal_chip(assigns) do
    goal_id = Map.get(assigns.goal, :id)
    clickable? = not is_nil(assigns.board_id) and not is_nil(goal_id)

    assigns =
      assigns
      |> assign(:goal_id, goal_id)
      |> assign(:clickable?, clickable?)

    ~H"""
    <div
      data-goal-chip
      phx-click={@clickable? && "open_goal"}
      phx-value-board-id={@clickable? && @board_id}
      phx-value-goal-id={@clickable? && @goal_id}
      style={[
        "display: inline-flex; align-items: center; gap: 4px;",
        "font-size: 10.5px; color: #{Map.get(@goal, :ink, "var(--ink-3)")};",
        "align-self: flex-start;",
        if(@clickable?, do: "cursor: pointer;", else: "")
      ]}
    >
      <.icon name="hero-flag" class="w-2.5 h-2.5" />
      <%!-- D214: no opacity on this identifier — it composited --ink-3 to 3.99:1
      in light mode, under the 4.5:1 floor that token carries. The chip already
      reads quieter than the card title via size (10px) and the muted token. --%>
      <span class="ident" style="font-size: 10px;">
        {Map.get(@goal, :identifier) || @goal_id}
      </span>
      <span style="overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 130px;">
        {Map.get(@goal, :short) || Map.get(@goal, :name)}
      </span>
    </div>
    """
  end

  attr :task, :map, required: true
  attr :pill, :boolean, default: false

  defp review_footer(assigns) do
    skipped? = Map.get(assigns.task, :reviewer_skipped?, false)
    changes_requested? = Map.get(assigns.task, :review_status) == :changes_requested

    assigns =
      assigns
      |> assign(:skipped?, skipped?)
      |> assign(:skip_reason, Map.get(assigns.task, :reviewer_skip_reason))
      |> assign(:criteria, Map.get(assigns.task, :criteria_checked))
      |> assign(:issues, Map.get(assigns.task, :issues_found))
      |> assign(:files, Map.get(assigns.task, :files_changed_count))
      |> assign(:changes_requested?, changes_requested?)
      |> assign(:pill?, assigns.pill and Map.get(assigns.task, :needs_review, false))

    ~H"""
    <div
      :if={(@changes_requested? or (@skipped? or @criteria)) || @issues || @files || @pill?}
      style={[
        "display: flex; align-items: center; gap: 8px; flex-wrap: wrap;",
        "font-size: 10.5px; color: var(--ink-3);"
      ]}
    >
      <span
        :if={@changes_requested?}
        class="tooltip"
        style={[
          "display: inline-flex; align-items: center; gap: 3px;",
          "padding: 1px 6px; border-radius: 999px;",
          "background: var(--st-blocked-soft, oklch(96% 0.04 25));",
          "color: var(--st-blocked, oklch(50% 0.18 25));",
          "font-weight: 600;"
        ]}
        data-tip={gettext("Reviewer requested changes — awaiting agent")}
      >
        <.icon name="hero-arrow-uturn-left" class="w-2.5 h-2.5" />
        {gettext("changes requested")}
      </span>
      <span
        :if={@skipped?}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px; color: var(--ink-3);"
        data-tip={gettext("Reviewer was skipped — self-reviewed by the author")}
      >
        <.icon name="hero-no-symbol" class="w-2.5 h-2.5" />
        {gettext("self-reviewed")}{if @skip_reason, do: " · #{format_reason(@skip_reason)}", else: ""}
      </span>

      <span
        :if={not @skipped? and @criteria}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Acceptance criteria checked by the reviewer")}
      >
        <.icon name="hero-check" class="w-2.5 h-2.5" />
        {ngettext("%{count} criterion", "%{count} criteria", @criteria, count: @criteria)}
      </span>

      <span
        :if={not @skipped? and is_integer(@issues)}
        class="tooltip"
        style={[
          "display: inline-flex; align-items: center; gap: 3px;",
          "color: #{issues_color(@issues)};"
        ]}
        data-tip={gettext("Issues found by the reviewer")}
      >
        <.icon name={issues_icon(@issues)} class="w-2.5 h-2.5" />
        {ngettext("%{count} issue", "%{count} issues", @issues, count: @issues)}
      </span>

      <span
        :if={@files}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Files changed")}
      >
        <.icon name="hero-document" class="w-2.5 h-2.5" />
        {ngettext("%{count} file", "%{count} files", @files, count: @files)}
      </span>
      <.review_pill :if={@pill?} />
    </div>
    """
  end

  attr :task, :map, required: true

  defp done_footer(assigns) do
    cycle = Map.get(assigns.task, :cycle_time)
    files = Map.get(assigns.task, :files_changed_count)
    actual = Map.get(assigns.task, :actual_complexity)

    assigns =
      assigns
      |> assign(:cycle, cycle)
      |> assign(:files, files)
      |> assign(:actual, actual)

    ~H"""
    <div
      :if={@cycle || @files || @actual}
      style={[
        "display: flex; align-items: center; gap: 8px; flex-wrap: wrap;",
        "font-size: 10.5px; color: var(--ink-3);"
      ]}
    >
      <span
        :if={@cycle}
        class="ident tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Cycle time — elapsed from claim to completion")}
      >
        <.icon name="hero-clock" class="w-2.5 h-2.5" />
        {gettext("cycle %{time}", time: @cycle)}
      </span>

      <span
        :if={@files}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Files changed")}
      >
        <.icon name="hero-document" class="w-2.5 h-2.5" />
        {ngettext("%{count} file", "%{count} files", @files, count: @files)}
      </span>

      <span
        :if={@actual}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Actual complexity recorded after completion")}
      >
        {gettext("actual: %{size}", size: Atom.to_string(@actual))}
      </span>
    </div>
    """
  end

  attr :task, :map, required: true
  attr :show_move_to_ready, :boolean, default: false

  defp backlog_meta(assigns) do
    key_files = Map.get(assigns.task, :key_files_count)
    deps = Map.get(assigns.task, :deps_count)
    acceptance = Map.get(assigns.task, :acceptance_count)
    needs_review = Map.get(assigns.task, :needs_review, false)

    assigns =
      assigns
      |> assign(:key_files, key_files)
      |> assign(:deps, deps)
      |> assign(:acceptance, acceptance)
      |> assign(:needs_review, needs_review)
      |> assign(:any_meta?, key_files || deps || acceptance || needs_review)

    ~H"""
    <div
      :if={@any_meta? || @show_move_to_ready}
      style={[
        "display: flex; align-items: center; gap: 8px;",
        "color: var(--ink-3); font-size: 10.5px;"
      ]}
    >
      <span
        :if={@key_files}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Key files this task will modify")}
      >
        <.icon name="hero-document" class="w-2.5 h-2.5" />{@key_files}
      </span>
      <span
        :if={@deps && @deps > 0}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px; color: var(--st-blocked);"
        data-tip={gettext("Open dependencies blocking this task")}
      >
        <.icon name="hero-link" class="w-2.5 h-2.5" />{@deps}
      </span>
      <span
        :if={@acceptance}
        class="tooltip"
        style="display: inline-flex; align-items: center; gap: 3px;"
        data-tip={gettext("Acceptance criteria defined for this task")}
      >
        <.icon name="hero-check" class="w-2.5 h-2.5" />{@acceptance}
      </span>
      <.review_pill :if={@needs_review} />
      <.move_to_ready_button
        :if={@show_move_to_ready}
        task_id={Map.get(@task, :id)}
        push_right={not @needs_review}
      />
    </div>
    """
  end

  defp review_pill(assigns) do
    ~H"""
    <span
      class="tooltip"
      style={[
        "margin-left: auto; padding: 0 5px; border-radius: 3px;",
        "background: var(--st-review-soft); color: var(--st-review);",
        "font-family: var(--font-mono); font-size: 9.5px; font-weight: 600;"
      ]}
      data-tip={gettext("Requires a human review before moving to Done")}
    >
      {gettext("review")}
    </span>
    """
  end

  attr :task_id, :any, required: true
  attr :push_right, :boolean, default: true

  # Hover/focus-revealed arrow that sends the task to the bottom of Ready.
  # Its own phx-click is the closest binding, so the surrounding view_task
  # wrapper never fires; the `move-to-ready` class is in the Sortable filter
  # (assets/js/hooks/sortable.js) so a press never starts a drag. Below md
  # it stays visible, like the board's task-actions, for touch users.
  defp move_to_ready_button(assigns) do
    ~H"""
    <button
      type="button"
      id={"move-to-ready-#{@task_id}"}
      phx-click="move_task_to_ready"
      phx-value-id={@task_id}
      aria-label={gettext("Move to Ready")}
      title={gettext("Move to Ready")}
      style={if @push_right, do: "margin-left: auto;", else: ""}
      class={[
        "move-to-ready inline-flex items-center justify-center",
        "min-h-11 min-w-11 md:min-h-0 md:min-w-0 p-1 rounded cursor-pointer",
        "text-[var(--ink-3)] hover:text-[var(--ink)] hover:bg-[var(--surface-sunken)]",
        "opacity-100 md:opacity-0 md:group-hover:opacity-100 md:group-focus-within:opacity-100",
        "focus-visible:opacity-100 transition-opacity",
        "focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2",
        "phx-click-loading:cursor-wait phx-click-loading:pointer-events-none"
      ]}
    >
      <.icon name="hero-arrow-right" class="w-3.5 h-3.5" />
    </button>
    """
  end

  # --- Helpers -------------------------------------------------------------

  defp card_labels(task) do
    case Map.get(task, :labels) do
      labels when is_list(labels) -> labels
      _ -> []
    end
  end

  # The primary avatar slot at the top-right of the card: prefer
  # claimed_by, then column-dependent completed_by, then author.
  defp primary_avatar(task, column) do
    claimed = Map.get(task, :claimed_by)
    completed = Map.get(task, :completed_by)
    author = Map.get(task, :author)

    cond do
      claimed -> claimed
      column in [:review, :done] and completed -> completed
      author -> author
      true -> nil
    end
  end

  defp left_border_for(nil), do: "1px solid var(--line)"
  defp left_border_for(%{color: color}), do: "3px solid #{color}"
  defp left_border_for(_), do: "1px solid var(--line)"

  defp issues_color(0), do: "var(--st-done)"
  defp issues_color(n) when is_integer(n) and n > 0, do: "var(--st-blocked)"
  defp issues_color(_), do: "var(--ink-3)"

  defp issues_icon(0), do: "hero-check-badge"
  defp issues_icon(_), do: "hero-exclamation-triangle"

  # Stride's reviewer skip-reason enum surfaces directly from the API
  # payload as a snake_case string. The card has very limited room, so
  # the format here is "decision matrix" / "self-reported" / etc. —
  # punchy enough to read at a glance without truncating.
  defp format_reason("decision_matrix_skip"), do: gettext("decision matrix")
  defp format_reason("small_task_0_1_key_files"), do: gettext("small task")
  defp format_reason("trivial_change_docs_only"), do: gettext("trivial change")
  defp format_reason("self_reported_exploration"), do: gettext("self-explored")
  defp format_reason("self_reported_review"), do: gettext("self-reviewed")
  defp format_reason("no_subagent_support"), do: gettext("no subagent")
  defp format_reason(other) when is_binary(other), do: other
  defp format_reason(_), do: ""

  defp present_text?(nil), do: false
  defp present_text?(""), do: false
  defp present_text?(s) when is_binary(s), do: String.trim(s) != ""
  defp present_text?(_), do: false
end
