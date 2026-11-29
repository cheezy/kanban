defmodule KanbanWeb.BoardLive.ModalOpeningsTest do
  @moduledoc """
  D482: each opening of a board modal gets DOM ids the previous opening did
  not have, so LiveView adds a reopened modal as a new node instead of reusing
  the closing one whose `phx-remove` removal is still pending.
  """
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures

  alias KanbanWeb.BoardLive.ModalOpenings

  setup [:register_and_log_in_user]

  # The one modal root on the page (every board modal root carries phx-remove
  # and a data-cancel), or nil when none is rendered.
  defp modal_root_id(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("[phx-remove][data-cancel]")
    |> Enum.flat_map(&LazyHTML.attribute(&1, "id"))
  end

  defp socket(assigns) do
    %Phoenix.LiveView.Socket{
      assigns: Map.merge(%{__changed__: %{}, live_action: :show}, assigns)
    }
  end

  describe "track_opening/3" do
    test "starts an opening on the first params" do
      {:cont, socket} =
        ModalOpenings.track_opening(
          %{},
          "/",
          socket(%{modal_opening: nil, live_action: :board_settings})
        )

      assert is_integer(socket.assigns.modal_opening)
      assert socket.assigns.modal_opening_action == :board_settings
    end

    test "keeps the opening while the live_action stays the same" do
      start =
        socket(%{modal_opening: 5, modal_opening_action: :edit_column, live_action: :edit_column})

      {:cont, socket} = ModalOpenings.track_opening(%{}, "/", start)

      assert socket.assigns.modal_opening == 5
    end

    test "starts a new opening when the live_action changes" do
      start =
        socket(%{modal_opening: -1, modal_opening_action: :show, live_action: :integrations})

      {:cont, socket} = ModalOpenings.track_opening(%{}, "/", start)

      assert socket.assigns.modal_opening != -1
      assert socket.assigns.modal_opening > 0
      assert socket.assigns.modal_opening_action == :integrations
    end
  end

  describe "board modals" do
    setup %{user: user} do
      %{board: board_fixture(user)}
    end

    test "the integrations page renders its modal", %{conn: conn, board: board} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/integrations")

      assert [id] = modal_root_id(view)
      assert id =~ ~r/^board-integrations-modal-\d+$/
      assert has_element?(view, "##{id} [role=dialog][aria-label='Integrations']")
    end

    test "the board page renders no modal", %{conn: conn, board: board} do
      {:ok, view, html} = live(conn, ~p"/boards/#{board}")

      assert modal_root_id(view) == []
      refute html =~ "data-scroll-lock"
      refute has_element?(view, "[role=dialog]")
    end

    test "the modal renders again after leaving, with a new id", %{conn: conn, board: board} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/integrations")
      [first] = modal_root_id(view)

      render_patch(view, ~p"/boards/#{board}")
      assert modal_root_id(view) == []

      render_patch(view, ~p"/boards/#{board}/integrations")
      assert [second] = modal_root_id(view)
      assert second =~ ~r/^board-integrations-modal-\d+$/
      assert second != first
    end

    test "every live_action modal gets a new id when it is opened again",
         %{conn: conn, board: board} do
      column = column_fixture(board)

      for path <- [
            ~p"/boards/#{board}/settings",
            ~p"/boards/#{board}/members",
            ~p"/boards/#{board}/columns/new",
            ~p"/boards/#{board}/columns/#{column}/edit",
            ~p"/boards/#{board}/columns/#{column}/tasks/new"
          ] do
        {:ok, view, _html} = live(conn, path)
        [first] = modal_root_id(view)

        render_patch(view, ~p"/boards/#{board}")
        render_patch(view, path)

        assert [second] = modal_root_id(view), "no modal after reopening #{path}"
        assert second != first, "#{path} reused the closing modal's id #{first}"
      end
    end

    test "a patch that stays on the open modal keeps its id", %{conn: conn, board: board} do
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/settings")
      [first] = modal_root_id(view)

      render_patch(view, ~p"/boards/#{board}/settings?q=x")

      assert modal_root_id(view) == [first]
    end
  end
end
