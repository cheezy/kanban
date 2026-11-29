defmodule KanbanWeb.ProgramProgressHeader do
  @moduledoc """
  Hero band at the top of the Program detail page (`KanbanWeb.ProgramLive.Show`).

  It is the Program counterpart of `KanbanWeb.TargetProgressHeader`: an eyebrow
  row (stacked-layers icon, "Program" pill, "Due." date, status badge and the
  pooled "Est." date with its slip chip), the program name as an `<h1>`, an
  optional description, and a progress band with the pooled percentage, an
  N-of-M complete count, a single-fill progress bar and the member-target
  count.

  A Program's progress is pooled over every member target's goals, so there is
  no per-status flow to segment; the bar is the same single fill the
  `KanbanWeb.ProgramsStrip` card uses, scaled up. The status palette, the
  estimate styling and the slip chip all come from `KanbanWeb.StripCardStyle`,
  so this hero and the boards strip cannot drift apart.

  Pure presentation: the `summary` comes from
  `Kanban.Programs.get_program_progress/3` and the component loads no data.
  Only Stride custom properties are used and nothing is de-emphasized with
  opacity.
  """
  use KanbanWeb, :html

  import KanbanWeb.StripCardStyle

  alias Kanban.Targets.Status

  @doc """
  Renders the program progress header.

  ## Attrs

    * `summary` — a `t:Kanban.Programs.Progress.program_summary/0` map:
      `%{program: %Program{}, status:, completed:, total:, percentage:,
      estimated_completion_date:}`. The percentage is re-derived from
      `completed`/`total`, guarding `total == 0`. Required.
    * `target_count` — how many member targets the page lists. Required.
  """
  attr :summary, :map, required: true
  attr :target_count, :integer, required: true

  def program_progress_header(assigns) do
    assigns = derive_assigns(assigns)

    ~H"""
    <header
      data-program-progress-header
      class="stride-screen"
      style={[
        "padding: 20px 28px 18px;",
        "border-bottom: 1px solid var(--line);",
        "background: var(--surface);"
      ]}
    >
      <div style="display: flex; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 6px;">
        <span style="color: var(--stride-violet); display: inline-flex;">
          <.icon name="hero-square-3-stack-3d" class="w-4 h-4" />
        </span>
        <span style={[
          "display: inline-flex; align-items: center;",
          "padding: 2px 7px; border-radius: 999px;",
          "background: var(--stride-violet-soft); color: var(--stride-violet-ink);",
          "font-size: 10.5px; font-weight: 600;"
        ]}>
          {gettext("Program")}
        </span>
        <span class="ident" style="font-size: 11.5px; color: var(--ink-2);" data-program-due>
          {gettext("Due. %{date}", date: format_date(@program.target_date))}
        </span>
        <span style={badge_style(@status_token)} data-program-status-badge={@status}>
          {@status_label}
        </span>
        <span
          :if={@estimate}
          style={estimated_date_style(@slipped?)}
          title={estimated_date_title(@slipped?, @program.target_date)}
          data-program-estimate
          data-estimate-slipped={@slipped?}
        >
          {gettext("Est. %{date}", date: format_date(@estimate))}
        </span>
        <span :if={@slipped?} style={slip_chip_style()} data-estimate-slip-chip>
          {gettext("Slipped")}
          <span class="sr-only">
            {gettext("Estimated completion — after the %{target_date} target",
              target_date: format_date(@program.target_date)
            )}
          </span>
        </span>
      </div>

      <h1 style={[
        "margin: 0; font-size: 26px; font-weight: 600;",
        "letter-spacing: -0.025em; text-wrap: pretty; color: var(--ink);"
      ]}>
        {@program.name}
      </h1>

      <p
        :if={@description}
        style={[
          "margin: 6px 0 0; font-size: 13px; color: var(--ink-2);",
          "max-width: 720px; text-wrap: pretty;"
        ]}
      >
        {@description}
      </p>

      <div style="margin-top: 18px; display: flex; align-items: center; gap: 20px; flex-wrap: wrap;">
        <div style="display: flex; flex-direction: column; gap: 6px; min-width: 220px;">
          <div style="display: flex; align-items: baseline; gap: 8px;">
            <span
              data-program-percentage
              style={[
                "font-size: 26px; font-weight: 600; letter-spacing: -0.025em;",
                "color: var(--ink); font-variant-numeric: tabular-nums;"
              ]}
            >
              {@pct}%
            </span>
            <span class="ident" style="font-size: 11px; color: var(--ink-3);">
              {gettext("%{done} of %{total} complete", done: @done, total: @total)}
            </span>
          </div>
          <span
            role="progressbar"
            aria-valuemin="0"
            aria-valuemax="100"
            aria-valuenow={@pct}
            aria-label={gettext("Program progress")}
            data-program-progress-bar
            style="display: block; width: 100%; height: 8px; border-radius: 4px; background: var(--surface-2); border: 1px solid var(--line); overflow: hidden;"
          >
            <span style={"display: block; height: 100%; width: #{@pct}%; background: var(--st-#{@status_token});"}></span>
          </span>
        </div>

        <span
          class="ident"
          style="font-size: 11.5px; color: var(--ink-2); white-space: nowrap;"
          data-program-target-count
        >
          {ngettext("%{count} target", "%{count} targets", @target_count)}
        </span>
      </div>
    </header>
    """
  end

  defp derive_assigns(assigns) do
    summary = assigns.summary
    program = summary.program
    {token, label} = status_badge(summary.status)
    total = Map.get(summary, :total, 0)
    done = Map.get(summary, :completed, 0)
    estimate = Map.get(summary, :estimated_completion_date)

    assigns
    |> assign(:program, program)
    |> assign(:description, present_or_nil(program.description))
    |> assign(:status, summary.status)
    |> assign(:status_token, token)
    |> assign(:status_label, label)
    |> assign(:total, total)
    |> assign(:done, done)
    |> assign(:pct, percentage(done, total))
    |> assign(:estimate, estimate)
    |> assign(:slipped?, Status.slipped?(estimate, program.target_date))
  end

  defp percentage(_done, 0), do: 0
  defp percentage(done, total), do: round(done / total * 100)

  defp present_or_nil(value) when is_binary(value) do
    if String.trim(value) == "", do: nil, else: value
  end

  defp present_or_nil(_value), do: nil
end
