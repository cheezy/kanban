defmodule KanbanWeb.TargetsStrip do
  @moduledoc """
  Horizontal strip of delivery-target cards displayed above the boards
  index content. Each card shows the target name, its `target_date`
  (labeled "Due."), a read-time status badge, and a single completed/total child-task
  fraction (`"12/20 (60%)"`) with a thin filled progress bar. Inside the
  card the values are grouped into clusters (name | dates | badge |
  progress) separated by pill-scale 1px `var(--ink-4)` dividers —
  `--ink-4` is the app.css separator token, chosen after the hairline
  `var(--line)` proved invisible at pill scale (D163).

  The strip is a sibling of `KanbanWeb.GoalsStrip` and mirrors its
  structure and token vocabulary: it uses ONLY Stride custom properties
  (`var(--surface)`, `var(--surface-2)`, `var(--ink)`, `var(--ink-3)`,
  `var(--line)`, `var(--st-*)`, `var(--font-mono)`) — no daisyUI classes
  and no hardcoded colors — and all text flows through `gettext/1`.

  Like `goals_strip`, an empty list renders nothing at all
  (`def targets_strip(%{targets: []} = assigns), do: ~H""`), so a
  workspace with no targets shows no empty band above the boards grid.

  The strip carries no "New Target" affordance of its own — the single
  create entry point lives in the always-visible boards index header
  actions (`board_live/index.html.heex`), so it is reachable whether or
  not the workspace has any targets and never appears twice.

  ## Progress

  Progress is a SINGLE fraction of completed child tasks summed across all
  of a target's member goals — rendered as `"N/M (P%)"` text plus a thin
  filled bar (a `var(--surface-2)` track with a status-colored fill sized
  by `width: <P>%`). It is deliberately NOT the segmented five-bucket flow
  bar used by the goals strip.

  ## Status badge palette

  Each status maps to one dark-mode-safe `--st-*` token pair — the badge
  uses `background: var(--st-X-soft); color: var(--st-X)`, and the same
  `var(--st-X)` colors the card border and the progress-bar fill:

    * `:complete` → `--st-done`    (green) — label "Complete"
    * `:on_track` → `--st-ready`   (blue)  — label "On-track"
    * `:at_risk`  → `--st-doing`   (amber) — label "At-risk"
    * `:missed`   → `--st-blocked` (red)   — label "Missed"

  ## Entry shape

  Each entry is a `Kanban.Targets.target_summary/0` map:

      %{
        target: %Kanban.Targets.DeliveryTarget{},
        status: :complete | :on_track | :at_risk | :missed,
        completed: non_neg_integer(),
        total: non_neg_integer(),
        percentage: 0..100,
        estimated_completion_date: Date.t() | nil
      }

  The target date is labeled "Due." ("Due. Dec 31, 2026") so it reads as
  a distinct value, parallel to the "Est." estimate label.

  `:estimated_completion_date` is optional and renders a second mono date
  ("Est. Mar 3, 2027") after the target date when present, preceded by its
  own divider so the two dates read as separate values; `nil` (or a
  missing key) renders nothing — no placeholder, no layout shift, and no
  dangling divider (the date separator shares the estimate span's `:if`,
  while the three cluster dividers are unconditional). The estimate is
  de-emphasized relative to the fixed target date (italic, plus its "Est."
  label) so the committed date stays visually primary. That de-emphasis is
  deliberately not carried by opacity — see
  `KanbanWeb.StripCardStyle.estimated_date_style/1`.

  The cluster geometry, status palette and estimate styling are shared with
  `KanbanWeb.ProgramsStrip` through `KanbanWeb.StripCardStyle`; only
  `card_style/1` (the 3px left border) is this card's own.
  """
  use KanbanWeb, :html

  import KanbanWeb.StripCardStyle

  alias Kanban.Targets.Status

  @doc """
  Renders the targets strip.

  ## Attrs

    * `targets` — list of `Kanban.Targets.target_summary/0` maps. Required.
      An empty list renders nothing.
  """
  attr :targets, :list, required: true

  def targets_strip(%{targets: []} = assigns) do
    ~H""
  end

  def targets_strip(assigns) do
    assigns = assign(assigns, :count, length(assigns.targets))

    ~H"""
    <%!-- Below the sm breakpoint the label sits above the cards so each card
    gets the full width; from sm up it sits beside them, as before. --%>
    <div
      class="flex flex-col items-start gap-2 sm:flex-row sm:items-center sm:gap-2.5"
      style={[
        "padding: 10px 22px 12px;",
        "border-bottom: 1px solid var(--line);",
        "background: var(--surface-2);"
      ]}
      data-targets-strip
    >
      <div style="display: flex; align-items: center; gap: 6px; flex-shrink: 0;">
        <.icon name="hero-calendar" class="w-2.5 h-2.5" />
        <span class="ucase" style="font-size: 10px;">{gettext("Targets")}</span>
        <span class="ident" style="font-size: 10.5px;">{@count}</span>
      </div>

      <div
        class="hidden sm:block"
        style="width: 1px; height: 18px; background: var(--line);"
        data-strip-divider
      >
      </div>

      <div
        class="w-full sm:w-auto sm:flex-1"
        style="display: flex; gap: 8px; flex-wrap: wrap; min-width: 0;"
      >
        <.target_card :for={entry <- @targets} entry={entry} />
      </div>
    </div>
    """
  end

  # --- Sub-renderers -------------------------------------------------------

  attr :entry, :map, required: true

  defp target_card(assigns) do
    {token, label} = status_badge(assigns.entry.status)

    assigns =
      assigns
      |> assign(:token, token)
      |> assign(:label, label)
      |> assign(:estimated_date, Map.get(assigns.entry, :estimated_completion_date))
      |> then(
        &assign(&1, :slipped?, Status.slipped?(&1.estimated_date, &1.entry.target.target_date))
      )

    ~H"""
    <.link navigate={~p"/targets/#{@entry.target.id}"} style={card_style(@token)} data-target-card>
      <%!-- Each cluster begins with its divider, and the cluster row is shifted
      left by one divider-plus-gap inside a clipping box, so the divider of
      whichever cluster starts a wrapped line is hidden. A line therefore never
      starts or ends with a divider. The name cluster begins with a blank
      spacer of the same width so every cluster lines up the same way. --%>
      <span style={clip_style()}>
        <span style={clusters_style()}>
          <span style={cluster_style()}>
            <span style={spacer_style()} aria-hidden="true"></span>
            <%!-- A name longer than the whole card wraps inside it rather than
            clipping or widening the page. --%>
            <span style="font-size: 12px; font-weight: 500; color: var(--ink); min-width: 0; overflow-wrap: anywhere;">
              {@entry.target.name}
            </span>
          </span>

          <span style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span style="font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); white-space: nowrap;">
              {gettext("Due. %{date}", date: format_date(@entry.target.target_date))}
            </span>
          </span>

          <span :if={@estimated_date} style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span
              style={estimated_date_style(@slipped?)}
              title={estimated_date_title(@slipped?, @entry.target.target_date)}
              data-estimated-date
              data-estimate-slipped={@slipped?}
            >
              {gettext("Est. %{date}", date: format_date(@estimated_date))}
            </span>
            <span :if={@slipped?} style={slip_chip_style()} data-estimate-slip-chip>
              {gettext("Slipped")}
              <span class="sr-only">
                {gettext("Estimated completion — after the %{target_date} target",
                  target_date: format_date(@entry.target.target_date)
                )}
              </span>
            </span>
          </span>

          <span style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span style={badge_style(@token)}>{@label}</span>
          </span>

          <span style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span style="font-size: 11px; font-family: var(--font-mono); color: var(--ink-3); white-space: nowrap;">
              {@entry.completed}/{@entry.total} ({@entry.percentage}%)
            </span>
            <span style="width: 54px; height: 4px; border-radius: 2px; background: var(--surface-2); overflow: hidden; flex-shrink: 0;">
              <span style={"display: block; height: 100%; border-radius: 2px; width: #{@entry.percentage}%; background: var(--st-#{@token});"}></span>
            </span>
          </span>
        </span>
      </span>
    </.link>
    """
  end

  # --- Style / mapping helpers --------------------------------------------

  # Card border + left stripe use the target's status token, mirroring the
  # goal-pill style but sourced from a dark-mode-safe --st-* token.
  #
  # The card is a nested inline-flex item of the strip's wrapping card row.
  # D164: a long name must never squeeze a divider out of view, so the card is
  # capped at the row's width (max-width: 100%) and wraps its clusters onto
  # further lines instead; where there is room it stays on one line. Nothing is
  # pinned to its one-line width, which is what made the page wider than a
  # phone screen.
  defp card_style(token) do
    [
      "display: inline-flex; align-items: center;",
      "padding: 5px 10px 5px 8px;",
      "background: var(--surface);",
      "border: 1px solid var(--st-#{token});",
      "border-left: 3px solid var(--st-#{token});",
      "border-radius: 5px;",
      "text-decoration: none;",
      "flex-shrink: 0; max-width: 100%;"
    ]
  end
end
