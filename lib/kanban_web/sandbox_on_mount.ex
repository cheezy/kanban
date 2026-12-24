defmodule KanbanWeb.SandboxOnMount do
  @moduledoc """
  Test-only `on_mount` hook that lets a LiveView socket process share
  the test owner's Ecto sandbox connection.

  The endpoint passes the request's `user-agent` header through to the
  socket's `connect_info`. `Phoenix.Ecto.SQL.Sandbox.metadata_for/2`
  embeds the test owner's PID in that string, and
  `Phoenix.Ecto.SQL.Sandbox.allow/2` decodes it and grants the
  spawning process access to the same checked-out connection.

  `allow/2` also makes the page trap exits, so that it finishes a query
  before it stops. A page in production does not trap them, and so never
  hears that a process linked to it ended normally. In a test it gets an
  `:EXIT` message instead: `Task.async_stream/3`, which Ecto uses to
  preload in parallel, now and then leaves one behind, and a page with no
  clause for it crashed. The hook drops that message. Any other exit
  reason still reaches the page, since it would end a page in production.

  Outside the test environment, the `:sql_sandbox` config flag is
  unset and this hook is a no-op.
  """

  alias Phoenix.LiveView

  def on_mount(:default, _params, _session, socket) do
    if Application.get_env(:kanban, :sql_sandbox) do
      {:cont, share_sandbox(socket, LiveView.get_connect_info(socket, :user_agent))}
    else
      {:cont, socket}
    end
  end

  defp share_sandbox(socket, user_agent) when is_binary(user_agent) and user_agent != "" do
    Phoenix.Ecto.SQL.Sandbox.allow(user_agent, Ecto.Adapters.SQL.Sandbox)
    LiveView.attach_hook(socket, :ignore_normal_exits, :handle_info, &ignore_normal_exit/2)
  end

  defp share_sandbox(socket, _user_agent), do: socket

  defp ignore_normal_exit({:EXIT, _pid, :normal}, socket), do: {:halt, socket}
  defp ignore_normal_exit(_message, socket), do: {:cont, socket}
end
