defmodule KanbanWeb.UserWaitLineTest do
  @moduledoc """
  Tests for `KanbanWeb.UserWaitLine` (W3376): what an agent that waits for its user
  waits for, since when, and where the answer is given.
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.UserWaitLine

  @now ~U[2026-12-25 12:00:00.000000Z]
  @line "[data-user-wait]"
  @reason "[data-user-wait-reason]"
  @age "[data-user-wait-age]"
  @hint "[data-user-wait-hint]"

  defp wait(kind, seconds), do: %{kind: kind, started_at: DateTime.add(@now, -seconds)}

  defp render(wait, opts \\ []) do
    assigns = Keyword.merge([wait: wait, now: @now], opts)
    (&UserWaitLine.line/1) |> render_component(assigns) |> LazyHTML.from_fragment()
  end

  defp text(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  test "each kind has its reason, its time and where to answer" do
    for {kind, reason} <- [permission: "Needs permission", question: "Asked a question"] do
      html = render(wait(kind, 240))

      assert text(html, @line) == "#{reason} · 4m ago Answer where the agent runs."
      # The dot is for the eye alone.
      assert count(html, "#{@line} [aria-hidden=true]") == 1
      assert UserWaitLine.reason(kind) == reason
    end
  end

  # Edge case: a wait that has just started.
  test "a wait under a minute old reads as just now" do
    for seconds <- [-90, 0, 1, 59], do: assert(age(seconds) == "just now")

    assert age(60) == "1m ago"
    assert age(3_600) == "1h ago"
  end

  defp age(seconds), do: :permission |> wait(seconds) |> render() |> text(@age)

  test "a wait of an unknown kind shows the light without a reason" do
    html = render(wait(:elicitation, 240), light?: true)

    assert text(html, "[data-signal-light-label]") == "Waiting for you"
    assert count(html, @reason) == 0
    assert text(html, @age) == "4m ago"
    refute text(html, @line) =~ "·"
    refute text(html, @line) =~ "elicitation"
    assert UserWaitLine.reason(:elicitation) == nil
  end

  test "a wait with no start time shows its reason alone" do
    html = render(%{kind: :question, started_at: nil})

    assert text(html, @line) == "Asked a question Answer where the agent runs."
    assert count(html, @age) == 0

    nothing = render(%{kind: :elicitation, started_at: nil})
    assert text(nothing, @line) == "Answer where the agent runs."
  end

  test "no wait renders nothing" do
    assert (&UserWaitLine.line/1) |> render_component(wait: nil) |> String.trim() == ""
  end

  test "the light is there only when asked for, and has no age of its own" do
    assert count(render(wait(:question, 5)), "[data-signal-light]") == 0

    html = render(wait(:question, 5), light?: true)
    assert count(html, "[data-signal-light]") == 1
    assert count(html, "[data-signal-light-age]") == 0
  end

  test "without a now the age is counted to the render" do
    html =
      render(%{kind: :question, started_at: DateTime.add(DateTime.utc_now(), -130)}, now: nil)

    assert text(html, @age) == "2m ago"
  end

  test "the line is translated in every locale, and none names the page's old name" do
    english = {"Needs permission", "Asked a question", "Answer where the agent runs."}

    lines =
      for locale <- ~w(en de es fr ja pt zh), into: %{} do
        {locale,
         Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
           permission = render(wait(:permission, 240))
           question = render(wait(:question, 240))
           refute text(permission, @line) =~ ~r/live view/i

           {text(permission, @reason), text(question, @reason), text(question, @hint)}
         end)}
      end

    assert lines["en"] == english
    assert lines["de"] |> elem(0) == "Braucht eine Freigabe"
    assert lines["ja"] |> elem(1) == "質問しました"

    for {locale, line} <- lines, locale != "en", place <- 0..2 do
      assert elem(line, place) not in ["", elem(english, place)], "#{locale} #{place}"
    end
  end

  test "the line wraps, and takes its colours from the theme with no opacity" do
    html = render_component(&UserWaitLine.line/1, wait: wait(:question, 5), now: @now)

    assert html =~ "flex-wrap: wrap"
    refute html =~ "opacity"
    refute html =~ ~r/#[0-9a-f]{3,6}\b/i
  end
end
