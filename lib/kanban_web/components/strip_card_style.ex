defmodule KanbanWeb.StripCardStyle do
  @moduledoc """
  Style and mapping helpers shared by the date-pill cards of
  `KanbanWeb.TargetsStrip` and `KanbanWeb.ProgramsStrip`.

  Both strips lay a card out as clusters (name | dates | badge | progress)
  separated by pill-scale dividers, colour it from one `--st-*` status token
  and label its dates "Due." and "Est.". Keeping the cluster geometry, the
  status palette and the estimate styling here means the two cards cannot
  drift apart; each strip keeps its own `card_style/1`, which is where a
  Program card's heavier left border differs from a Target card's.

  Every value is a Stride custom property (`var(--ink-*)`, `var(--st-*)`,
  `var(--line)`, `var(--font-mono)`); nothing de-emphasizes text with
  opacity (D213, D214).
  """
  use Gettext, backend: KanbanWeb.Gettext

  # Gap between clusters, and between a divider and its cluster's content.
  @cluster_gap_px 12
  # One divider plus the gap after it: how far the cluster row is shifted left
  # so the leading divider of each wrapped line falls outside the clipping box.
  @cluster_offset_px @cluster_gap_px + 1

  @doc """
  The clipping box. It hides only what sits left of its own edge: the
  leading divider (or spacer) of whichever cluster starts each line.
  """
  @spec clip_style() :: String.t()
  def clip_style, do: "display: block; overflow: hidden; min-width: 0;"

  @doc "The wrapping cluster row, shifted left by one divider-plus-gap."
  @spec clusters_style() :: [String.t()]
  def clusters_style do
    [
      "display: flex; flex-wrap: wrap; align-items: center;",
      "column-gap: #{@cluster_gap_px}px; row-gap: 4px;",
      "margin-left: -#{@cluster_offset_px}px;"
    ]
  end

  @doc """
  A cluster never shrinks below its content, so its parts are never squeezed;
  it moves to the next line as a whole when it does not fit.
  """
  @spec cluster_style() :: String.t()
  def cluster_style do
    "display: inline-flex; align-items: center; gap: #{@cluster_gap_px}px; flex-shrink: 0; max-width: 100%; min-width: 0;"
  end

  @doc """
  Same footprint as a divider, but blank, so the name cluster lines up with
  the others and is shifted by the same amount.
  """
  @spec spacer_style() :: String.t()
  def spacer_style, do: "width: 1px; height: 15px; flex-shrink: 0;"

  @doc "The status badge: a `--st-*` token on its own `-soft` fill."
  @spec badge_style(String.t()) :: [String.t()]
  def badge_style(token) do
    [
      "font-size: 9.5px; padding: 0 5px; border-radius: 3px;",
      "background: var(--st-#{token}-soft); color: var(--st-#{token});",
      "font-family: var(--font-mono); font-weight: 600;"
    ]
  end

  @doc """
  Pill-scale divider that opens each value cluster after the name (dates,
  estimate, badge, progress). Uses var(--ink-4) — the token app.css earmarks
  for separators, held to the 3:1 graphical contrast floor in both themes —
  because the hairline var(--line) proved invisible at pill scale (D163).
  """
  @spec divider_style() :: String.t()
  def divider_style do
    "width: 1px; height: 15px; background: var(--ink-4); flex-shrink: 0;"
  end

  @doc """
  Maps a status atom to its `--st-*` token stem and translated label:
  `:complete` → done, `:on_track` → ready, `:at_risk` → doing,
  `:missed` → blocked.
  """
  @spec status_badge(Kanban.Targets.Status.status()) :: {String.t(), String.t()}
  def status_badge(:complete), do: {"done", gettext("Complete")}
  def status_badge(:on_track), do: {"ready", gettext("On-track")}
  def status_badge(:at_risk), do: {"doing", gettext("At-risk")}
  def status_badge(:missed), do: {"blocked", gettext("Missed")}

  @doc "Formats a card date in the short date style."
  @spec format_date(Date.t()) :: String.t()
  def format_date(%Date{} = date), do: KanbanWeb.LocalTime.format(date, :short_date)

  @doc """
  The estimated completion date's style.

  A slipping estimate (`true`) stops being de-emphasized: it is the reason the
  badge beside it reads At-risk. It takes --ink-2 (a measured text-on-surface
  pair) at full opacity rather than a status token as body text — the contrast
  gate measures --st-* only against its own -soft fill, so a status token used
  as text on --surface would be an unvalidated pair. The amber lives in the
  adjacent chip instead, where the pair IS measured.

  Otherwise (`false`) it is de-emphasized by italic and the "Est." label, NOT
  by opacity (D213). An opacity here composites against --surface at the usage
  site, which the contrast gate cannot see: it measures --ink-3 on --surface
  (5.51:1 light) and passes the pair, while the rendered pixels sat at 3.26:1 —
  under the 4.5:1 floor this token carries for 10.5px text. --ink-3 at full
  opacity clears it in both themes (5.51:1 light, 8.14:1 dark) and stays
  quieter than the card name, which is --ink.
  """
  @spec estimated_date_style(boolean()) :: String.t()
  def estimated_date_style(true) do
    "font-size: 10.5px; color: var(--ink-2); font-family: var(--font-mono); font-style: italic; font-weight: 600;"
  end

  def estimated_date_style(false) do
    "font-size: 10.5px; color: var(--ink-3); font-family: var(--font-mono); font-style: italic;"
  end

  @doc """
  The slip marker. Colour alone must not carry the meaning, so the state is
  spelled out in a translated label; the soft fill + --line border follow the
  chip-delineation rule in docs/dark-mode-contract.md, and --st-doing on
  --st-doing-soft is a gate-measured pair (9.09:1).
  """
  @spec slip_chip_style() :: [String.t()]
  def slip_chip_style do
    [
      "font-size: 9.5px; padding: 0 5px; border-radius: 3px;",
      "background: var(--st-doing-soft); color: var(--st-doing);",
      "border: 1px solid var(--line);",
      "font-family: var(--font-mono); font-weight: 600; white-space: nowrap;"
    ]
  end

  @doc """
  The estimate's title, which makes the due-vs-estimate relationship legible
  rather than something the reader has to infer from two dates sitting next to
  each other.
  """
  @spec estimated_date_title(boolean(), Date.t()) :: String.t()
  def estimated_date_title(true, %Date{} = target_date) do
    gettext("Estimated completion — after the %{target_date} target",
      target_date: format_date(target_date)
    )
  end

  def estimated_date_title(false, _target_date), do: gettext("Estimated completion")
end
