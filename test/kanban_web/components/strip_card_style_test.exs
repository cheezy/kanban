defmodule KanbanWeb.StripCardStyleTest do
  @moduledoc """
  Unit tests for `KanbanWeb.StripCardStyle`, the helpers the targets and
  programs strips share.
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.StripCardStyle

  test "status_badge/1 maps each status to its --st-* token and label" do
    assert StripCardStyle.status_badge(:complete) == {"done", "Complete"}
    assert StripCardStyle.status_badge(:on_track) == {"ready", "On-track"}
    assert StripCardStyle.status_badge(:at_risk) == {"doing", "At-risk"}
    assert StripCardStyle.status_badge(:missed) == {"blocked", "Missed"}
  end

  test "the cluster row is shifted left by one divider plus gap" do
    assert Enum.join(StripCardStyle.clusters_style()) =~ "margin-left: -13px;"
    assert StripCardStyle.cluster_style() =~ "gap: 12px;"
    assert StripCardStyle.divider_style() =~ "background: var(--ink-4);"
    assert StripCardStyle.spacer_style() == "width: 1px; height: 15px; flex-shrink: 0;"
    assert StripCardStyle.clip_style() =~ "overflow: hidden;"
  end

  test "badge_style/1 pairs a token with its own -soft fill" do
    style = "done" |> StripCardStyle.badge_style() |> Enum.join()
    assert style =~ "background: var(--st-done-soft); color: var(--st-done);"
  end

  test "estimated_date_style/1 never uses opacity" do
    assert StripCardStyle.estimated_date_style(true) =~ "color: var(--ink-2);"
    assert StripCardStyle.estimated_date_style(false) =~ "color: var(--ink-3);"
    refute StripCardStyle.estimated_date_style(true) =~ "opacity"
    refute StripCardStyle.estimated_date_style(false) =~ "opacity"
  end

  test "the slip chip carries the chip-delineation border" do
    assert Enum.join(StripCardStyle.slip_chip_style()) =~ "border: 1px solid var(--line);"
  end

  test "estimated_date_title/2 names the target date only when slipped" do
    assert StripCardStyle.estimated_date_title(true, ~D[2026-12-31]) =~
             "after the Dec 31, 2026 target"

    assert StripCardStyle.estimated_date_title(false, ~D[2026-12-31]) == "Estimated completion"
  end

  test "format_date/1 uses the short date style" do
    assert StripCardStyle.format_date(~D[2026-12-31]) == "Dec 31, 2026"
  end
end
