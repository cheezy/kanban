defmodule KanbanWeb.PageTitleTest do
  @moduledoc """
  The browser tab names the Review queue and the account settings page on every
  way into them (D556).
  """
  use KanbanWeb.ConnCase

  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Columns

  @sections ~w(profile password two_factor sso devices danger_zone)
  @titles %{
    "en" => {"Review queue", "Settings"},
    "de" => {"Prüfungswarteschlange", "Einstellungen"},
    "es" => {"Cola de revisión", "Configuración"},
    "fr" => {"File de relecture", "Paramètres"},
    "ja" => {"レビューキュー", "設定"},
    "pt" => {"Fila de revisão", "Configurações"},
    "zh" => {"审核队列", "设置"}
  }

  setup [:register_and_log_in_user]

  test "the Review queue sets its title, with and without a task in the address",
       %{conn: conn, user: user} do
    task = waiting_task(user)

    {:ok, view, _html} = live(conn, ~p"/review?task=#{task.id}")
    assert render(view) =~ task.title

    assert titles(conn, ~p"/review") == both("Review queue")
    assert titles(conn, ~p"/review?task=#{task.id}") == both("Review queue")
  end

  test "the Review queue sets its title when nothing waits for review", %{conn: conn} do
    assert titles(conn, ~p"/review") == both("Review queue")
  end

  test "account settings sets its title on each section and on the confirm-email address",
       %{conn: conn} do
    assert titles(conn, ~p"/users/settings") == both("Settings")

    for section <- @sections do
      assert titles(conn, ~p"/users/settings?section=#{section}") == both("Settings"), section
    end

    {:ok, settings, _html} =
      conn
      |> live(~p"/users/settings/confirm-email/oops")
      |> follow_redirect(conn, ~p"/users/settings")

    assert page_title(settings) == tab("Settings")
  end

  test "both titles are translated in every web locale", %{conn: conn} do
    locales = Gettext.known_locales(KanbanWeb.Gettext)
    assert MapSet.new(locales) == MapSet.new(@titles, &elem(&1, 0))

    for {locale, {review, settings}} <- @titles do
      conn = Plug.Test.init_test_session(conn, %{"locale" => locale})

      assert_translated(titles(conn, ~p"/review"), review)
      assert_translated(titles(conn, ~p"/users/settings"), settings)
    end
  end

  defp assert_translated({first, connected}, title) do
    assert String.starts_with?(first, title <> " · ")
    assert connected == first
  end

  # The title the page is sent with, and the one it has once connected.
  defp titles(conn, path) do
    conn = get(conn, path)

    first =
      conn
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query("head > title")
      |> LazyHTML.text()
      |> String.split()
      |> Enum.join(" ")

    {:ok, view, _html} = live(conn)
    {first, page_title(view)}
  end

  defp both(title), do: {tab(title), tab(title)}

  defp tab(title), do: title <> " · Task Management"

  defp waiting_task(user) do
    board = ai_optimized_board_fixture(user)

    board
    |> Columns.list_columns()
    |> Enum.find(&(&1.name == "Review"))
    |> task_fixture(%{
      title: "A task that waits for review",
      needs_review: true,
      completed_at: DateTime.utc_now(:second)
    })
  end
end
