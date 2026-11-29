defmodule KanbanWeb.ProgramsStripTest do
  @moduledoc """
  Contract tests for `KanbanWeb.ProgramsStrip.programs_strip/1` — the
  boards-page rail of Program cards above the targets strip. Pure
  rendered_to_string tests, mirroring `KanbanWeb.TargetsStripTest`.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.ProgramsStrip

  defp entry(overrides \\ %{}) do
    Map.merge(
      %{
        program: %{id: 7, name: "Platform 2027", target_date: ~D[2026-12-31], owner_id: 1},
        status: :on_track,
        completed: 12,
        total: 20,
        percentage: 60,
        estimated_completion_date: ~D[2026-12-15],
        target_count: 3
      },
      overrides
    )
  end

  defp render_programs(programs, viewer_id \\ 1) do
    assigns = %{programs: programs, viewer_id: viewer_id}

    rendered_to_string(~H"""
    <ProgramsStrip.programs_strip programs={@programs} viewer_id={@viewer_id} />
    """)
  end

  defp count_dividers(html) do
    html |> String.split("data-pill-divider") |> length() |> Kernel.-(1)
  end

  describe "programs_strip/1 — empty list" do
    test "an empty list renders nothing" do
      assert render_programs([]) == ""
    end
  end

  describe "programs_strip/1 — header" do
    test "renders the Programs label, the count and the stacked-layers icon" do
      html =
        render_programs([
          entry(),
          entry(%{program: %{id: 8, name: "Beta", target_date: ~D[2026-11-01]}})
        ])

      assert html =~ "data-programs-strip"
      assert html =~ "Programs"
      assert html =~ ~r/class="ident"[^>]*>\s*2\s*</
      assert html =~ "hero-square-3-stack-3d"
    end
  end

  describe "programs_strip/1 — card" do
    test "renders name, PROGRAM label, Due., Est., badge and N/M (P%)" do
      html = render_programs([entry()])

      assert html =~ "data-program-card"
      assert html =~ ~s(href="/programs/7")
      assert html =~ "Platform 2027"
      assert html =~ ~r/data-program-label[^>]*>.*hero-square-3-stack-3d.*Program/s
      assert html =~ "Due. Dec 31, 2026"
      assert html =~ "Est. Dec 15, 2026"
      assert html =~ "On-track"
      assert html =~ ~r/12\/20 \(60%\)/
      assert html =~ "width: 60%"
    end

    test "marks the card with a heavier 5px status-coloured left border" do
      html = render_programs([entry()])

      assert html =~ "border-left: 5px solid var(--st-ready);"
      assert html =~ "border: 1px solid var(--st-ready);"
    end

    test "shows how many targets the program holds, pluralised" do
      assert render_programs([entry()]) =~ ~r/data-target-count[^>]*>\s*3 targets\s*</

      assert render_programs([entry(%{target_count: 1})]) =~
               ~r/data-target-count[^>]*>\s*1 target\s*</
    end

    test "a nil estimate renders no Est. and no dangling divider" do
      no_estimate = render_programs([entry(%{estimated_completion_date: nil})])
      with_estimate = render_programs([entry()])

      refute no_estimate =~ "data-estimated-date"
      refute no_estimate =~ "Est."
      assert count_dividers(no_estimate) == 4
      assert count_dividers(with_estimate) == 5
    end

    test "marks an estimate that lands after the due date as a slip" do
      html = render_programs([entry(%{estimated_completion_date: ~D[2027-03-03]})])

      assert html =~ "data-estimate-slip-chip"
      assert html =~ "Slipped"
      assert html =~ "after the Dec 31, 2026 target"
    end

    test "renders all dividers for a very long program name" do
      long = String.duplicate("Programme ", 20)

      html =
        render_programs([entry(%{program: %{id: 7, name: long, target_date: ~D[2026-12-31]}})])

      assert count_dividers(html) == 5
      assert html =~ "overflow-wrap: anywhere;"
    end

    test "never de-emphasizes text with opacity" do
      refute render_programs([entry()]) =~ "opacity"
    end
  end

  describe "programs_strip/1 — owner-only link" do
    test "the owner's card links to the program page" do
      html = render_programs([entry()], 1)

      assert html =~ ~s(href="/programs/7")
      refute html =~ "data-program-card-readonly"
    end

    test "a card for a program someone else owns is plain text with the same values" do
      html = render_programs([entry()], 2)

      assert html =~ "data-program-card-readonly"
      refute html =~ ~s(href="/programs/7")
      assert html =~ "Platform 2027"
      assert html =~ ~r/12\/20 \(60%\)/
      assert html =~ "border-left: 5px solid var(--st-ready);"
    end

    test "with no viewer no card links" do
      html = render_programs([entry()], nil)

      assert html =~ "data-program-card-readonly"
      refute html =~ "href="
    end
  end

  describe "programs_strip/1 — status palette" do
    for {status, token, label} <- [
          {:complete, "done", "Complete"},
          {:on_track, "ready", "On-track"},
          {:at_risk, "doing", "At-risk"},
          {:missed, "blocked", "Missed"}
        ] do
      test "#{status} maps to --st-#{token} / #{label}" do
        html = render_programs([entry(%{status: unquote(status)})])

        assert html =~ unquote(label)

        assert html =~
                 "background: var(--st-#{unquote(token)}-soft); color: var(--st-#{unquote(token)});"

        assert html =~ "border-left: 5px solid var(--st-#{unquote(token)});"
      end
    end
  end

  describe "programs_strip/1 — translation" do
    for {locale, header, label, count} <- [
          {"de", "Programme", "Programm", "3 Zielvorgaben"},
          {"es", "Programas", "Programa", "3 metas"},
          {"fr", "Programmes", "Programme", "3 cibles"},
          {"pt", "Programas", "Programa", "3 alvos"},
          {"ja", "プログラム", "プログラム", "3 件のターゲット"},
          {"zh", "项目集", "项目集", "3 个交付目标"},
          {"en", "Programs", "Program", "3 targets"}
        ] do
      test "header, card label and target count are translated in #{locale}" do
        Gettext.put_locale(KanbanWeb.Gettext, unquote(locale))
        on_exit(fn -> Gettext.put_locale(KanbanWeb.Gettext, "en") end)

        html = render_programs([entry()])
        # Only the strip header, before its divider: in ja and zh the header
        # and the card label translate identically, so matching the whole
        # page would let the card label satisfy the header assertion.
        [strip_header, _cards] = String.split(html, "data-strip-divider", parts: 2)

        assert strip_header =~ ~r/class="ucase"[^>]*>#{unquote(header)}</
        assert html =~ ~r/data-program-label[^>]*>.*class="ucase"[^>]*>#{unquote(label)}</s
        assert html =~ ~r/data-target-count[^>]*>\s*#{unquote(count)}\s*</
      end
    end

    test "a long German name still wraps inside the card with every divider" do
      Gettext.put_locale(KanbanWeb.Gettext, "de")
      on_exit(fn -> Gettext.put_locale(KanbanWeb.Gettext, "en") end)

      long = String.duplicate("Plattformmodernisierungsprogramm ", 8)

      html =
        render_programs([entry(%{program: %{id: 7, name: long, target_date: ~D[2026-12-31]}})])

      assert count_dividers(html) == 5
      assert html =~ "overflow-wrap: anywhere;"
    end
  end
end
