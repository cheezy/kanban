defmodule KanbanWeb.IssueLive.PageHeadTest do
  @moduledoc """
  The title and the meta description of `/issue` (D557). The About page embeds the
  same LiveView, and keeps its own title.
  """
  # Not async: one test changes the application's GitHub settings.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Phoenix.LiveViewTest

  alias Kanban.GitHub
  alias KanbanWeb.SeoComponents

  @title "Submit an Issue"
  @description "Report a defect, ask for a feature or correct a translation in Stride. You need no account, and you can follow your issue on GitHub."
  @titles %{
    "en" => @title,
    "de" => "Ein Problem einreichen",
    "es" => "Enviar un problema",
    "fr" => "Soumettre un problème",
    "ja" => "問題を送信",
    "pt" => "Enviar um Problema",
    "zh" => "提交问题"
  }

  test "the issue page sets its title signed out and signed in", %{conn: conn} do
    for conn <- [conn, log_in_user(conn, user_fixture())] do
      assert head(conn).title == tab(@title)

      {:ok, view, _html} = live(conn, ~p"/issue")
      assert page_title(view) == tab(@title)
    end
  end

  test "the issue page sets its own meta description", %{conn: conn} do
    assert head(conn).description == @description
    assert String.length(@description) in 70..160
    refute @description == SeoComponents.default_description()
  end

  test "the title and description are translated in every web locale", %{conn: conn} do
    locales = Gettext.known_locales(KanbanWeb.Gettext)
    assert MapSet.new(locales) == MapSet.new(@titles, &elem(&1, 0))

    descriptions =
      for {locale, title} <- @titles do
        head = conn |> Plug.Test.init_test_session(%{"locale" => locale}) |> head()

        assert String.starts_with?(head.title, title <> " · "), locale
        assert String.length(head.description) in 1..160, locale
        head.description
      end

    assert Enum.uniq(descriptions) == descriptions
  end

  test "the issue page sets its title when GitHub is not configured", %{conn: conn} do
    before = Application.fetch_env(:kanban, :github)

    on_exit(fn ->
      case before do
        {:ok, settings} -> Application.put_env(:kanban, :github, settings)
        :error -> Application.delete_env(:kanban, :github)
      end
    end)

    Application.delete_env(:kanban, :github)
    refute GitHub.configured?()

    assert %{title: title, description: @description} = head(conn)
    assert title == tab(@title)
  end

  test "the form on the About page leaves that page's title alone", %{conn: conn} do
    assert conn |> get(~p"/about") |> html_response(200) =~ "issue-form"

    # Embedded, it is mounted outside the router. A title among its assigns would
    # replace the one in the tab.
    {:ok, view, _html} = live_isolated(conn, KanbanWeb.IssueLive.Form)
    refute is_map_key(:sys.get_state(view.pid).socket.assigns, :page_title)
  end

  # What the page is sent with, before it connects.
  defp head(conn) do
    page = conn |> get(~p"/issue") |> html_response(200) |> LazyHTML.from_document()

    [description] =
      page |> LazyHTML.query(~s(head > meta[name="description"])) |> LazyHTML.attribute("content")

    title =
      page
      |> LazyHTML.query("head > title")
      |> LazyHTML.text()
      |> String.split()
      |> Enum.join(" ")

    %{title: title, description: description}
  end

  defp tab(title), do: title <> " · Task Management"
end
