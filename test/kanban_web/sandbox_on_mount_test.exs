defmodule KanbanWeb.SandboxOnMountTest do
  # async: false, because one test turns the global :sql_sandbox flag off.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Kanban.BoardsFixtures
  import Phoenix.LiveViewTest

  alias KanbanWeb.SandboxOnMount

  describe "a process linked to a page" do
    setup [:register_and_log_in_user]

    setup %{conn: conn, user: user} do
      board = ai_optimized_board_fixture(user)
      {:ok, view, _html} = live(conn, ~p"/boards/#{board}/api_tokens")
      %{view: view}
    end

    test "that ends normally leaves the page running, as in production", %{view: view} do
      page = Process.monitor(view.pid)

      end_linked_process(view.pid, :normal)

      assert render(view) =~ "API tokens"
      refute_received {:DOWN, ^page, :process, _pid, _reason}
    end

    test "that crashes still ends the page, as in production", %{view: view} do
      Process.flag(:trap_exit, true)
      page = Process.monitor(view.pid)

      capture_log(fn ->
        end_linked_process(view.pid, :boom)
        assert_receive {:DOWN, ^page, :process, _pid, _reason}, 1_000
      end)
    end
  end

  describe "on_mount/4" do
    test "changes nothing where the sandbox is off" do
      sandbox = Application.fetch_env!(:kanban, :sql_sandbox)
      Application.delete_env(:kanban, :sql_sandbox)
      on_exit(fn -> Application.put_env(:kanban, :sql_sandbox, sandbox) end)

      socket = %Phoenix.LiveView.Socket{}

      assert SandboxOnMount.on_mount(:default, %{}, %{}, socket) == {:cont, socket}
    end
  end

  # Ends a process that is linked to the page, and returns once the page has its
  # exit signal: signals between two processes arrive in order.
  defp end_linked_process(page, reason) do
    {_pid, ref} =
      spawn_monitor(fn ->
        Process.link(page)
        exit(reason)
      end)

    assert_receive {:DOWN, ^ref, :process, _pid, ^reason}
  end
end
