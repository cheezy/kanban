defmodule KanbanWeb.ProgramTargetRow do
  @moduledoc """
  Compact row for one member target on the Program detail page
  (`KanbanWeb.ProgramLive.Show`).

  The whole row is a `<.link navigate=...>` to the target drill-down at
  `/targets/:id`, laid out as a CSS grid in the manner of
  `KanbanWeb.TargetGoalRow`: the target name (with an "Archived" pill when the
  target is archived), its "Due." date, the "Est." date and slip chip, the
  status badge, the `N/M (P%)` child-task progress with a thin bar, and a
  chevron. The per-row status badge is what makes the target holding a
  program back stand out.

  The status palette and estimate styling come from `KanbanWeb.StripCardStyle`,
  shared with the boards strips. Pure presentation: it consumes one
  `t:Kanban.Targets.Progress.target_summary/0` entry from
  `Kanban.Programs.get_program_progress/3` and loads no data.
  """
  use KanbanWeb, :html

  import KanbanWeb.StripCardStyle

  alias Kanban.Targets.Status
  alias KanbanWeb.TimeAgo
  alias KanbanWeb.WaitingOnText

  @doc """
  Renders one member-target row.

  ## Attrs

    * `entry` — a `t:Kanban.Targets.Progress.target_summary/0` map:
      `%{target: %DeliveryTarget{}, status:, completed:, total:, percentage:,
      estimated_completion_date:}`. The percentage is re-derived from
      `completed`/`total`, guarding `total == 0`. Required.
    * `waiting_on` — the resolved `t:Kanban.Targets.AppDependencies.waiting_on/0`
      of the predecessor that moved this target's estimate, or `nil`. The
      LiveView resolves it; the name is already `nil` when the viewer cannot
      see the predecessor (W3164).
    * `dependencies?` — whether `:target_dependencies` is on for the viewer.
      The waits-on hint renders only when it is.
  """
  attr :entry, :map, required: true
  attr :waiting_on, :map, default: nil
  attr :dependencies?, :boolean, default: false

  def program_target_row(assigns) do
    assigns = derive_assigns(assigns)

    ~H"""
    <.link
      navigate={~p"/targets/#{@target}"}
      data-program-target-row
      data-target-id={@target.id}
      style={[
        "display: grid; grid-template-columns: minmax(0, 1fr) auto auto auto 150px 18px;",
        "align-items: center; gap: 12px;",
        "padding: 8px 14px; border-bottom: 1px solid var(--line);",
        "text-decoration: none; cursor: pointer;"
      ]}
    >
      <span
        data-target-col="name"
        style="min-width: 0; display: inline-flex; align-items: center; gap: 8px;"
      >
        <span style={[
          "min-width: 0; font-size: 12.5px; font-weight: 500; color: var(--ink);",
          "overflow: hidden; text-overflow: ellipsis; white-space: nowrap;"
        ]}>
          {@target.name}
        </span>
        <span
          :if={@target.archived_at}
          data-target-archived
          title={KanbanWeb.LocalTime.format_full(@target.archived_at)}
          style={[
            "display: inline-flex; align-items: center; gap: 4px; flex-shrink: 0;",
            "padding: 0 6px; border-radius: 999px; border: 1px solid var(--line);",
            "color: var(--ink-2); font-size: 10px; font-weight: 500; white-space: nowrap;"
          ]}
        >
          <.icon name="hero-archive-box" class="h-3 w-3" />
          {gettext("Archived %{age}", age: TimeAgo.format_age(@target.archived_at, :coarse))}
        </span>
      </span>

      <span
        data-target-col="due"
        style="font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); white-space: nowrap;"
      >
        {gettext("Due. %{date}", date: format_date(@target.target_date))}
      </span>

      <span
        data-target-col="estimate"
        style="display: inline-flex; align-items: center; gap: 6px; white-space: nowrap;"
      >
        <span
          :if={@estimate}
          style={estimated_date_style(@slipped?)}
          title={estimated_date_title(@slipped?, @target.target_date)}
          data-estimated-date
          data-estimate-slipped={@slipped?}
        >
          {gettext("Est. %{date}", date: format_date(@estimate))}
        </span>
        <span :if={@slipped?} style={slip_chip_style()} data-estimate-slip-chip>
          {gettext("Slipped")}
          <span class="sr-only">
            {gettext("Estimated completion — after the %{target_date} target",
              target_date: format_date(@target.target_date)
            )}
          </span>
        </span>
        <span
          :if={@waiting_line}
          title={@waiting_line}
          data-target-waiting-on
          style={[
            "font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono);",
            "max-width: 220px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap;"
          ]}
        >
          {@waiting_line}
        </span>
      </span>

      <span data-target-col="status" style={badge_style(@token)} data-target-status={@status}>{@label}</span>

      <span
        data-target-col="progress"
        style="display: inline-flex; align-items: center; gap: 8px; justify-content: flex-end;"
      >
        <span class="ident" style="font-size: 11px; color: var(--ink-3); white-space: nowrap;">
          {@done}/{@total} ({@pct}%)
        </span>
        <span style="width: 54px; height: 4px; border-radius: 2px; background: var(--surface-2); overflow: hidden; flex-shrink: 0;">
          <span style={"display: block; height: 100%; border-radius: 2px; width: #{@pct}%; background: var(--st-#{@token});"}></span>
        </span>
      </span>

      <span
        data-target-col="chevron"
        style="color: var(--ink-4); display: inline-flex; justify-content: flex-end;"
      >
        <.icon name="hero-chevron-right" class="w-3 h-3" />
      </span>
    </.link>
    """
  end

  defp derive_assigns(assigns) do
    entry = assigns.entry
    target = entry.target
    {token, label} = status_badge(entry.status)
    total = Map.get(entry, :total, 0)
    done = Map.get(entry, :completed, 0)
    estimate = Map.get(entry, :estimated_completion_date)

    assigns
    |> assign(:target, target)
    |> assign(:status, entry.status)
    |> assign(:token, token)
    |> assign(:label, label)
    |> assign(:total, total)
    |> assign(:done, done)
    |> assign(:pct, percentage(done, total))
    |> assign(:estimate, estimate)
    |> assign(:slipped?, Status.slipped?(estimate, target.target_date))
    |> assign(:waiting_line, WaitingOnText.line(assigns.waiting_on, assigns.dependencies?))
  end

  defp percentage(_done, 0), do: 0
  defp percentage(done, total), do: round(done / total * 100)
end
