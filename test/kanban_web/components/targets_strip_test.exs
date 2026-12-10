defmodule KanbanWeb.TargetsStripTest do
  @moduledoc """
  Contract tests for `KanbanWeb.TargetsStrip.targets_strip/1` — the
  boards-page rail of delivery-target cards. Pure rendered_to_string
  tests, mirroring `KanbanWeb.GoalsStripTest`.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.TargetsStrip

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        target: %{id: 1, name: "Q3 Launch", target_date: ~D[2026-12-31]},
        status: :on_track,
        completed: 12,
        total: 20,
        percentage: 60,
        estimated_completion_date: nil
      },
      overrides
    )
  end

  defp render_targets(targets) do
    assigns = %{targets: targets}

    rendered_to_string(~H"""
    <TargetsStrip.targets_strip targets={@targets} />
    """)
  end

  defp count_dividers(html) do
    html |> String.split("data-pill-divider") |> length() |> Kernel.-(1)
  end

  defp occurrences(html, needle), do: length(String.split(html, needle)) - 1

  describe "targets_strip/1 — empty list" do
    test "renders nothing when the targets list is empty" do
      html = render_targets([])

      refute html =~ "data-target-card"
      refute html =~ ~s(class="ucase")
    end
  end

  describe "targets_strip/1 — header" do
    test "renders the Targets label with the count" do
      html =
        render_targets([
          entry(),
          entry(%{target: %{id: 2, name: "Beta", target_date: ~D[2026-11-01]}})
        ])

      assert html =~ "Targets"
      assert html =~ ~r/class="ident"[^>]*>\s*2\s*</
    end

    test "stacks the label above the cards below the sm breakpoint" do
      html = render_targets([entry()])

      assert html =~ "flex flex-col items-start gap-2 sm:flex-row sm:items-center sm:gap-2.5"
      # The vertical rule between label and cards only makes sense side by side.
      assert html =~ ~r/class="hidden sm:block"[^>]*data-strip-divider/
      assert html =~ "w-full sm:w-auto sm:flex-1"
    end
  end

  describe "targets_strip/1 — target card" do
    test "renders the name, Due-labeled date and the N/M (P%) fraction" do
      html = render_targets([entry(%{completed: 12, total: 20, percentage: 60})])

      assert html =~ "data-target-card"
      assert html =~ ~s(href="/targets/1")
      assert html =~ "Q3 Launch"
      assert html =~ "Due. Dec 31, 2026"
      assert html =~ ~r/12\/20 \(60%\)/
      assert html =~ "width: 60%"
    end

    test "renders a 0/0 (0%) fraction with a zero-width fill when there are no children" do
      html = render_targets([entry(%{completed: 0, total: 0, percentage: 0})])

      assert html =~ ~r/0\/0 \(0%\)/
      assert html =~ "width: 0%"
    end

    test "separates the value clusters with three pill-scale dividers" do
      html = render_targets([entry()])

      assert html =~ "width: 1px; height: 15px; background: var(--ink-4);"
      assert count_dividers(html) == 3
    end

    test "caps the card at the row's width and wraps its clusters instead of overflowing" do
      html = render_targets([entry()])

      # Pinning the card to its one-line width is what overflowed at 390px.
      assert html =~ "flex-shrink: 0; max-width: 100%;"
      refute html =~ "min-width: max-content"
      # The clusters wrap inside a clipping box, shifted left by one divider
      # (1px) plus the 12px gap after it.
      assert html =~ "display: block; overflow: hidden; min-width: 0;"
      assert html =~ "display: flex; flex-wrap: wrap;"
      assert html =~ "margin-left: -13px;"
      # A name longer than the whole card wraps inside it.
      assert html =~ "color: var(--ink); min-width: 0; overflow-wrap: anywhere;"
    end

    # Each cluster after the name opens with its divider and the name cluster
    # opens with a blank spacer of the same width, so the divider of whichever
    # cluster starts a wrapped line falls in the clipped strip and no line ever
    # starts or ends with one.
    test "opens every cluster with its divider, and the name cluster with a spacer" do
      for estimate <- [nil, ~D[2027-03-03]] do
        html = render_targets([entry(%{estimated_completion_date: estimate})])
        cluster = ~s(gap: 12px; flex-shrink: 0; max-width: 100%; min-width: 0;">)

        opened_by_divider =
          ~r/#{Regex.escape(cluster)}\s*<span style="width: 1px; height: 15px; background: var\(--ink-4\)/

        opened_by_spacer =
          ~r/#{Regex.escape(cluster)}\s*<span style="width: 1px; height: 15px; flex-shrink: 0;" aria-hidden="true">/

        clusters = length(String.split(html, cluster)) - 1

        assert length(Regex.scan(opened_by_divider, html)) == count_dividers(html)
        assert length(Regex.scan(opened_by_spacer, html)) == 1
        assert clusters == count_dividers(html) + 1
      end
    end

    test "keeps the progress fraction on one line" do
      html = render_targets([entry(%{completed: 1, total: 10, percentage: 10})])

      assert html =~ ~r/white-space: nowrap;">\s*1\/10 \(10%\)/
    end

    test "renders all dividers for a very long target name" do
      long_name = "A Very Long Delivery Target Name That Would Squeeze The Pill At Narrow Widths"

      no_estimate =
        render_targets([entry(%{target: %{id: 1, name: long_name, target_date: ~D[2026-12-31]}})])

      with_estimate =
        render_targets([
          entry(%{
            target: %{id: 1, name: long_name, target_date: ~D[2026-12-31]},
            estimated_completion_date: ~D[2027-03-03]
          })
        ])

      assert no_estimate =~ long_name
      assert count_dividers(no_estimate) == 3
      assert count_dividers(with_estimate) == 4
    end
  end

  describe "targets_strip/1 — estimated completion date" do
    test "renders the estimate next to the target date when present" do
      html = render_targets([entry(%{estimated_completion_date: ~D[2027-03-03]})])

      assert html =~ "data-estimated-date"
      assert html =~ "Est. Mar 3, 2027"
      assert html =~ "Estimated completion"
      # The target's own date still renders — the estimate sits next to it,
      # behind its own conditional separator (3 cluster dividers + 1).
      assert html =~ "Dec 31, 2026"
      assert count_dividers(html) == 4
    end

    test "de-emphasizes an on-time estimate relative to the fixed target date" do
      # On or before the target date, so it is not a slip and stays muted.
      html = render_targets([entry(%{estimated_completion_date: ~D[2026-12-30]})])

      assert html =~ "color: var(--ink-3); font-family: var(--font-mono); font-style: italic;"
      # D213: the de-emphasis is carried by italic and the "Est." label, never
      # by opacity. An opacity here composites against --surface where the
      # contrast gate cannot see it, passing the token pair while the rendered
      # text sits under its 4.5:1 floor.
      refute html =~ "font-style: italic; opacity"
      refute html =~ "data-estimate-slipped"
      # 3 cluster dividers + the conditional separator between the dates.
      assert count_dividers(html) == 4
    end

    test "marks an estimate that lands after the target date as a slip" do
      html = render_targets([entry(%{estimated_completion_date: ~D[2027-03-03]})])

      assert html =~ "data-estimate-slipped"
      # Colour is never the only signal: the state is spelled out in a chip.
      assert html =~ "data-estimate-slip-chip"
      assert html =~ "Slipped"
      # The chip uses the gate-measured --st-doing/--st-doing-soft pair and
      # carries the border the chip-delineation rule requires.
      assert html =~ "background: var(--st-doing-soft); color: var(--st-doing);"
      assert html =~ "border: 1px solid var(--line);"
      # The estimate itself stops being de-emphasized: --ink-2 and bold, not
      # the muted --ink-3 treatment.
      refute html =~ "color: var(--ink-3); font-family: var(--font-mono); font-style: italic;"
      # The title spells out the relationship rather than leaving it inferred.
      assert html =~ "after the Dec 31, 2026 target"
    end

    test "an estimate landing exactly on the target date is not a slip" do
      html = render_targets([entry(%{estimated_completion_date: ~D[2026-12-31]})])

      refute html =~ "data-estimate-slipped"
      refute html =~ "data-estimate-slip-chip"
      assert html =~ "color: var(--ink-3); font-family: var(--font-mono); font-style: italic;"
      refute html =~ "font-style: italic; opacity"
    end

    test "renders no estimate markup at all when the value is nil" do
      html = render_targets([entry()])

      refute html =~ "data-estimated-date"
      refute html =~ "Est."
      refute html =~ "font-style: italic"
      # No dangling divider where the estimate would sit.
      assert count_dividers(html) == 3
    end

    # W2983: since W2982 the summary's estimate is the stored forecast's p50
    # date when one exists and the lead-time estimate otherwise. The card
    # renders whichever date the summary carries and never derives its own.
    test "shows the summary's estimate date, whatever its source" do
      forecast_p50 = ~D[2026-12-17]
      lead_time_estimate = ~D[2026-12-05]

      html =
        render_targets([
          entry(%{estimated_completion_date: forecast_p50}),
          entry(%{
            target: %{id: 2, name: "Beta", target_date: ~D[2026-12-31]},
            estimated_completion_date: lead_time_estimate
          })
        ])

      assert html =~ "Est. Dec 17, 2026"
      assert html =~ "Est. Dec 5, 2026"
      assert occurrences(html, "data-estimated-date") == 2
    end

    # The badge comes from Status, which derives :at_risk from this same
    # summary date (Status.slipped?/2, strictly after the target date), so the
    # card's slip highlighting must flip on exactly the same day as the badge.
    test "slip highlighting follows the summary's estimate against the target date" do
      on_the_day =
        render_targets([entry(%{status: :on_track, estimated_completion_date: ~D[2026-12-31]})])

      day_after =
        render_targets([entry(%{status: :at_risk, estimated_completion_date: ~D[2027-01-01]})])

      refute on_the_day =~ "data-estimate-slipped"
      refute on_the_day =~ "data-estimate-slip-chip"
      assert on_the_day =~ "On-track"
      refute on_the_day =~ "At-risk"

      assert day_after =~ "data-estimate-slipped"
      assert day_after =~ "data-estimate-slip-chip"
      assert day_after =~ "Est. Jan 1, 2027"
      assert day_after =~ "At-risk"
    end

    test "tolerates an entry missing the key entirely" do
      html = render_targets([Map.delete(entry(), :estimated_completion_date)])

      assert html =~ "data-target-card"
      refute html =~ "data-estimated-date"
    end
  end

  describe "targets_strip/1 — status badge palette" do
    test "complete maps to --st-done / Complete" do
      html = render_targets([entry(%{status: :complete})])

      assert html =~ "Complete"
      assert html =~ "background: var(--st-done-soft); color: var(--st-done);"
      assert html =~ "background: var(--st-done);"
    end

    test "on_track maps to --st-ready / On-track" do
      html = render_targets([entry(%{status: :on_track})])

      assert html =~ "On-track"
      assert html =~ "background: var(--st-ready-soft); color: var(--st-ready);"
      assert html =~ "background: var(--st-ready);"
    end

    test "at_risk maps to --st-doing / At-risk" do
      html = render_targets([entry(%{status: :at_risk})])

      assert html =~ "At-risk"
      assert html =~ "background: var(--st-doing-soft); color: var(--st-doing);"
      assert html =~ "background: var(--st-doing);"
    end

    test "missed maps to --st-blocked / Missed" do
      html = render_targets([entry(%{status: :missed})])

      assert html =~ "Missed"
      assert html =~ "background: var(--st-blocked-soft); color: var(--st-blocked);"
      assert html =~ "background: var(--st-blocked);"
    end
  end

  describe "targets_strip/1 — local dates" do
    test "formats the target and estimate dates in the current language without a zone shift" do
      KanbanWeb.LocalTime.put_timezone("Pacific/Kiritimati")

      html =
        Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
          render_targets([entry(%{estimated_completion_date: ~D[2026-12-20]})])
        end)

      assert html =~ "31. Dez. 2026"
      assert html =~ "20. Dez. 2026"
      refute html =~ "Dec 31, 2026"
      refute html =~ "1. Jan. 2027"
    end
  end

  describe "targets_strip/1 — dependent target (W3164)" do
    test "shows the shifted estimate and no waits-on line" do
      html =
        render_targets([
          entry(%{
            estimated_completion_date: ~D[2027-03-03],
            waiting_on: %{target_id: 9, estimate: ~D[2027-02-01]}
          })
        ])

      assert html =~ "Est. Mar 3, 2027"
      refute html =~ "data-target-waiting-on"
      refute html =~ "Waits on"
    end
  end
end
