defmodule KanbanWeb.AgentStepChipTest do
  @moduledoc """
  Tests for `KanbanWeb.AgentStepChip` (W3271): the step labels, the elapsed
  time and its formats, and the chip itself.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.AgentStepChip

  @now ~U[2026-12-17 12:00:00Z]

  defp entry(overrides) do
    Map.merge(
      %{
        identifier: "W12",
        title: "Task",
        column: :doing,
        parent_id: nil,
        claimed_at: DateTime.add(@now, -3_600),
        step: "implementation",
        step_started_at: DateTime.add(@now, -14 * 60),
        live_reporting: true,
        waiting_since: nil
      },
      overrides
    )
  end

  defp render_chip(entry, nested? \\ false) do
    assigns = %{entry: entry, now: @now, nested?: nested?}

    rendered_to_string(~H"""
    <AgentStepChip.chip entry={@entry} now={@now} nested?={@nested?} />
    """)
  end

  describe "step_label/2" do
    test "labels every known step" do
      assert AgentStepChip.step_label(:doing, "claim") == "Claimed"
      assert AgentStepChip.step_label(:doing, "explorer") == "Exploring"
      assert AgentStepChip.step_label(:doing, "planner") == "Planning"
      assert AgentStepChip.step_label(:doing, "implementation") == "Implementing"
      assert AgentStepChip.step_label(:doing, "reviewer") == "Reviewing"
      assert AgentStepChip.step_label(:doing, "complete") == "Completing"
      assert AgentStepChip.step_label(:doing, "review_gate") == "Review gate"
    end

    test "keeps a hook step's hook name" do
      for hook <- ~w(before_doing after_doing before_review after_review) do
        assert AgentStepChip.step_label(:doing, hook) == hook
      end
    end

    test "a Doing task with no or an unknown step is working" do
      assert AgentStepChip.step_label(:doing, nil) == "Working"
      assert AgentStepChip.step_label(:doing, "<b>x</b>") == "Working"
    end

    test "a Review task is waiting for review whatever the step" do
      assert AgentStepChip.step_label(:review, nil) == "Waiting for review"
      assert AgentStepChip.step_label(:review, "implementation") == "Waiting for review"
    end
  end

  describe "started_at/1" do
    test "a Doing task uses its step's start, else its claim" do
      entry = entry(%{})
      assert AgentStepChip.started_at(entry) == entry.step_started_at

      no_step = entry(%{step: nil, step_started_at: nil})
      assert AgentStepChip.started_at(no_step) == no_step.claimed_at
    end

    test "a Review task uses when it started waiting, never its claim" do
      since = DateTime.add(@now, -7_200)
      waiting = entry(%{column: :review, waiting_since: since})
      unknown = entry(%{column: :review, waiting_since: nil})

      assert AgentStepChip.started_at(waiting) == since
      assert AgentStepChip.started_at(unknown) == nil
    end
  end

  describe "chip_state/1" do
    test "a live Doing or Review task gets a chip" do
      review = entry(%{column: :review, live_reporting: false})

      assert %{} |> entry() |> AgentStepChip.chip_state() == :chip
      assert AgentStepChip.chip_state(review) == :chip
    end

    test "a Doing task with no live reporting gets the legacy label" do
      assert %{live_reporting: false} |> entry() |> AgentStepChip.chip_state() == :legacy
    end

    test "an entry without the step fields gets nothing" do
      assert AgentStepChip.chip_state(%{identifier: "W1", column: :doing}) == :none
    end
  end

  describe "elapsed_seconds/2" do
    test "counts whole seconds and never goes negative" do
      earlier = DateTime.add(@now, -90)
      later = DateTime.add(@now, 30)

      assert AgentStepChip.elapsed_seconds(earlier, @now) == 90
      assert AgentStepChip.elapsed_seconds(later, @now) == 0
    end

    test "reads a naive time as UTC and nil as unknown" do
      naive = @now |> DateTime.add(-60) |> DateTime.to_naive()
      assert AgentStepChip.elapsed_seconds(naive, @now) == 60
      assert AgentStepChip.elapsed_seconds(nil, @now) == nil
    end
  end

  describe "short_duration/1 and duration_words/1" do
    test "AgentRosterCard formats 59 seconds, 59 minutes and 2 hours" do
      assert AgentStepChip.short_duration(0) == "0s"
      assert AgentStepChip.short_duration(59) == "59s"
      assert AgentStepChip.short_duration(60) == "1m"
      assert AgentStepChip.short_duration(3_599) == "59m"
      assert AgentStepChip.short_duration(3_600) == "1h"
      assert AgentStepChip.short_duration(7_200) == "2h"
      assert AgentStepChip.short_duration(86_399) == "23h"
      assert AgentStepChip.short_duration(86_400) == "1d"
      assert AgentStepChip.short_duration(3 * 86_400 + 5) == "3d"
    end

    test "words at each unit, singular and plural" do
      assert AgentStepChip.duration_words(1) == "1 second"
      assert AgentStepChip.duration_words(59) == "59 seconds"
      assert AgentStepChip.duration_words(60) == "1 minute"
      assert AgentStepChip.duration_words(14 * 60) == "14 minutes"
      assert AgentStepChip.duration_words(7_200) == "2 hours"
      assert AgentStepChip.duration_words(86_400) == "1 day"
    end

    test "translates the units" do
      Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
        assert AgentStepChip.short_duration(14 * 60) == "14 Min."
        assert AgentStepChip.duration_words(14 * 60) == "14 Minuten"
      end)

      Gettext.with_locale(KanbanWeb.Gettext, "ja", fn ->
        assert AgentStepChip.duration_words(14 * 60) == "14分"
      end)
    end
  end

  describe "accessible_name/3" do
    test "names the task, the step and the time in words" do
      assert AgentStepChip.accessible_name("W12", "Implementing", 14 * 60) ==
               "W12: Implementing, 14 minutes"

      assert AgentStepChip.accessible_name("W12", "Implementing", nil) == "W12: Implementing"
    end
  end

  describe "chip/1" do
    test "shows the identifier, step and time, with an accessible name in words" do
      html = render_chip(entry(%{}))

      assert html =~ "data-agent-step-chip"
      assert html =~ ~s(data-step="implementation")
      assert html =~ ~s(aria-label="W12: Implementing, 14 minutes")
      assert html =~ "W12"
      assert html =~ "Implementing"
      assert html =~ "14m"
      assert html =~ "var(--st-doing-soft)"
      refute html =~ "opacity"
    end

    test "a Review chip uses the review colours" do
      html =
        render_chip(
          entry(%{column: :review, step: nil, waiting_since: DateTime.add(@now, -7_200)})
        )

      assert html =~ "Waiting for review"
      assert html =~ "2h"
      assert html =~ "var(--st-review)"
    end

    test "shows no time when none is known" do
      html = render_chip(entry(%{column: :review, step: nil, waiting_since: nil}))

      assert html =~ ~s(aria-label="W12: Waiting for review")
      refute html =~ "data-agent-step-time"
    end

    test "nested in the pill, it shows neither the identifier nor its own colours" do
      html = render_chip(entry(%{}), true)

      assert html =~ ~s(aria-label="W12: Implementing, 14 minutes")
      refute html =~ ">\n    W12"
      refute html =~ "W12\n"
      refute html =~ "background"
    end

    test "renders the legacy label for a Doing task with no live reporting" do
      html = render_chip(entry(%{live_reporting: false}))

      assert html =~ "data-agent-no-live-reporting"
      assert html =~ "No live reporting - update the Stride plugin"
      assert html =~ "var(--ink-2)"
      refute html =~ "data-agent-step-chip"
    end

    test "renders nothing for an entry without the step fields" do
      html = render_chip(%{identifier: "W1", column: :doing, claimed_at: nil})

      refute html =~ "data-agent-step-chip"
      refute html =~ "data-agent-no-live-reporting"
    end
  end
end
