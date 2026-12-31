defmodule KanbanWeb.ImportLive.New do
  @moduledoc """
  The Connect page (`/imports/new`), the first page of the Jira import
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 5 and 18).

  An org-admin enters the Jira Cloud site, the account email and a classic
  API token, presses **Test connection** to see which site and account the
  token belongs to, and **Save**s it. The connections already saved in the
  workspace are listed with the runs that use them, a **Test connection**
  button of their own and **Delete stored credential**. A notice says that
  work not started in Jira comes across only through a rewrite in the team's
  own agent with the import plugin.

  Hidden behind the `:jira_import` flag like the Imports page. Anyone but an
  org-admin who may import into the destination workspace is redirected on
  mount, and every action goes through `Kanban.Imports`, which re-reads the
  user and the role at the moment of use.

  The token is write-only. The socket never holds it, a changeset or a
  `%Connection{}` with a token: the form keeps only the typed site and email
  (`@values`) and the field errors (`@errors`). The token input is rendered
  empty and ignored by patches, so an error re-render keeps what was typed,
  and a save replaces it (`@form_version`) so the browser forgets it. A
  crash in an event would log the event's payload, which holds the token, so
  each event is contained (`contained/3`).
  """
  use KanbanWeb, :live_view

  alias Ecto.Changeset
  alias Kanban.Imports
  alias KanbanWeb.ImportLive.ConnectionMessages
  alias KanbanWeb.ImportLive.Refusal

  require Logger

  @form_fields ~w(site_url email api_token)
  @shown_fields ~w(site_url email)

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    if Imports.enabled?(scope) do
      workspace = Imports.destination_workspace(scope)
      mount_state(socket, Imports.page_state(scope, workspace), scope, workspace)
    else
      {:ok, refuse_hidden(socket)}
    end
  end

  defp mount_state(socket, :admin, scope, workspace) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Connect to Jira"))
     |> assign(:workspace, workspace)
     |> assign(:connections, Imports.list_connections(scope, workspace))
     |> assign(:form, to_form(%{}, as: :connection))
     |> assign(:form_version, 0)
     |> assign(:testing, false)
     |> assign(:tested_id, nil)
     |> reset_form()}
  end

  defp mount_state(socket, :member, _scope, _workspace) do
    {:ok,
     socket
     |> put_flash(:error, gettext("Only an org-admin can connect Jira."))
     |> redirect(to: ~p"/imports")}
  end

  # In a personal workspace that would be untrue: they may well be an org-admin.
  defp mount_state(socket, state, _scope, _workspace),
    do: {:ok, Refusal.to_imports(socket, state)}

  @impl true
  def handle_event("submit", %{"connection" => params} = event, socket) do
    contained(socket, "submit", fn ->
      params = Map.take(params, @form_fields)

      case event do
        %{"intent" => "save"} -> save(socket, params)
        _test -> start_test(socket, params, nil)
      end
    end)
  end

  def handle_event("test_saved", %{"id" => id}, socket) do
    contained(socket, "test_saved", fn ->
      case parse_id(id) do
        {:ok, id} -> start_test(socket, id, id)
        :error -> {:noreply, socket}
      end
    end)
  end

  def handle_event("delete", %{"id" => id}, socket) do
    contained(socket, "delete", fn ->
      case parse_id(id) do
        {:ok, id} -> delete(socket, id)
        :error -> {:noreply, socket}
      end
    end)
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  @impl true
  def handle_async(:test, {:ok, {:ok, %{site: site, account: account}}}, socket) do
    {:noreply,
     socket
     |> assign(testing: false, errors: %{})
     |> assign(:test_result, {:ok, ConnectionMessages.connected(site, account)})}
  end

  def handle_async(:test, {:ok, {:error, %Changeset{} = changeset}}, socket) do
    {:noreply, assign(socket, testing: false, test_result: nil, errors: errors_from(changeset))}
  end

  def handle_async(:test, {:ok, {:error, {:source, reason}}}, socket) do
    {:noreply,
     socket
     |> assign(testing: false, errors: %{})
     |> assign(:test_result, {:error, ConnectionMessages.source_error(reason)})}
  end

  def handle_async(:test, {:ok, {:error, reason}}, socket),
    do: {:noreply, socket |> assign(testing: false, test_result: nil) |> refusal(reason)}

  # Cancelled by a newer test or by deleting the connection under test.
  def handle_async(:test, {:exit, {:shutdown, :cancel}}, socket), do: {:noreply, socket}

  def handle_async(:test, {:exit, _reason}, socket) do
    {:noreply,
     assign(socket, testing: false, test_result: {:error, ConnectionMessages.test_failed()})}
  end

  defp save(socket, params) do
    socket = assign(socket, :values, Map.take(params, @shown_fields))

    case Imports.create_connection(socket.assigns.current_scope, params, surface: :live_view) do
      {:ok, _connection} ->
        {:noreply, saved(socket)}

      {:error, %Changeset{} = changeset} ->
        {:noreply, assign(socket, :errors, errors_from(changeset))}

      {:error, reason} ->
        {:noreply, refusal(socket, reason)}
    end
  end

  # A new token input element (form_version) makes the browser forget the
  # saved token; a test still running is for the form just cleared.
  defp saved(socket) do
    socket
    |> cancel_async(:test)
    |> assign(testing: false, tested_id: nil)
    |> update(:form_version, &(&1 + 1))
    |> reset_form()
    |> reload_connections()
    |> put_flash(:info, gettext("Connection saved."))
  end

  # The test runs in a task: Jira can take up to its receive timeout twice.
  # A newer test replaces a running one.
  defp start_test(socket, attrs_or_id, tested_id) do
    scope = socket.assigns.current_scope

    socket =
      if is_map(attrs_or_id),
        do: assign(socket, :values, Map.take(attrs_or_id, @shown_fields)),
        else: socket

    {:noreply,
     socket
     |> cancel_async(:test)
     |> assign(testing: true, test_result: nil, tested_id: tested_id)
     |> start_async(:test, fn ->
       Imports.test_connection(scope, attrs_or_id, surface: :live_view)
     end)}
  end

  defp delete(socket, id) do
    case Imports.delete_connection(socket.assigns.current_scope, id, surface: :live_view) do
      :ok ->
        {:noreply,
         socket
         |> cancel_test_of(id)
         |> reload_connections()
         |> put_flash(:info, gettext("Stored credential deleted."))}

      {:error, reason} ->
        {:noreply, socket |> cancel_test_of(id) |> refusal(reason)}
    end
  end

  defp cancel_test_of(%{assigns: %{tested_id: id}} = socket, id) do
    socket
    |> cancel_async(:test)
    |> assign(testing: false, tested_id: nil, test_result: nil)
  end

  defp cancel_test_of(socket, _id), do: socket

  defp refusal(socket, :connection_not_found) do
    socket
    |> reload_connections()
    |> put_flash(:error, gettext("That connection no longer exists."))
  end

  defp refusal(socket, :forbidden) do
    socket
    |> put_flash(:error, gettext("Only an org-admin can connect Jira."))
    |> push_navigate(to: ~p"/imports")
  end

  defp refusal(socket, {:plan_required, :imports}), do: push_navigate(socket, to: ~p"/imports")

  # The flag is off, the user is gone or disabled, or the workspace is out
  # of reach.
  defp refusal(socket, _hidden), do: refuse_hidden(socket)

  defp reset_form(socket) do
    assign(socket, values: %{"site_url" => "", "email" => ""}, errors: %{}, test_result: nil)
  end

  defp reload_connections(socket) do
    scope = socket.assigns.current_scope
    assign(socket, :connections, Imports.list_connections(scope, socket.assigns.workspace))
  end

  # Field names and translated messages only: never the changeset, whose
  # changes and params hold the token.
  defp errors_from(%Changeset{} = changeset),
    do: Changeset.traverse_errors(changeset, &KanbanWeb.CoreComponents.translate_error/1)

  @doc false
  # The test result line's state, for its data attribute and colour.
  def test_result_kind(true, _result), do: "testing"
  def test_result_kind(false, {:ok, _message}), do: "ok"
  def test_result_kind(false, {:error, _message}), do: "error"
  def test_result_kind(false, nil), do: "none"

  @doc false
  def test_result_color(testing, result) do
    case test_result_kind(testing, result) do
      "ok" -> "var(--st-done)"
      "error" -> "var(--st-blocked)"
      _other -> "var(--ink-2)"
    end
  end

  defp parse_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {id, ""} -> {:ok, id}
      _other -> :error
    end
  end

  defp parse_id(_id), do: :error

  defp refuse_hidden(socket) do
    socket
    |> put_flash(:error, gettext("Imports are not available."))
    |> redirect(to: ~p"/boards")
  end

  # A raise, exit or throw in an event would crash the LiveView, and the
  # crash report logs the last message, whose form payload holds the typed
  # token. So it is contained here: only the exception's module (or the kind
  # of failure) is logged and reported, never its message or reason.
  defp contained(socket, event, fun) do
    fun.()
  catch
    kind, reason ->
      failure = "Import connect #{event} failed: #{failure_name(kind, reason, __STACKTRACE__)}"
      Logger.error(failure)
      report(failure, __STACKTRACE__)

      {:noreply,
       socket
       |> assign(:testing, false)
       |> put_flash(:error, gettext("Something went wrong. Please try again."))}
  end

  defp failure_name(:error, reason, stacktrace),
    do: inspect(Exception.normalize(:error, reason, stacktrace).__struct__)

  defp failure_name(kind, _reason, _stacktrace), do: inspect(kind)

  defp report(failure, stacktrace) do
    ErrorTracker.report(%RuntimeError{message: failure}, stacktrace)
  catch
    _kind, _reason -> :ok
  end
end
