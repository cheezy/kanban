defmodule KanbanWeb.SignalLightTest do
  @moduledoc """
  Tests for `KanbanWeb.SignalLight` (W3296): each state's icon, word and
  accessible name, the age of the last signal, the optional task identifier,
  escaping, and every locale rendering without raising.
  """
  use ExUnit.Case, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.SignalLight

  @now ~U[2026-12-19 12:00:00Z]
  @locales ~w(de en es fr ja pt zh)

  defp render_light(attrs) do
    assigns = Map.merge(%{state: :active, at: nil, now: @now, identifier: nil}, Map.new(attrs))

    rendered_to_string(~H"""
    <SignalLight.signal_light state={@state} at={@at} now={@now} identifier={@identifier} />
    """)
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds, :second)

  defp aria_label(html), do: html |> then(&Regex.run(~r/aria-label="([^"]*)"/, &1)) |> Enum.at(1)

  describe "each state" do
    for {state, icon, word} <- [
          {:active, "●", "Active"},
          {:quiet, "◐", "Quiet"},
          {:silent, "○", "Silent"},
          {:failed, "✕", "Failed"}
        ] do
      test "#{state} has its icon, visible word and accessible name" do
        html = render_light(state: unquote(state))

        assert html =~ "data-signal-light"
        assert html =~ ~s(data-signal="#{unquote(state)}")
        assert html =~ unquote(icon)
        assert html =~ unquote(word)
        assert html =~ ~s(role="img")
        assert aria_label(html) == unquote(word)
        assert html =~ ~s(title="#{unquote(word)}")
      end

      test "#{state} hides its icon from assistive technology and keeps the word visible" do
        html = render_light(state: unquote(state))

        assert html =~
                 ~r/<span aria-hidden="true" data-signal-light-icon>#{unquote(icon)}<\/span>/

        assert html =~ ~r/data-signal-light-label[^>]*>#{unquote(word)}<\/span>/
      end
    end

    test "each state has its own tokens, with no opacity" do
      assert render_light(state: :active) =~ "var(--st-done-soft)"
      assert render_light(state: :active) =~ "var(--st-done)"
      assert render_light(state: :quiet) =~ "var(--st-doing-soft)"
      assert render_light(state: :silent) =~ "var(--ink-2)"
      assert render_light(state: :silent) =~ "var(--surface-2)"
      assert render_light(state: :failed) =~ "var(--st-blocked-soft)"

      for state <- [:active, :quiet, :silent, :failed] do
        refute render_light(state: state) =~ "opacity"
      end
    end

    test "Silent is grey, never one of the status colours" do
      html = render_light(state: :silent)

      refute html =~ "--st-"
    end
  end

  describe "nil state" do
    test "renders nothing" do
      assert render_light(state: nil) |> String.trim() == ""
    end

    test "renders nothing even with an age and an identifier" do
      html = render_light(state: nil, at: ago(8), identifier: "W12")

      assert String.trim(html) == ""
      refute html =~ "W12"
    end

    test "renders nothing when the state is left out" do
      assigns = %{}

      html = rendered_to_string(~H"<SignalLight.signal_light />")

      assert String.trim(html) == ""
    end
  end

  describe "the age of the last signal" do
    test "is not shown without a time" do
      html = render_light(state: :quiet, at: nil)

      refute html =~ "last signal"
      refute html =~ "data-signal-light-age"
      assert aria_label(html) == "Quiet"
    end

    test "reads in seconds" do
      html = render_light(state: :active, at: ago(8))

      assert html =~ "last signal 8s ago"
      assert aria_label(html) == "Active, last signal 8s ago"
    end

    test "reads in minutes" do
      assert render_light(state: :quiet, at: ago(8 * 60 + 30)) =~ "last signal 8m ago"
    end

    test "reads in hours" do
      assert render_light(state: :silent, at: ago(3 * 3600 + 59)) =~ "last signal 3h ago"
    end

    test "reads in days" do
      assert render_light(state: :silent, at: ago(2 * 86_400 + 5)) =~ "last signal 2d ago"
    end

    test "reads just now under five seconds, without saying ago twice" do
      html = render_light(state: :active, at: ago(2))

      assert html =~ "last signal just now"
      refute html =~ "ago ago"
      refute html =~ "just now ago"
    end

    test "a time in the future reads just now" do
      html = render_light(state: :active, at: DateTime.add(@now, 90, :second))

      assert html =~ "last signal just now"
      refute html =~ "-1"
      refute html =~ "-90"
    end

    test "never says ago twice at any age" do
      for seconds <- [0, 4, 5, 59, 60, 3599, 3600, 86_399, 86_400, 9_000_000] do
        refute render_light(state: :quiet, at: ago(seconds)) =~ "ago ago"
      end
    end

    test "the age is read from the now it is given" do
      at = ago(60)

      assert render_light(state: :quiet, at: at, now: DateTime.add(@now, 600, :second)) =~
               "last signal 11m ago"

      assert render_light(state: :quiet, at: at, now: @now) =~ "last signal 1m ago"
    end

    test "defaults now to the time of the render" do
      assigns = %{at: DateTime.add(DateTime.utc_now(), -125, :second)}

      html =
        rendered_to_string(~H"""
        <SignalLight.signal_light state={:quiet} at={@at} />
        """)

      assert html =~ "last signal 2m ago"
    end
  end

  describe "the task identifier" do
    test "is shown before the word and named in the accessible name" do
      html = render_light(state: :quiet, at: ago(8), identifier: "W12")

      assert html =~ "data-signal-light-task"
      assert aria_label(html) == "W12: Quiet, last signal 8s ago"

      {task_at, _} = :binary.match(html, "W12")
      {word_at, _} = :binary.match(html, "data-signal-light-label")
      assert task_at < word_at
    end

    test "is named in the accessible name without an age too" do
      assert aria_label(render_light(state: :failed, identifier: "D7")) == "D7: Failed"
    end

    test "is hidden when nil" do
      html = render_light(state: :quiet, at: ago(8), identifier: nil)

      refute html =~ "data-signal-light-task"
      refute aria_label(html) =~ ":"
    end

    test "a hostile identifier is escaped in the text and in the attributes" do
      hostile = "<script>alert(\"x\")</script>\"><img src=x onerror=alert(1)>"
      html = render_light(state: :quiet, at: ago(8), identifier: hostile)

      refute html =~ "<script>"
      refute html =~ "<img"
      assert html =~ "&lt;script&gt;"
      assert aria_label(html) =~ "&lt;script&gt;"
      assert aria_label(html) =~ "&quot;"
    end
  end

  describe "state_label/1" do
    test "is the word of each state" do
      assert SignalLight.state_label(:active) == "Active"
      assert SignalLight.state_label(:quiet) == "Quiet"
      assert SignalLight.state_label(:silent) == "Silent"
      assert SignalLight.state_label(:failed) == "Failed"
    end
  end

  describe "locales" do
    for locale <- @locales do
      test "every state renders in #{locale}, with and without an age and a task" do
        Gettext.put_locale(KanbanWeb.Gettext, unquote(locale))

        for state <- [:active, :quiet, :silent, :failed],
            at <- [nil, ago(8), ago(7200)],
            identifier <- [nil, "W12"] do
          html = render_light(state: state, at: at, identifier: identifier)

          assert html =~ ~s(data-signal="#{state}")
          assert aria_label(html) != ""
        end
      end
    end
  end
end
