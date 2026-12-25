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
    assert value == %{"agent" => "Claude <b>Opus</b>", "owner" => "15", "tile" => "tile"}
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

  test "a tile's controls name its task beside the agent" do
    html = render(task: "W7")

    assert html |> LazyHTML.query("a .sr-only") |> LazyHTML.text() ==
             "Open details of Claude <b>Opus</b>, W7"

    assert html |> LazyHTML.query("button .sr-only") |> LazyHTML.text() ==
             "Show live panel of Claude <b>Opus</b>, W7"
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

  describe "action/1" do
    defp action(attrs \\ []) do
      {name, owner_key} = @identity

      [id: "tile", name: name, owner_key: owner_key, selected?: false, task: "W7"]
      |> Keyword.merge([label: "Check on it"] ++ attrs)
      |> then(&render_component(fn assigns -> WallOpener.action(assigns) end, &1))
      |> LazyHTML.from_fragment()
    end

    test "is a link to the agent's page and a button that opens the panel, each named with its task" do
      html = action()

      assert attr(html, "a", "href") == ["/agents/live/#{AgentKey.encode(@identity)}"]
      assert attr(html, "a", "id") == ["tile-action-page"]
      assert attr(html, "button", "id") == ["tile-action-panel"]

      for control <- ["a", "button"] do
        name = html |> LazyHTML.query(control) |> LazyHTML.text()
        assert name |> String.split() |> Enum.join(" ") == "Check on it W7"
      end

      # Another tile of the agent may have its panel open, which takes the focus.
      panel = "#" <> WallOpener.panel_id(@identity)

      assert [["push_focus", _], ["dispatch", %{"to" => ^panel}], ["push", push]] =
               html |> attr("button", "phx-click") |> hd() |> Jason.decode!()

      assert %{"event" => "select_agent", "value" => value} = push

      assert value == %{
               "agent" => "Claude <b>Opus</b>",
               "owner" => "15",
               "tile" => "tile",
               "open" => true
             }
    end

    test "moves the focus to the panel that is open without a scroll, and sends nothing" do
      assert [["push_focus", _], ["dispatch", %{"event" => "stride:focus-in-place", "to" => to}]] =
               [selected?: true]
               |> action()
               |> attr("button", "phx-click")
               |> hd()
               |> Jason.decode!()

      assert to == "#" <> WallOpener.panel_id(@identity)
    end

    # The controls set a display of their own, which would win over the class.
    test "one of the two is hidden by the class of the element around it, and both lie over the tile" do
      html = action()
      assert [link, button] = attr(html, "span:has(> a), span:has(> button)", "class")
      assert String.split(link) == ["inline-flex", "@min-[1040px]/wall:hidden"]
      assert String.split(button) == ["hidden", "@min-[1040px]/wall:inline-flex"]

      for class <- attr(html, "a, button", "class"), do: assert("relative" in String.split(class))
      assert attr(html, "a, button", "data-wall-opener") == []
    end
  end

  test "selected_style/1 marks the selected one only" do
    assert WallOpener.selected_style(true) =~ "var(--stride-violet)"
    assert WallOpener.selected_style(false) == ""
  end
end
