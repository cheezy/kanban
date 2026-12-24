defmodule KanbanWeb.ImportLive.ScopeLists do
  @moduledoc """
  Starts the loads of what the Scope page (`KanbanWeb.ImportLive.Scope`)
  offers: the projects, the epics of the chosen ones, the boards and the
  filters. Each is a task (`Phoenix.LiveView.start_async/3`) named `:projects`,
  `:details`, `:boards` or `:filters`, which the page's `handle_async/3`
  answers, and reads Jira through `Kanban.Imports`.
  """
  import Phoenix.Component, only: [assign: 2, update: 3]
  import Phoenix.LiveView, only: [cancel_async: 2, start_async: 3]

  alias Kanban.Imports
  alias Phoenix.LiveView.Socket

  @doc "What a tab of boards or filters holds: `items` is nil until Jira answers."
  @spec empty() :: map()
  def empty, do: %{items: nil, skipped: [], error: nil, loading: false}

  @doc "Loads what the open tab offers, once."
  @spec load_open(Socket.t()) :: Socket.t()
  def load_open(%{assigns: %{chosen: %{by: "projects"}} = assigns} = socket) do
    if assigns.projects || assigns.projects_error || assigns.projects_loading,
      do: socket,
      else: load_projects(socket)
  end

  def load_open(%{assigns: %{chosen: %{by: "boards"}}} = socket),
    do: maybe_load_refs(socket, :boards)

  def load_open(%{assigns: %{chosen: %{by: "filters"}}} = socket),
    do: maybe_load_refs(socket, :filters)

  def load_open(socket), do: socket

  defp maybe_load_refs(socket, field) do
    list = socket.assigns.lists[field]
    if list.items || list.error || list.loading, do: socket, else: load_refs(socket, field)
  end

  @doc "Loads the projects, the first time or again."
  @spec load_projects(Socket.t()) :: Socket.t()
  def load_projects(socket) do
    %{current_scope: scope, run: run} = socket.assigns

    socket
    |> assign(projects: nil, projects_error: nil, projects_loading: true)
    |> start_async(:projects, fn ->
      Imports.list_scope_projects(scope, run, surface: :live_view)
    end)
  end

  @doc "Loads the boards or the filters, the first time or again."
  @spec load_refs(Socket.t(), :boards | :filters) :: Socket.t()
  def load_refs(socket, field) do
    %{current_scope: scope, run: run} = socket.assigns

    socket
    |> cancel_async(field)
    |> put(field, %{empty() | loading: true})
    |> start_async(field, fn -> list_refs(field, scope, run) end)
  end

  defp list_refs(:boards, scope, run) do
    with {:ok, %{boards: boards, skipped: skipped}} <-
           Imports.list_scope_boards(scope, run, surface: :live_view),
         do: {:ok, boards, skipped}
  end

  defp list_refs(:filters, scope, run) do
    with {:ok, %{filters: filters, skipped: skipped}} <-
           Imports.list_scope_filters(scope, run, surface: :live_view),
         do: {:ok, filters, skipped}
  end

  @doc "Sets what the boards or filters tab holds."
  @spec put(Socket.t(), :boards | :filters, map()) :: Socket.t()
  def put(socket, field, list), do: update(socket, :lists, &Map.put(&1, field, list))

  @doc """
  Loads the epics and the restricted count when the chosen projects changed.
  The projects' own load starts it for the ones chosen before.
  """
  @spec refresh_details(Socket.t(), [String.t()]) :: Socket.t()
  def refresh_details(%{assigns: %{projects: nil}} = socket, _projects), do: socket

  def refresh_details(%{assigns: %{details_for: projects}} = socket, projects), do: socket
  def refresh_details(socket, projects), do: load_details(socket, projects)

  @doc "Loads the epics and the restricted count of `projects`, or clears them for none."
  @spec load_details(Socket.t(), [String.t()]) :: Socket.t()
  def load_details(socket, []) do
    socket
    |> cancel_async(:details)
    |> assign(details_for: [], details_loading: false, details_error: nil)
    |> assign(epics: [], restricted_count: nil)
    |> update(:chosen, &%{&1 | epics: []})
  end

  def load_details(socket, projects) do
    %{current_scope: scope, run: run} = socket.assigns

    socket
    |> cancel_async(:details)
    |> assign(details_for: projects, details_loading: true, details_error: nil)
    |> start_async(:details, fn ->
      {projects, Imports.scope_choices(scope, run, projects, surface: :live_view)}
    end)
  end
end
