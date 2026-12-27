defmodule KanbanWeb.IssueLive.Form do
  @moduledoc """
  LiveView for the GitHub issue submission form.
  It has its own page, `/issue`, and the About page embeds it with `live_render`.
  """
  use KanbanWeb, :live_view

  alias Kanban.GitHub

  @impl true
  def render(assigns) do
    ~H"""
    <.live_component
      module={KanbanWeb.IssueLive.FormComponent}
      id="issue-form"
      client_ip={@client_ip}
    />
    """
  end

  @impl true
  def mount(params, session, socket) do
    locale = session["locale"] || "en"
    Gettext.put_locale(KanbanWeb.Gettext, locale)

    {:ok,
     socket
     |> assign_head(params)
     |> assign(:configured, GitHub.configured?())
     |> assign(:client_ip, KanbanWeb.ClientIp.from_session_or_socket(session, socket))}
  end

  # A title set here would replace the one of the About page once the form connects.
  defp assign_head(socket, :not_mounted_at_router), do: socket

  defp assign_head(socket, _params) do
    assign(socket,
      page_title: gettext("Submit an Issue"),
      meta_description:
        gettext(
          "Report a defect, ask for a feature or correct a translation in Stride. You need no account, and you can follow your issue on GitHub."
        )
    )
  end
end
