defmodule KanbanWeb.AgentsLive.Components.BoardMenuTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias KanbanWeb.AgentsLive.Components.BoardMenu

  @boards [%{id: 1, name: "Alpha"}, %{id: 2, name: "Bravo"}]

  defp menu(assigns) do
    (&BoardMenu.board_menu/1)
    |> render_component(Map.merge(%{boards: @boards}, Map.new(assigns)))
    |> LazyHTML.from_fragment()
  end

  defp attr(menu, selector, name),
    do: menu |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  defp chosen(menu) do
    menu
    |> LazyHTML.query("#agents-filter-board option[selected]")
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))
  end

  # The form's id and field names are what `filter_change` of the page reads.
  test "sends filter_change with the board, and has an accessible name" do
    menu = menu([])

    assert attr(menu, "form#agents-filter-form", "phx-change") == ["filter_change"]
    assert attr(menu, "#agents-filter-board", "name") == ["board_id"]
    assert attr(menu, "#agents-filter-board", "aria-label") == ["Board"]
  end

  test "offers every board after All boards, which is chosen without one" do
    menu = menu([])

    options = LazyHTML.query(menu, "#agents-filter-board option")

    assert Enum.map(options, &(&1 |> LazyHTML.text() |> String.trim())) ==
             ["All boards", "Alpha", "Bravo"]

    assert LazyHTML.attribute(options, "value") == ["", "1", "2"]
    assert chosen(menu) == ["All boards"]
  end

  test "marks the chosen board only" do
    assert chosen(menu(board_id: 2)) == ["Bravo"]
  end

  test "carries the chosen status, or none, for a change of board to keep" do
    status = "input[type=hidden][name=status]"

    assert attr(menu(status: :quiet), status, "value") == ["quiet"]
    assert attr(menu([]), status, "value") == [""]
  end

  test "escapes a board's name" do
    html =
      render_component(&BoardMenu.board_menu/1, boards: [%{id: 1, name: "<script>x</script>"}])

    refute html =~ "<script>"
    assert html =~ "&lt;script&gt;"
  end
end
