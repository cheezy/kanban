defmodule KanbanWeb.LiveAgentPanel.FollowToggleTest do
  @moduledoc """
  Unit tests for the Follow toggle in the live agent panel's header (W3309).
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.LiveAgentPanel.FollowToggle

  @button "#follow-agent-button"
  @locales ~w(de en es fr ja pt zh)

  defp render(following, name \\ "Claude") do
    (&FollowToggle.follow_toggle/1)
    |> render_component(name: name, following: following)
    |> LazyHTML.from_fragment()
  end

  defp text(html, selector),
    do: html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp attr(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  defp in_locale(locale, fun), do: Gettext.with_locale(KanbanWeb.Gettext, locale, fun)

  test "FollowToggle renders Follow with aria-pressed false" do
    html = render(false)

    assert text(html, @button) == "Follow"
    assert attr(html, @button, "aria-pressed") == ["false"]
    assert attr(html, @button, "aria-label") == ["Follow: Claude"]
    assert attr(html, @button, "phx-value-follow") == ["true"]
    assert html |> LazyHTML.query("#{@button} .hero-star") |> Enum.count() == 1
  end

  test "FollowToggle renders Following with aria-pressed true" do
    html = render(true)

    assert text(html, @button) == "Following"
    assert attr(html, @button, "aria-pressed") == ["true"]
    assert attr(html, @button, "aria-label") == ["Following: Claude"]
    assert attr(html, @button, "phx-value-follow") == ["false"]
    assert html |> LazyHTML.query("#{@button} .hero-star-solid") |> Enum.count() == 1
  end

  test "the button takes one click at a time and shows a keyboard focus ring" do
    html = render(false)

    assert attr(html, @button, "phx-throttle") == ["500"]
    assert [class] = attr(html, @button, "class")
    assert class =~ "focus-visible:outline"
  end

  test "links to the notification preferences" do
    html = render(false)
    link = "[data-live-panel-follow-preferences]"

    assert text(html, link) == "Choose how you hear about agents you follow"
    assert attr(html, link, "href") == ["/users/notifications"]
  end

  test "an agent's name is escaped" do
    name = ~s|"><script>alert(1)</script>|
    html = render(false, name)

    assert html |> LazyHTML.query("script") |> Enum.empty?()
    assert attr(html, @button, "aria-label") == ["Follow: " <> name]
  end

  test "every locale translates the words, and the name holds the visible word" do
    for locale <- @locales, following <- [true, false] do
      html = in_locale(locale, fn -> render(following) end)
      word = text(html, @button)
      [name] = attr(html, @button, "aria-label")

      assert String.starts_with?(name, word), "#{locale}: #{name} does not start with #{word}"
      assert name =~ "Claude"

      if locale != "en" do
        refute word in ["Follow", "Following", ""]

        refute text(html, "[data-live-panel-follow-preferences]") in [
                 "Choose how you hear about agents you follow",
                 ""
               ]
      end
    end
  end

  test "Follow and Following are different words in every locale" do
    for locale <- @locales do
      {off, on} =
        in_locale(locale, fn -> {text(render(false), @button), text(render(true), @button)} end)

      refute off == on, "#{locale} says #{on} for both states"
    end
  end
end
