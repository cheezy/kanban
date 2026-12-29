defmodule KanbanWeb.AgentsLive.PageTitleTest do
  @moduledoc """
  The browser tab names the Agents page on every way into it (D548).
  """
  use KanbanWeb.ConnCase

  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  alias Kanban.Columns
  alias Kanban.Tasks
  alias KanbanWeb.AgentKey

  @agent "Claude Opus 5.5"
  @titles %{
    "en" => "Agents",
    "de" => "Agenten",
    "es" => "Agentes",
    "fr" => "Agents",
    "ja" => "エージェント",
    "pt" => "Agentes",
    "zh" => "智能体"
  }

  setup [:register_and_log_in_user]

  test "agents page: sets its title", %{conn: conn, user: user} do
    ai_optimized_board_fixture(user)

    assert titles(conn) == {tab("Agents"), tab("Agents")}
  end

  test "the title is set when the person has no boards", %{conn: conn} do
    assert titles(conn) == {tab("Agents"), tab("Agents")}
  end

  test "agents page: a refused agent address leaves the Agents title", %{conn: conn} do
    {:ok, wall, _html} =
      conn |> live(~p"/agents/live/not-an-agent") |> follow_redirect(conn, ~p"/agents")

    assert page_title(wall) == tab("Agents")
  end

  test "Moving from an agent's page back to the wall changes the title",
       %{conn: conn, user: user} do
    {:ok, agent, _html} = live(conn, ~p"/agents/live/#{working_agent(user)}")
    assert page_title(agent) == tab("Live agent view")

    {:ok, wall, _html} =
      agent
      |> element("[data-agent-live-back]")
      |> render_click()
      |> follow_redirect(conn, ~p"/agents")

    assert page_title(wall) == tab("Agents")
  end

  test "the title is translated in every web locale", %{conn: conn} do
    locales = Gettext.known_locales(KanbanWeb.Gettext)
    assert MapSet.new(locales) == MapSet.new(@titles, &elem(&1, 0))

    for {locale, title} <- @titles do
      {first, connected} =
        conn |> Plug.Test.init_test_session(%{"locale" => locale}) |> titles()

      assert String.starts_with?(first, title <> " · "), "#{locale}: #{first}"
      assert connected == first
    end
  end

  # The title the page is sent with, and the one it has once connected.
  defp titles(conn) do
    conn = get(conn, ~p"/agents")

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

  defp tab(title), do: title <> " · Task Management"

  defp working_agent(user) do
    board = ai_optimized_board_fixture(user)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready)
    {:ok, _claimed, _hook} = Tasks.claim_next_task([], user, board.id, task.identifier, @agent)

    AgentKey.encode({@agent, to_string(user.id)})
  end
end
