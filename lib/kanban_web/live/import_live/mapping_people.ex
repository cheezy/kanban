defmodule KanbanWeb.ImportLive.MappingPeople do
  @moduledoc """
  The state of the People tab of the Mapping page
  (`KanbanWeb.ImportLive.Mapping`): which people of the import match nobody
  here, and inviting them. `KanbanWeb.ImportLive.MappingPeopleParts` renders it.

  The list is loaded through `Kanban.Imports.load_people/3` in a task, on
  opening the tab and each time the run says something changed, which is also
  how a click on this page and a sent invitation show. A change that arrives
  during a load starts another one after it, so a burst of sent invitations
  neither piles up loads nor cuts one off.

  Accepting, revoking or withdrawing an invitation, or making one in the
  Workspace's settings, is no change of the run and tells it nothing. So the open
  tab is also loaded every half a minute (`refresh/1`).

  A row is named by an id made from the Jira account id. The browser sends only
  that id, and `Kanban.Imports.invite_person/4` checks everything else again.
  """
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.Component, only: [assign: 2, assign: 3]
  import Phoenix.LiveView, only: [connected?: 1, put_flash: 3, start_async: 4]

  alias Kanban.Imports
  alias Kanban.Imports.People.Invites
  alias KanbanWeb.ImportLive.MappingForm
  alias KanbanWeb.ImportLive.MappingMessages
  alias Phoenix.LiveView.Socket

  # Said about the person clicked; any other reason is about the page.
  @person_errors [
    :unknown_person,
    :already_matched,
    :already_invited,
    :already_waiting,
    :email_hidden,
    :email_invalid
  ]

  @refresh_ms to_timeout(second: 30)

  @doc """
  Gives the socket the tab's assigns, with nobody loaded, and starts the page's
  one `:refresh_people` timer. Call it once, on mount.
  """
  @spec init(Socket.t()) :: Socket.t()
  def init(socket) do
    if connected?(socket), do: refresh_later()
    assign(socket, people: nil, people_query: "", people_load: :idle, people_failed?: false)
  end

  defp refresh_later, do: Process.send_after(self(), :refresh_people, @refresh_ms)

  @doc "Loads the people again unless a load is running, on each `:refresh_people`."
  @spec refresh(Socket.t()) :: Socket.t()
  def refresh(socket) do
    refresh_later()
    if socket.assigns.people_load == :idle, do: open(socket), else: socket
  end

  @doc "Loads the people when the People tab of a fetched run is open."
  @spec open(Socket.t()) :: Socket.t()
  def open(%{assigns: %{tab: :people, run: %{status: :fetched}, people_load: :idle}} = socket) do
    %{current_scope: scope, run: %{id: id}, people: shown} = socket.assigns
    known = shown && shown.people

    socket
    |> assign(people_load: :loading, people_failed?: false)
    |> start_async(:people, fn -> Imports.load_people(scope, id, known) end,
      supervisor: Kanban.TaskSupervisor
    )
  end

  def open(%{assigns: %{tab: :people, run: %{status: :fetched}}} = socket),
    do: assign(socket, :people_load, :again)

  def open(socket), do: socket

  @doc "Shows what a load returned, and loads again when something changed since it began."
  @spec loaded(Invites.view() | nil, Socket.t()) :: Socket.t()
  def loaded(view, %{assigns: %{people_load: load}} = socket) do
    socket = assign(socket, people: view, people_load: :idle)
    if load == :again, do: open(socket), else: socket
  end

  @doc "Says that the people could not be loaded. The list shown before stays."
  @spec failed(Socket.t()) :: Socket.t()
  def failed(socket), do: assign(socket, people_load: :idle, people_failed?: true)

  @doc "Keeps the search, which may be any shape."
  @spec search(map(), Socket.t()) :: Socket.t()
  def search(params, socket),
    do: assign(socket, :people_query, MappingForm.query(params, "people"))

  @doc """
  Invites the person of the row `row_id`. `{:error, reason, socket}` when the
  refusal is about the caller or the run, for the page to act on.
  """
  @spec invite(term(), Socket.t()) :: {:ok, Socket.t()} | {:error, Invites.error(), Socket.t()}
  def invite(row_id, %{assigns: %{people: %{rows: rows}}} = socket) do
    case Enum.find(rows, &(&1.id == row_id)) do
      nil -> {:ok, socket}
      row -> socket |> request(row.person.account_id) |> invited(socket)
    end
  end

  def invite(_row_id, socket), do: {:ok, socket}

  defp request(%{assigns: %{current_scope: scope, run: run}}, account_id),
    do: Imports.invite_person(scope, run, account_id, surface: :live_view)

  # The run's broadcast loads the list again. No word about when it is sent:
  # past the hourly limit that takes hours.
  defp invited(:ok, socket),
    do: {:ok, put_flash(socket, :info, gettext("The invitation is queued."))}

  defp invited({:error, reason}, socket) when reason in @person_errors,
    do: {:ok, socket |> put_flash(:error, MappingMessages.not_invited(reason)) |> open()}

  defp invited({:error, reason}, socket), do: {:error, reason, socket}
end
