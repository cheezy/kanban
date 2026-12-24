defmodule KanbanWeb.WallOpenerTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.AgentKey
  alias KanbanWeb.WallOpener

  @identity {"Claude <b>Opus</b>", "15"}

  defp render(attrs \\ []) do
    {name, owner_key} = @identity

    [id: "tile", name: name, owner_key: owner_key, selected?: false, describedby: "tile-text"]
    |> Keyword.merge(attrs)
    |> then(&render_component(fn assigns -> WallOpener.opener(assigns) end, &1))
    |> LazyHTML.from_fragment()
  end

  defp attr(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  test "the link opens the agent's own page and the button sends the agent it opens" do
    html = render()
    key = AgentKey.encode(@identity)

    assert attr(html, "a", "href") == ["/agents/live/#{key}"]
    assert attr(html, "a, button", "data-wall-opener") == [key, key]

    [click] = attr(html, "button", "phx-click")
    assert [["push_focus", _], ["push", push]] = Jason.decode!(click)

    assert %{"event" => "select_agent", "value" => value} = push
    assert value == %{"agent" => "Claude <b>Opus</b>", "owner" => "15"}
  end

  test "each says what it does and is described by the text it covers" do
    html = render(title: "The task")

    assert html |> LazyHTML.query("a .sr-only") |> LazyHTML.text() ==
             "Open details of Claude <b>Opus</b>"

    assert html |> LazyHTML.query("button .sr-only") |> LazyHTML.text() ==
             "Show live panel of Claude <b>Opus</b>"

    assert attr(html, "a, button", "aria-describedby") == ["tile-text", "tile-text"]
    assert attr(html, "a, button", "title") == ["The task", "The task"]
    assert html |> LazyHTML.query("b") |> Enum.empty?()
  end

  test "only an open panel is named as what the button controls" do
    assert attr(render(), "button", "aria-expanded") == ["false"]
    assert attr(render(), "button", "aria-controls") == []

    open = render(selected?: true)
    assert attr(open, "button", "aria-expanded") == ["true"]
    assert attr(open, "button", "aria-controls") == [WallOpener.panel_id(@identity)]
  end

  # An inline display would win over the class that hides the other control.
  test "one of the two is hidden by class, and neither sets a style" do
    html = render()

    assert [link] = attr(html, "a", "class")
    assert [button] = attr(html, "button", "class")
    refute "hidden" in String.split(link)
    assert "hidden" in String.split(button)
    assert attr(html, "a, button", "style") == []
  end

  test "selected_style/1 marks the selected one only" do
    assert WallOpener.selected_style(true) =~ "var(--stride-violet)"
    assert WallOpener.selected_style(false) == ""
  end
end
