defmodule KanbanWeb.ProgramsStrip do
  @moduledoc """
  Horizontal strip of Program cards displayed above `KanbanWeb.TargetsStrip`
  on the boards index.

  A Program groups delivery Targets, so its card must read as a different,
  higher level than a Target card while carrying the same values. It shows
  the program name, its `target_date` ("Due."), the pooled estimate ("Est.",
  only when present), the read-time status badge, how many targets it holds
  and the pooled `"N/M (P%)"` child-task progress with a thin bar.

  What marks it as a Program rather than a Target:

    * a translated PROGRAM label with a stacked-layers icon
      (`hero-square-3-stack-3d`) before the name,
    * a heavier, 5px status-coloured left border (a Target card's is 3px),
    * a semibold name, and a target count cluster.

  The cluster geometry, status palette (`:complete` → `--st-done`,
  `:on_track` → `--st-ready`, `:at_risk` → `--st-doing`, `:missed` →
  `--st-blocked`) and estimate styling come from `KanbanWeb.StripCardStyle`,
  shared with `KanbanWeb.TargetsStrip`, so the two cards line up and cannot
  drift apart. Only Stride custom properties are used, no text is
  de-emphasized with opacity, and all text flows through gettext.

  Only the viewer's own programs link to `/programs/:id`, because the program
  page opens for its owner only. A program someone else owns, listed because
  the viewer can see one of its targets, renders the same card as plain text,
  so the strip never links to a page that answers "Program not found".

  An empty list renders nothing at all, like `KanbanWeb.GoalsStrip`. The
  strip carries no "New Program" affordance; that lives in the boards index
  header beside "New Target".

  ## Entry shape

  Each entry is a `t:Kanban.Programs.program_status_summary/0` map:

      %{
        program: %Kanban.Programs.Program{},
        status: :complete | :on_track | :at_risk | :missed,
        completed: non_neg_integer(),
        total: non_neg_integer(),
        percentage: 0..100,
        estimated_completion_date: Date.t() | nil,
        target_count: non_neg_integer()
      }
  """
  use KanbanWeb, :html

  import KanbanWeb.StripCardStyle

  alias Kanban.Targets.Status

  @doc """
  Renders the programs strip.

  ## Attrs

    * `programs` — list of `t:Kanban.Programs.program_status_summary/0` maps.
      Required. An empty list renders nothing.
    * `viewer_id` — the signed-in person's user id. A card links to its
      program page only when the program's `owner_id` equals it.
  """
  attr :programs, :list, required: true
  attr :viewer_id, :integer, default: nil

  def programs_strip(%{programs: []} = assigns) do
    ~H""
  end

  def programs_strip(assigns) do
    assigns = assign(assigns, :count, length(assigns.programs))

    ~H"""
    <%!-- Below the sm breakpoint the label sits above the cards so each card
    gets the full width; from sm up it sits beside them. --%>
    <div
      class="flex flex-col items-start gap-2 sm:flex-row sm:items-center sm:gap-2.5"
      style={[
        "padding: 10px 22px 12px;",
        "border-bottom: 1px solid var(--line);",
        "background: var(--surface-2);"
      ]}
      data-programs-strip
    >
      <div style="display: flex; align-items: center; gap: 6px; flex-shrink: 0;">
        <.icon name="hero-square-3-stack-3d" class="w-2.5 h-2.5" />
        <span class="ucase" style="font-size: 10px;">{gettext("Programs")}</span>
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
        <.program_card :for={entry <- @programs} entry={entry} viewer_id={@viewer_id} />
      </div>
    </div>
    """
  end

  # --- Sub-renderers -------------------------------------------------------

  attr :entry, :map, required: true
  attr :viewer_id, :integer, default: nil

  defp program_card(assigns) do
    assigns = assign_card_values(assigns)

    ~H"""
    <.card_frame href={@href} style={card_style(@token)}>
      <%!-- Same cluster layout as a Target card: each cluster begins with its
      divider and the row is shifted left inside a clipping box, so a wrapped
      line never starts or ends with a divider. --%>
      <span style={clip_style()}>
        <span style={clusters_style()}>
          <span style={cluster_style()}>
            <span style={spacer_style()} aria-hidden="true"></span>
            <span
              style="display: inline-flex; align-items: center; gap: 4px; color: var(--ink-3); white-space: nowrap;"
              data-program-label
            >
              <.icon name="hero-square-3-stack-3d" class="w-3 h-3" />
              <span class="ucase" style="font-size: 9.5px;">{gettext("Program")}</span>
            </span>
            <span style="font-size: 12px; font-weight: 600; color: var(--ink); min-width: 0; overflow-wrap: anywhere;">
              {@entry.program.name}
            </span>
          </span>

          <span style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span style="font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); white-space: nowrap;">
              {gettext("Due. %{date}", date: format_date(@entry.program.target_date))}
            </span>
          </span>

          <span :if={@estimated_date} style={cluster_style()}>
            <span style={divider_style()} data-pill-divider aria-hidden="true"></span>
            <span
              style={estimated_date_style(@slipped?)}
              title={estimated_date_title(@slipped?, @entry.program.target_date)}
              data-estimated-date
              data-estimate-slipped={@slipped?}
            >
              {gettext("Est. %{date}", date: format_date(@estimated_date))}
            </span>
            <span :if={@slipped?} style={slip_chip_style()} data-estimate-slip-chip>
              {gettext("Slipped")}
              <span class="sr-only">
                {gettext("Estimated completion — after the %{target_date} target",
                  target_date: format_date(@entry.program.target_date)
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
            <span
              style="font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); white-space: nowrap;"
              data-target-count
            >
              {ngettext("%{count} target", "%{count} targets", @entry.target_count)}
            </span>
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
    </.card_frame>
    """
  end

  attr :href, :string, default: nil
  attr :style, :list, required: true
  slot :inner_block, required: true

  # The card's outer element: a link to the program page for its owner, the
  # same box as plain text for anyone else.
  defp card_frame(%{href: nil} = assigns) do
    ~H"""
    <div style={@style} data-program-card data-program-card-readonly>
      {render_slot(@inner_block)}
    </div>
    """
  end

  defp card_frame(assigns) do
    ~H"""
    <.link navigate={@href} style={@style} data-program-card>
      {render_slot(@inner_block)}
    </.link>
    """
  end

  # The badge, estimate, slip flag and owner-only link one card renders.
  defp assign_card_values(%{entry: entry, viewer_id: viewer_id} = assigns) do
    {token, label} = status_badge(entry.status)
    estimated_date = Map.get(entry, :estimated_completion_date)

    assign(assigns,
      token: token,
      label: label,
      estimated_date: estimated_date,
      href: owner_href(entry.program, viewer_id),
      slipped?: Status.slipped?(estimated_date, entry.program.target_date)
    )
  end

  # The program page path when `viewer_id` owns the program, else nil.
  defp owner_href(%{id: id} = program, viewer_id) when is_integer(viewer_id) do
    if Map.get(program, :owner_id) == viewer_id, do: ~p"/programs/#{id}"
  end

  defp owner_href(_program, _viewer_id), do: nil

  # --- Style helpers -------------------------------------------------------

  # Same card as a Target's, except the 5px left stripe (a Target card's is
  # 3px): the heavier edge is what marks a Program as the higher level. The
  # stripe is the status token, a gate-measured --st-* colour in both themes.
  defp card_style(token) do
    [
      "display: inline-flex; align-items: center;",
      "padding: 5px 10px 5px 8px;",
      "background: var(--surface);",
      "border: 1px solid var(--st-#{token});",
      "border-left: 5px solid var(--st-#{token});",
      "border-radius: 5px;",
      "text-decoration: none;",
      "flex-shrink: 0; max-width: 100%;"
    ]
  end
end
