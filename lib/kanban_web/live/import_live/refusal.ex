defmodule KanbanWeb.ImportLive.Refusal do
  @moduledoc """
  Sends a person who cannot use an import page back to the Imports page, for
  the pages that mount on `Kanban.Imports.page_state/2`. The Connect page gives
  a `:member` its own message, and uses this one for everyone else.

  Only a `:member` is told that an org-admin runs imports. In a personal
  workspace, such as the one an org-admin is left with when their Organization
  workspace is archived, that would be untrue; the Imports page itself says
  what is missing there.
  """
  use KanbanWeb, :verified_routes
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveView, only: [put_flash: 3, redirect: 2]

  alias Kanban.Imports
  alias Phoenix.LiveView.Socket

  @doc "Redirects `socket` to the Imports page; `state` is anything but `:admin`."
  @spec to_imports(Socket.t(), Imports.page_state()) :: Socket.t()
  def to_imports(socket, :member) do
    socket
    |> put_flash(:error, gettext("Imports are run by an org-admin of this Organization."))
    |> redirect(to: ~p"/imports")
  end

  def to_imports(socket, _state), do: redirect(socket, to: ~p"/imports")
end
