defmodule KanbanWeb.MarketingDemoBandTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.Component
  import Phoenix.LiveViewTest

  alias KanbanWeb.MarketingDemoBand

  test "links to the public demo board" do
    assigns = %{}

    html =
      rendered_to_string(~H"""
      <MarketingDemoBand.marketing_demo_card />
      """)

    assert html =~ "data-demo-band"
    assert html =~ ~s(href="/demo")
    assert html =~ "Watch a simulated demo"
    assert html =~ "See agents work a board"
  end

  test "renders translated under fr" do
    assigns = %{}

    html =
      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        rendered_to_string(~H"""
        <MarketingDemoBand.marketing_demo_card />
        """)
      end)

    refute html =~ "Watch a simulated demo"
    assert html =~ ~s(href="/demo")
  end

  defp render_band do
    assigns = %{}

    rendered_to_string(~H"""
    <MarketingDemoBand.marketing_demo_card />
    """)
    |> LazyHTML.from_fragment()
  end

  defp count(doc, selector), do: doc |> LazyHTML.query(selector) |> Enum.count()

  test "the card shows a Live demo board badge, the heading and the button" do
    doc = render_band()

    assert count(doc, ".demo-band[data-demo-band]") == 1
    assert doc |> LazyHTML.query(".demo-band-badge") |> LazyHTML.text() =~ "Live demo board"

    assert doc |> LazyHTML.query("h2.demo-band-heading") |> LazyHTML.text() =~
             "See agents work a board"

    assert count(doc, ~s(a.demo-band-button[href="/demo"][data-demo-link])) == 1
    assert count(doc, ".demo-band-button .demo-band-play[aria-hidden=true] .hero-play-solid") == 1
  end

  test "the board graphic is decorative: four columns and one travelling card, no text" do
    doc = render_band()
    [board] = doc |> LazyHTML.query("[data-demo-band-board]") |> Enum.to_list()

    assert LazyHTML.attribute(board, "aria-hidden") == ["true"]
    assert count(doc, "[data-demo-band-board] .demo-band-column") == 4
    assert count(doc, "[data-demo-band-board] .demo-band-mover") == 1
    assert count(doc, "[data-demo-band-board] .demo-band-agent") == 1

    for status <- ~w(ready doing review done) do
      assert count(doc, ".demo-band-column-head.demo-band-#{status}") == 1
    end

    assert board |> LazyHTML.text() |> String.trim() == ""
  end

  test "the badge reuses the demo page's translated title" do
    assigns = %{}

    html =
      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        rendered_to_string(~H"""
        <MarketingDemoBand.marketing_demo_card />
        """)
      end)

    title =
      Gettext.with_locale(KanbanWeb.Gettext, "fr", fn ->
        Gettext.gettext(KanbanWeb.Gettext, "Live demo board")
      end)

    refute title == "Live demo board"
    assert html =~ title
  end

  test "the travelling card and the live dot stop under reduced motion" do
    css = File.read!("assets/css/app.css")

    [_, reduced] =
      String.split(css, "Home page demo band (KanbanWeb.MarketingDemoBand)", parts: 2)

    assert reduced =~ "@media (prefers-reduced-motion: reduce)"
    assert reduced =~ ".stride-marketing .demo-band-mover,"
    assert reduced =~ "animation: none;"
  end
end
