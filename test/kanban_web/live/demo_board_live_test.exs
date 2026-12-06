defmodule KanbanWeb.DemoBoardLiveTest do
  # Not async: one test sets the :demo_board_tick_ms application env.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Kanban.Boards.Board
  alias Kanban.Repo
  alias Kanban.Tasks.Task
  alias KanbanWeb.DemoBoard
  alias KanbanWeb.DemoBoardLive

  @locales ~w(de en es fr ja pt zh)

  # Sends the tick the view is waiting for, as its timer would.
  defp tick(view) do
    token = :sys.get_state(view.pid).socket.assigns.tick_token
    send(view.pid, {:tick, token})
    render(view)
  end

  defp assigns(view), do: :sys.get_state(view.pid).socket.assigns

  # Ends the current story step as its timer would.
  defp story_step(view) do
    send(view.pid, {:story, assigns(view).story_token})
    render(view)
  end

  # Ends the first story step: the Ideation message goes and the goal and its
  # tasks land in Backlog.
  defp hide_intro(view), do: story_step(view)

  # Plays the whole story, so the replay's first tick is armed.
  defp finish_story(view) do
    if is_reference(assigns(view).tick_token) do
      render(view)
    else
      story_step(view)
      finish_story(view)
    end
  end

  @review_pill ~s([data-tip="Requires a human review before moving to Done"])

  # Ends the message a move brought up, as its timer would.
  defp hide_move_message(view) do
    send(view.pid, {:move_message, assigns(view).message_token})
    render(view)
  end

  # Plays the whole demo and returns every story message in the order shown.
  defp collect_messages(view, seen) do
    a = assigns(view)
    seen = record_message(seen, a.message)

    if a.message == :start_again do
      seen
    else
      next_step(view, a)
      collect_messages(view, seen)
    end
  end

  defp record_message(seen, message) when message in [nil, :start_again], do: seen

  defp record_message(seen, message),
    do: if(message in seen, do: seen, else: seen ++ [message])

  # Ends whatever is running, as its timer would: a move's message, a story
  # step or the wait before the next move.
  defp next_step(view, %{message_token: token}) when is_reference(token),
    do: hide_move_message(view)

  defp next_step(view, %{story_token: token}) when is_reference(token), do: story_step(view)
  defp next_step(view, %{tick_token: token}) when is_reference(token), do: tick(view)

  # Ends every message the last move brought up, as their timers would.
  defp clear_messages(view) do
    if assigns(view).message_token do
      hide_move_message(view)
      clear_messages(view)
    else
      render(view)
    end
  end

  # Makes `count` moves, ending each move's messages first as their timers would.
  defp moves(view, count) do
    for _ <- 1..count do
      clear_messages(view)
      tick(view)
    end

    render(view)
  end

  # Makes every move of the script, stopping before the Start Again tick.
  defp until_last_move(view) do
    cond do
      view |> assigns() |> DemoBoard.finished?() -> render(view)
      assigns(view).message_token -> hide_move_message(view) && until_last_move(view)
      true -> tick(view) && until_last_move(view)
    end
  end

  # Makes every move of the script, ending each move's message as its timer
  # would, and then the tick that brings up the Start Again card.
  defp play_script(view) do
    cond do
      assigns(view).message_token -> hide_move_message(view) && play_script(view)
      is_reference(assigns(view).tick_token) -> tick(view) && play_script(view)
      true -> render(view)
    end
  end

  defp put_live_env(key, value) do
    previous = Application.get_env(:kanban, key)
    Application.put_env(:kanban, key, value)
    on_exit(fn -> Application.put_env(:kanban, key, previous) end)
  end

  defp await(fun, tries \\ 100) do
    cond do
      fun.() -> true
      tries == 0 -> false
      true -> Process.sleep(20) && await(fun, tries - 1)
    end
  end

  defp review_pill?(view, card),
    do: has_element?(view, ~s([data-demo-card="#{card}"] #{@review_pill}), "review")

  @tasks ~w(W21 W22 W23 W24 W25 W26)

  defp column_cards(view, column) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(~s([data-demo-column="#{column}"] [data-demo-card]))
    |> LazyHTML.attribute("data-demo-card")
  end

  defp card_in?(view, card, column),
    do: has_element?(view, ~s([data-demo-column="#{column}"] [data-demo-card="#{card}"]))

  # The page renders in the marketing layout for everyone: the marketing header
  # and footer, no app shell or SideNav, and one sign-up call to action.
  defp assert_marketing_page(conn) do
    document = conn |> get(~p"/demo") |> html_response(200) |> LazyHTML.from_document()

    assert count(document, ".stride-marketing [data-demo-board].stride-screen") == 1
    assert count(document, ".stride-marketing footer") == 1
    assert count(document, "#app-shell") == 0
    assert count(document, "#app-sidebar") == 0
    refute LazyHTML.text(document) =~ "Go to my boards"

    assert_sign_up_cta(conn)
  end

  defp assert_sign_up_cta(conn) do
    {:ok, view, _html} = live(conn, ~p"/demo")
    assert has_element?(view, ~s([data-demo-cta][href="/users/register"]), "Start now")
    refute render(view) =~ "Go to my boards"
  end

  defp count(document, selector), do: document |> LazyHTML.query(selector) |> Enum.count()

  describe "GET /demo" do
    test "/demo renders the sample board without signing in", %{conn: conn} do
      html = conn |> get(~p"/demo") |> html_response(200)

      assert html =~ "data-demo-board"

      for column <- DemoBoard.columns() do
        assert html =~ ~s(data-demo-column="#{column}")
      end

      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)
      assert card_in?(view, "G20", :backlog)
      assert card_in?(view, "W21", :backlog)
      assert has_element?(view, "[data-demo-cta]", "Start now")
    end

    test "/demo renders without signing in", %{conn: conn} do
      document = conn |> get(~p"/demo") |> html_response(200) |> LazyHTML.from_document()

      head_attr = fn selector, attribute ->
        document |> LazyHTML.query("head " <> selector) |> LazyHTML.attribute(attribute)
      end

      assert [description] = head_attr.(~s(meta[name="description"]), "content")
      assert description == DemoBoardLive.meta_description()
      assert String.length(description) in 70..160
      assert head_attr.(~s(meta[name="robots"]), "content") == []

      assert head_attr.(~s(link[rel="canonical"]), "href") == [
               KanbanWeb.Endpoint.url() <> "/demo"
             ]

      assert document |> LazyHTML.query("title") |> LazyHTML.text() =~ "Live demo board"
    end

    test "/demo renders in the marketing layout, with no app shell or SideNav", %{conn: conn} do
      assert_marketing_page(conn)
    end

    test "a signed-in visitor sees the same page, with no SideNav", %{conn: conn} do
      %{conn: conn} = register_and_log_in_user(%{conn: conn})

      assert_marketing_page(conn)
    end

    test "the sitemap lists /demo" do
      assert "/demo" in KanbanWeb.SeoXML.public_paths()
    end
  end

  describe "the upload" do
    test "the board is empty while the intro shows", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(view, "[data-demo-message]")
      refute has_element?(view, "[data-demo-card]")
      refute has_element?(view, "[data-demo-goals] [data-goal-pill]")

      for column <- DemoBoard.columns() do
        assert has_element?(view, ~s([data-demo-column="#{column}"] [data-column-count]), "0")
      end
    end

    test "when the intro goes, the goal and its six tasks appear in Backlog", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      hide_intro(view)

      refute has_element?(view, "[data-demo-message]")
      assert card_in?(view, "G20", :backlog)
      for task <- @tasks, do: assert(card_in?(view, task, :backlog))

      for column <- [:ready, :doing, :review, :done] do
        refute has_element?(view, ~s([data-demo-column="#{column}"] [data-demo-card]))
      end

      assert has_element?(view, ~s([data-demo-column="backlog"] [data-column-count]), "6")
    end

    test "the goal card leads Backlog and every task carries its chip", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)

      assert has_element?(
               view,
               ~s([data-demo-column="backlog"] [data-demo-card]:first-child[data-demo-card="G20"])
             )

      assert has_element?(view, ~s([data-demo-card="G20"]), "Send board updates to Slack")
      assert has_element?(view, ~s([data-demo-card="G20"]), "GOAL")
      assert has_element?(view, ~s([data-demo-card="G20"]), "0/6")

      for task <- @tasks do
        assert has_element?(view, ~s([data-demo-card="#{task}"] [data-goal-chip]), "G20")
      end

      assert has_element?(
               view,
               ~s([data-demo-card="W21"]),
               "Add a Slack webhook setting to each board"
             )
    end

    test "the goals strip shows the goal at 0/6, without links", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)

      assert has_element?(view, "[data-demo-goals]", "Active goals")
      assert has_element?(view, "[data-demo-goals] [data-goal-pill]", "G20")
      assert has_element?(view, "[data-demo-goals] [data-goal-pill]", "0/6")
      refute has_element?(view, "[data-demo-goals] a")
      refute has_element?(view, "[data-demo-goals]", "unpromoted")
    end

    test "after the story, two agents claim W21 then W22 and move both to Done", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      assert has_element?(view, "[data-demo-activity]", "Waiting for the first agent")

      tick(view)
      assert card_in?(view, "W21", :doing)
      assert has_element?(view, ~s([data-demo-event="W21"]), "Priya / Claude claimed W21")

      hide_move_message(view)
      tick(view)
      assert card_in?(view, "W22", :doing)
      assert has_element?(view, ~s([data-demo-event="W22"]), "Marco / Codex claimed W22")

      clear_messages(view)
      tick(view)
      assert card_in?(view, "W21", :done)
      refute card_in?(view, "W21", :review)

      tick(view)
      assert card_in?(view, "W22", :done)
      assert has_element?(view, ~s([data-demo-event="W22"]), "Marco / Codex moved W22 to Done")
      refute has_element?(view, ~s([data-demo-column="review"] [data-demo-card]))
      refute has_element?(view, "[data-demo-message]")
    end

    test "after W21 is claimed and before W22 is, the before_doing message shows",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)

      tick(view)

      assert card_in?(view, "W21", :doing)
      assert card_in?(view, "W22", :ready)

      assert has_element?(
               view,
               ~s([data-demo-message="before_doing"]),
               "Before an Agent begins making changes it runs some Developer defined commands to ensure they have the latest code and that everything is in a good state to begin the work."
             )

      assert has_element?(view, ~s([data-demo-message="before_doing"] .hero-command-line))
      assert has_element?(view, ~s([data-demo-event="W21"] code), "before_doing")

      # No move is armed while it is up; a stray tick changes nothing.
      assert assigns(view).tick_token == nil
      html = render(view)
      send(view.pid, {:tick, nil})
      assert render(view) == html

      hide_move_message(view)
      refute has_element?(view, "[data-demo-message]")
      assert card_in?(view, "W22", :ready)

      tick(view)
      assert card_in?(view, "W22", :doing)
      refute has_element?(view, ~s([data-demo-message="before_doing"]))
    end

    test "before W21 moves to Done, three messages show in turn while the moves wait",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 2)

      assert card_in?(view, "W21", :doing) and card_in?(view, "W22", :doing)

      expected = [
        {"after_doing", ".hero-check-badge",
         "When an Agent is finished with implementation it runs some Developer defined commands to execute the tests, check code quality, and verify other quality characteristics."},
        {"exploratory_testing", ".hero-magnifying-glass",
         "After those commands finish the Stride Exploratory Testing plugin mitigates any risks that were identified."},
        {"security_review", ".hero-shield-check",
         "After that the Stride Security Review plugin works to mitigate any security considerations that were identified."}
      ]

      for {id, icon, text} <- expected do
        assert has_element?(view, ~s([data-demo-message="#{id}"]), text)
        assert has_element?(view, ~s([data-demo-message="#{id}"] #{icon}))

        assert view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-demo-message]")
               |> Enum.count() == 1

        # W21 has not moved, and no move is armed while a message is up.
        assert card_in?(view, "W21", :doing)
        assert assigns(view).tick_token == nil
        html = render(view)
        send(view.pid, {:tick, nil})
        assert render(view) == html

        hide_move_message(view)
      end

      refute has_element?(view, "[data-demo-message]")
      assert is_reference(assigns(view).tick_token)

      tick(view)
      assert card_in?(view, "W21", :done)
      refute has_element?(view, "[data-demo-message]")
    end

    test "each of the three messages shows for a message's length", %{conn: conn} do
      put_live_env(:demo_board_message_ms, 5_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 2)

      for id <- [:after_doing, :exploratory_testing, :security_review] do
        assert assigns(view).message == id
        assert assigns(view).tick_timer == nil
        assert is_reference(assigns(view).message_token)
        hide_move_message(view)
      end
    end

    test "the three messages are translated", %{conn: conn} do
      for locale <- ~w(de es fr ja pt zh) do
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")
        finish_story(view)
        moves(view, 2)

        for english <- [
              "When an Agent is finished",
              "Exploratory Testing plugin mitigates",
              "Security Review plugin works"
            ] do
          assert has_element?(view, "[data-demo-message]")
          refute has_element?(view, "[data-demo-message]", english), "#{locale}: #{english}"
          hide_move_message(view)
        end
      end
    end

    test "the before_doing message shows for a message's length", %{conn: conn} do
      put_live_env(:demo_board_message_ms, 5_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      tick(view)

      assert assigns(view).message == :before_doing
      assert assigns(view).tick_timer == nil
      assert is_reference(assigns(view).message_token)
    end

    test "the before_doing message is translated", %{conn: conn} do
      for locale <- ~w(de es fr ja pt zh) do
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")
        finish_story(view)
        tick(view)

        assert has_element?(view, ~s([data-demo-message="before_doing"]))
        refute has_element?(view, "[data-demo-message]", "Before an Agent begins"), locale
      end
    end

    test "the first task that needs review stops in Review and brings up the message",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 6)

      assert card_in?(view, "W23", :doing) and card_in?(view, "W24", :doing)
      assert card_in?(view, "W25", :ready)
      refute has_element?(view, "[data-demo-message]")

      tick(view)

      assert card_in?(view, "W23", :review)

      assert has_element?(
               view,
               ~s([data-demo-message="review_waits"]),
               "Tasks that need review wait in the Review column until a Human decides to accept or request changes."
             )

      # The replay waits while the message is up.
      assert assigns(view).tick_token == nil
      html = render(view)
      send(view.pid, {:tick, nil})
      assert render(view) == html

      hide_move_message(view)
      refute has_element?(view, "[data-demo-message]")
      assert is_reference(assigns(view).tick_token)
      assert card_in?(view, "W23", :review)

      # W24 finishes while W23 waits, then Alex accepts W23.
      tick(view)
      assert card_in?(view, "W24", :done) and card_in?(view, "W23", :review)

      tick(view)
      assert card_in?(view, "W23", :done)
      assert has_element?(view, ~s([data-demo-event="W23"]), "Alex accepted W23")
    end

    test "the second review task pauses in Review for the review time", %{conn: conn} do
      put_live_env(:demo_board_review_ms, 5_000)
      put_live_env(:demo_board_tick_ms, 3_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 11)

      assert card_in?(view, "W25", :doing) and card_in?(view, "W26", :doing)
      assert Process.read_timer(assigns(view).tick_timer) <= 3_000

      tick(view)
      assert card_in?(view, "W25", :review)
      assert has_element?(view, ~s([data-demo-event="W25"]), "Priya / Claude sent W25 to Review")
      remaining = Process.read_timer(assigns(view).tick_timer)
      assert remaining > 3_000 and remaining <= 5_000

      tick(view)
      assert card_in?(view, "W25", :done)
      assert has_element?(view, ~s([data-demo-event="W25"]), "Alex accepted W25")
      assert Process.read_timer(assigns(view).tick_timer) <= 3_000
    end

    test "the first review task stays in Review while its message is up", %{conn: conn} do
      put_live_env(:demo_board_message_ms, 5_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 7)

      assert card_in?(view, "W23", :review)
      assert assigns(view).tick_timer == nil
      assert is_reference(assigns(view).message_token)
    end

    test "a person in the feed shows with a human avatar, an agent with its developer",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 9)

      assert has_element?(view, ~s([data-demo-event="W23"]), "Alex accepted W23")
      refute has_element?(view, ~s([data-demo-event="W23"]), "/ Alex")
      assert has_element?(view, "[data-demo-activity]", "Priya / Claude")
    end

    test "every card ends in Done, in task order", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      assert assigns(view).tick_token == nil
      assert assigns(view).tick_timer == nil
      for card <- ["G20" | @tasks], do: assert(card_in?(view, card, :done))

      for column <- [:backlog, :ready, :doing, :review] do
        refute has_element?(view, ~s([data-demo-column="#{column}"] [data-demo-card]))
      end

      assert has_element?(view, ~s([data-demo-column="done"] [data-column-count]), "6")
      assert has_element?(view, "[data-demo-goals] [data-goal-pill]", "6/6")
      assert column_cards(view, :done) == ["G20" | @tasks]
      assert has_element?(view, ~s([data-demo-event="W26"]), "Marco / Codex moved W26 to Done")

      html = render(view)
      send(view.pid, {:tick, nil})
      assert render(view) == html
    end

    test "the review pill stays on W23 and W25 until each reaches Done", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      assert review_pill?(view, "W23") and review_pill?(view, "W25")

      moves(view, 6)
      assert card_in?(view, "W23", :doing) and review_pill?(view, "W23")
      assert card_in?(view, "W25", :ready) and review_pill?(view, "W25")

      moves(view, 1)
      assert card_in?(view, "W23", :review) and review_pill?(view, "W23")

      moves(view, 1)
      assert card_in?(view, "W23", :review) and review_pill?(view, "W23")

      moves(view, 1)
      assert card_in?(view, "W23", :done)
      refute review_pill?(view, "W23")

      moves(view, 1)
      assert card_in?(view, "W25", :doing) and review_pill?(view, "W25")

      moves(view, 2)
      assert card_in?(view, "W25", :review) and review_pill?(view, "W25")

      moves(view, 1)
      assert card_in?(view, "W25", :done)
      refute review_pill?(view, "W25")

      for card <- ~w(W21 W22 W24 W26), do: refute(review_pill?(view, card))
    end

    test "cards show in task order in every column as they arrive", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)

      for _ <- DemoBoard.script() do
        moves(view, 1)

        for column <- DemoBoard.columns() do
          cards = column_cards(view, column)

          assert cards == Enum.filter(DemoBoard.card_order(), &(&1 in cards)),
                 "#{column}: #{inspect(cards)}"
        end
      end

      # W24 reached Done before W23, but shows below it.
      assert column_cards(view, :done) == ["G20" | @tasks]
    end

    test "a stale message timer changes nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 7)
      html = render(view)

      send(view.pid, {:move_message, make_ref()})
      send(view.pid, {:move_message, nil})

      assert render(view) == html
      assert has_element?(view, ~s([data-demo-message="review_waits"]))
    end

    test "with real timers the moves run and pause for the message", %{conn: conn} do
      put_live_env(:demo_board_tick_ms, 10)
      put_live_env(:demo_board_message_ms, 10)
      put_live_env(:demo_board_pause_ms, 10)
      put_live_env(:demo_board_review_ms, 10)

      {:ok, view, _html} = live(conn, ~p"/demo")
      assert await(fn -> assigns(view).message == :start_again end)

      assert card_in?(view, "W26", :done)
      assert card_in?(view, "G20", :done)
      assert assigns(view).tick_timer == nil
      assert has_element?(view, "[data-demo-restart]", "Start Again")
    end

    test "the Start Again card comes one move-interval after the last move", %{conn: conn} do
      put_live_env(:demo_board_tick_ms, 3_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      until_last_move(view)

      assert view |> assigns() |> DemoBoard.finished?()
      assert card_in?(view, "W26", :done)
      refute has_element?(view, "[data-demo-restart]")

      # The after_goal message comes first; the card follows once it goes.
      assert assigns(view).message == :after_goal
      assert assigns(view).tick_timer == nil
      hide_move_message(view)
      refute has_element?(view, "[data-demo-restart]")
      assert Process.read_timer(assigns(view).tick_timer) <= 3_000

      tick(view)

      assert has_element?(
               view,
               ~s([data-demo-message="start_again"] [data-demo-restart]),
               "Start Again"
             )

      assert has_element?(view, ~s([data-demo-restart][href="/demo"]))
      assert has_element?(view, ~s([data-demo-restart] .hero-arrow-path))
      assert assigns(view).tick_timer == nil
    end

    test "when the goal is finished, the after_goal message shows before Start Again",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      until_last_move(view)

      assert card_in?(view, "G20", :done)
      assert has_element?(view, "[data-demo-goals] [data-goal-pill]", "6/6")

      assert has_element?(
               view,
               ~s([data-demo-message="after_goal"]),
               "When a Goal is finished another set of Developer defined commands are executed to do any final review necessary."
             )

      assert has_element?(view, ~s([data-demo-message="after_goal"] .hero-flag))
      refute has_element?(view, "[data-demo-restart]")

      html = render(view)
      send(view.pid, {:tick, nil})
      assert render(view) == html

      hide_move_message(view)
      refute has_element?(view, "[data-demo-message]")

      tick(view)
      assert has_element?(view, "[data-demo-restart]", "Start Again")
      refute has_element?(view, ~s([data-demo-message="after_goal"]))
    end

    test "the after_goal message is translated", %{conn: conn} do
      for locale <- ~w(de es fr ja pt zh) do
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")
        finish_story(view)
        until_last_move(view)

        assert has_element?(view, ~s([data-demo-message="after_goal"]))
        refute has_element?(view, "[data-demo-message]", "When a Goal is finished"), locale
      end
    end

    test "the Start Again card shows a Goal complete badge, the title and a short line",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      assert has_element?(view, "[data-demo-restart] .demo-restart-badge", "Goal complete")
      assert has_element?(view, "[data-demo-restart] .demo-restart-title", "Start Again")

      assert has_element?(
               view,
               "[data-demo-restart] .demo-restart-sub",
               "Watch the demo again from the beginning."
             )

      assert has_element?(
               view,
               ~s([data-demo-restart] .demo-restart-icon[aria-hidden="true"] .hero-arrow-path)
             )
    end

    test "the Start Again card's new text is translated", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"locale" => "de"})
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      assert has_element?(view, "[data-demo-restart]", "Ziel erreicht")
      assert has_element?(view, "[data-demo-restart]", "Die Demo noch einmal von vorn ansehen.")
    end

    test "the Start Again card stays until it is followed", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)
      html = render(view)

      send(view.pid, {:tick, nil})
      send(view.pid, {:tick, make_ref()})
      send(view.pid, {:move_message, nil})
      send(view.pid, {:story, make_ref()})

      assert render(view) == html
      assert has_element?(view, "[data-demo-restart]")
      for card <- ["G20" | @tasks], do: assert(card_in?(view, card, :done))
    end

    test "following Start Again begins the demo again from the intro", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      assert {:error, {:live_redirect, %{to: "/demo"}}} =
               view |> element("[data-demo-restart]") |> render_click()

      {:ok, again, _html} = live(conn, ~p"/demo")
      assert has_element?(again, ~s([data-demo-message="ideation"]))
      refute has_element?(again, "[data-demo-card]")
      assert assigns(again).index == 0
    end

    test "the end card adds no click binding to the read-only board", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      for selector <- ~w([phx-click] form [phx-hook] [draggable] [phx-submit] [phx-change]) do
        refute has_element?(view, "[data-demo-board] " <> selector)
      end
    end

    test "Start Again is translated", %{conn: conn} do
      for {locale, text} <- [
            {"fr", "Recommencer"},
            {"de", "Noch einmal starten"},
            {"ja", "最初から見る"}
          ] do
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")
        finish_story(view)
        play_script(view)

        assert has_element?(view, "[data-demo-restart]", text)
        refute has_element?(view, "[data-demo-restart]", "Start Again")
      end
    end

    test "a live patch to /demo changes nothing and keeps the view alive", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)
      html = render(view)

      render_patch(view, ~p"/demo")

      assert Process.alive?(view.pid)
      assert render(view) == html
    end

    test "a stale tick changes nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      html = render(view)

      send(view.pid, {:tick, make_ref()})

      assert render(view) == html
      assert assigns(view).board == DemoBoard.initial_board()
    end
  end

  describe "read-only" do
    test "no click, drag or form on the demo changes any data", %{conn: conn} do
      tasks_before = Repo.aggregate(Task, :count)
      boards_before = Repo.aggregate(Board, :count)
      {:ok, view, _html} = live(conn, ~p"/demo")
      html = render(view)

      # The pause/play button on the message card is the only click binding.
      assert has_element?(view, "[data-demo-board] [phx-click][data-demo-message-pause]")

      for selector <-
            [
              "[phx-click]:not([data-demo-message-pause])"
              | ~w(form [phx-hook] [draggable] [phx-submit] [phx-change])
            ] do
        refute has_element?(view, "[data-demo-board] " <> selector)
      end

      for event <-
            ~w(move_task move_task_to_ready view_task promote_goal_to_ready delete_task archive_task move_column open_goal save) do
        render_hook(view, event, %{"id" => "W101", "task_id" => 1, "column_id" => 2})
        assert render(view) == html
      end

      assert Process.alive?(view.pid)
      assert assigns(view).index == 0
      assert Repo.aggregate(Task, :count) == tasks_before
      assert Repo.aggregate(Board, :count) == boards_before
    end

    test "the demo reaches no database or board context" do
      for file <- [
            "lib/kanban_web/live/demo_board_live.ex",
            "lib/kanban_web/live/demo_board_messages.ex",
            "lib/kanban_web/demo_board.ex"
          ] do
        refute File.read!(file) =~ ~r/Kanban\.(Repo|Tasks|Boards|Columns|Accounts)\b|Ecto/
      end
    end

    test "cards look read-only and headers carry no add-task link", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      html = render(view)

      refute html =~ "cursor: grab"
      refute has_element?(view, "[data-demo-board] a[aria-label=\"Add Task\"]")
    end
  end

  describe "visitors and lifecycle" do
    test "two visitors each see their own independent board" do
      {:ok, first, _html} = live(build_conn(), ~p"/demo")
      {:ok, second, _html} = live(build_conn(), ~p"/demo")

      assert first.pid != second.pid

      hide_intro(first)

      assert card_in?(first, "W21", :backlog)
      refute has_element?(second, "[data-demo-card]")
      assert has_element?(second, "[data-demo-message]")
    end

    test "a reconnect starts again from the intro and the empty board", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)
      assert card_in?(view, "W21", :backlog)

      {:ok, again, _html} = live(conn, ~p"/demo")
      assert has_element?(again, "[data-demo-message]")
      refute has_element?(again, "[data-demo-card]")
    end

    test "the demo stops ticking when the visitor leaves", %{conn: conn} do
      previous = Application.get_env(:kanban, :demo_board_tick_ms)
      Application.put_env(:kanban, :demo_board_tick_ms, 60_000)
      on_exit(fn -> Application.put_env(:kanban, :demo_board_tick_ms, previous) end)

      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      first_timer = assigns(view).tick_timer
      assert is_integer(Process.read_timer(first_timer))

      tick(view)
      hide_move_message(view)
      timer = assigns(view).tick_timer
      assert Process.read_timer(first_timer) == false
      assert is_integer(Process.read_timer(timer))

      Process.flag(:trap_exit, true)
      ref = Process.monitor(view.pid)
      GenServer.stop(view.pid, :normal)
      assert_receive {:DOWN, ^ref, :process, _pid, _reason}

      assert Process.read_timer(timer) == false
    end
  end

  describe "translations" do
    for locale <- @locales do
      test "card text renders in #{locale}", %{conn: conn} do
        locale = unquote(locale)
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")
        hide_intro(view)

        {title, description} =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            {DemoBoard.card_title("W21"), DemoBoardLive.meta_description()}
          end)

        assert has_element?(view, ~s([data-demo-card="W21"]), title)
        assert String.length(description) <= 160

        if locale != "en" do
          refute title == "Add a Slack webhook setting to each board"

          refute description ==
                   Gettext.with_locale(KanbanWeb.Gettext, "en", &DemoBoardLive.meta_description/0)
        end
      end
    end
  end

  describe "the story before the first move" do
    @ideation "The Product Owner uses the Stride Ideation plugin to brainstorm the idea and upload the Goals and Tasks to the Backlog column."
    @moved_to_ready "When the Tasks are ready they are moved to the Ready column. This makes them available to Agents so they can begin working."
    @backlog_locked "Agents cannot work on Tasks in the Backlog column."
    @team_review "The team reviews the Tasks in the Backlog column for accuracy and completeness. They also decide which tasks need a Human Review."

    defp put_env(key, value) do
      previous = Application.get_env(:kanban, key)
      Application.put_env(:kanban, key, value)
      on_exit(fn -> Application.put_env(:kanban, key, previous) end)
    end

    defp message(view), do: assigns(view).message

    # Waits for the story's own timers to finish it, checking every 20 ms.
    defp await_story_end(_view, 0), do: false

    defp await_story_end(view, tries) do
      if is_reference(assigns(view).tick_token) do
        true
      else
        Process.sleep(20)
        await_story_end(view, tries - 1)
      end
    end

    test "the Ideation message shows on the first render and after connecting", %{conn: conn} do
      document = conn |> get(~p"/demo") |> html_response(200) |> LazyHTML.from_document()

      shown = LazyHTML.query(document, "[data-demo-board] [data-demo-message][role=status]")
      assert Enum.count(shown) == 1
      assert LazyHTML.text(shown) =~ @ideation

      {:ok, view, _html} = live(conn, ~p"/demo")
      assert has_element?(view, ~s([data-demo-message="ideation"]), @ideation)
    end

    test "the Ideation message capitalizes Product Owner and shows Stride Ideation in bold",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(view, ~s([data-demo-message="ideation"]), "The Product Owner uses the")
      refute has_element?(view, ~s([data-demo-message="ideation"]), "product owner")

      assert has_element?(
               view,
               ~s([data-demo-message="ideation"] .demo-message-text strong),
               "Stride Ideation"
             )

      [strong] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s([data-demo-message="ideation"] strong))
        |> Enum.to_list()

      assert LazyHTML.text(strong) == "Stride Ideation"
      assert DemoBoardLive.message_text(:ideation) == @ideation
    end

    test "the bold name sits in the sentence with single spaces around it", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      [p] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query(~s([data-demo-message="ideation"] .demo-message-text))
        |> Enum.to_list()

      assert p |> LazyHTML.text() |> String.trim() == @ideation
    end

    test "messages 7 and 8 show their plugin names in bold", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      moves(view, 2)
      hide_move_message(view)

      assert has_element?(
               view,
               ~s([data-demo-message="exploratory_testing"] strong),
               "Stride Exploratory Testing"
             )

      [p] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-demo-message] .demo-message-text")
        |> Enum.to_list()

      assert p |> LazyHTML.text() |> String.trim() ==
               "After those commands finish the Stride Exploratory Testing plugin mitigates any risks that were identified."

      hide_move_message(view)

      assert has_element?(
               view,
               ~s([data-demo-message="security_review"] strong),
               "Stride Security Review"
             )

      [p] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-demo-message] .demo-message-text")
        |> Enum.to_list()

      assert p |> LazyHTML.text() |> String.trim() ==
               "After that the Stride Security Review plugin works to mitigate any security considerations that were identified."
    end

    test "every locale keeps each plugin name in its sentence" do
      for locale <- ~w(de en es fr ja pt zh),
          {message, name} <- [
            ideation: "Stride Ideation",
            exploratory_testing: "Stride Exploratory Testing",
            security_review: "Stride Security Review"
          ] do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          text = DemoBoardLive.message_text(message)
          assert text =~ name, "#{locale}: #{message}"
          refute text =~ "%{plugin}", "#{locale}: #{message}"
        end)
      end
    end

    test "other messages render as plain text, with no bold", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      story_step(view)
      story_step(view)

      assert has_element?(view, ~s([data-demo-message="team_review"]))
      refute has_element?(view, ~s([data-demo-message] strong))
    end

    test "a translated Ideation message keeps the plugin name in English and in bold",
         %{conn: conn} do
      for {locale, text} <- [{"fr", "Le Product Owner utilise le plugin"}, {"ja", "プロダクトオーナーは"}] do
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")

        assert has_element?(view, ~s([data-demo-message="ideation"]), text)
        assert has_element?(view, ~s([data-demo-message="ideation"] strong), "Stride Ideation")
      end
    end

    test "every locale's Ideation sentence carries the bold plugin name" do
      for locale <- ~w(de en es fr ja pt zh) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          text = DemoBoardLive.message_text(:ideation)
          assert text =~ "Stride Ideation", locale
          refute text =~ "%{plugin}", locale
        end)
      end
    end

    test "the Ideation sentence is escaped before the bold name is added" do
      source = File.read!("lib/kanban_web/live/demo_board_messages.ex")

      refute source =~ "raw("
      refute File.read!("lib/kanban_web/live/demo_board_live.ex") =~ "raw("
      assert source =~ "|> Enum.map(&escape/1)"
    end

    test "the steps run in order: Ideation, the upload with no message, then team review",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      assert message(view) == :ideation
      refute has_element?(view, "[data-demo-card]")

      story_step(view)
      assert message(view) == nil
      refute has_element?(view, "[data-demo-message]")
      assert card_in?(view, "W21", :backlog)

      story_step(view)
      assert has_element?(view, ~s([data-demo-message="team_review"]), @team_review)
      refute has_element?(view, "[data-demo-message]", @ideation)
      assert card_in?(view, "W21", :backlog)

      story_step(view)
      refute has_element?(view, "[data-demo-message]")
      assert card_in?(view, "G20", :backlog)
      assert review_pill?(view, "W23")

      story_step(view)
      assert has_element?(view, ~s([data-demo-message="backlog_locked"]), @backlog_locked)
      assert review_pill?(view, "W23")
      for task <- @tasks, do: assert(card_in?(view, task, :backlog))

      story_step(view)
      assert has_element?(view, ~s([data-demo-message="moved_to_ready"]), @moved_to_ready)
      for task <- @tasks, do: assert(card_in?(view, task, :backlog))

      story_step(view)
      refute has_element?(view, "[data-demo-message]")
      assert is_reference(assigns(view).tick_token)
    end

    test "as the Ready message goes, the goal and its tasks move to Ready", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      for _ <- 1..5, do: story_step(view)
      assert message(view) == :moved_to_ready

      story_step(view)

      assert has_element?(
               view,
               ~s([data-demo-column="ready"] [data-demo-card]:first-child[data-demo-card="G20"])
             )

      for task <- @tasks, do: assert(card_in?(view, task, :ready))
      refute has_element?(view, ~s([data-demo-column="backlog"] [data-demo-card]))
      assert has_element?(view, ~s([data-demo-column="ready"] [data-column-count]), "6")
      assert has_element?(view, ~s([data-demo-column="backlog"] [data-column-count]), "0")
      assert review_pill?(view, "W23") and review_pill?(view, "W25")
      assert has_element?(view, "[data-demo-goals] [data-goal-pill]", "0/6")
    end

    test "as the team-review message goes, the third and fifth tasks get the review pill",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      story_step(view)
      story_step(view)
      assert message(view) == :team_review
      refute has_element?(view, "[data-demo-board] " <> @review_pill)

      story_step(view)

      refute has_element?(view, "[data-demo-message]")
      assert review_pill?(view, "W23")
      assert review_pill?(view, "W25")

      for task <- ~w(W21 W22 W24 W26 G20), do: refute(review_pill?(view, task))
      assert card_in?(view, "W23", :backlog) and card_in?(view, "W25", :backlog)
    end

    test "the pills stay once the story ends and ticks run", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)

      tick(view)

      assert review_pill?(view, "W23")
      assert review_pill?(view, "W25")
    end

    test "every message card is anchored to the top of the board, never centred",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      for file <- [
            "lib/kanban_web/live/demo_board_live.ex",
            "lib/kanban_web/live/demo_board_messages.ex"
          ] do
        refute File.read!(file) =~ "md:items-center"
      end

      [overlay] =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-demo-message]")
        |> LazyHTML.attribute("class")

      assert overlay =~ "items-start"
    end

    test "each message shows its place in the story, Step 1 of 10 to Step 10 of 10",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      seen = collect_messages(view, [])

      assert seen == DemoBoardLive.message_order()
      assert length(seen) == 10
    end

    test "the step label reads Step N of 10 on the first and last message", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(
               view,
               ~s([data-demo-message="ideation"] [data-demo-message-step]),
               "Step 1 of 10"
             )

      finish_story(view)
      until_last_move(view)

      assert has_element?(
               view,
               ~s([data-demo-message="after_goal"] [data-demo-message-step]),
               "Step 10 of 10"
             )
    end

    test "the timer bar runs for the message's time on screen", %{conn: conn} do
      put_live_env(:demo_board_message_ms, 10_000)
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(
               view,
               ~s([data-demo-message] .demo-message-card[style*="--demo-message-ms: 10000ms"])
             )

      assert has_element?(view, ~s([data-demo-message] .demo-message-timer[aria-hidden="true"]))
    end

    test "the step label is translated", %{conn: conn} do
      conn = Plug.Test.init_test_session(conn, %{"locale" => "fr"})
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(view, "[data-demo-message-step]", "Étape 1 sur 10")
    end

    test "only one message shows at a time", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      for _ <- 1..6 do
        assert view
               |> render()
               |> LazyHTML.from_fragment()
               |> LazyHTML.query("[data-demo-message]")
               |> Enum.count() <= 1

        story_step(view)
      end
    end

    test "a stale or crafted story message changes nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      html = render(view)

      send(view.pid, {:story, make_ref()})
      send(view.pid, {:story, nil})

      assert render(view) == html
      assert message(view) == :ideation

      finish_story(view)
      html = render(view)
      send(view.pid, {:story, make_ref()})
      assert render(view) == html
    end

    test "the replay is not armed until the story ends", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      for _ <- 1..6 do
        assert assigns(view).tick_token == nil
        send(view.pid, {:tick, nil})
        story_step(view)
      end

      assert is_reference(assigns(view).tick_token)
    end

    test "runs on its own with the configured times", %{conn: conn} do
      put_env(:demo_board_message_ms, 20)
      put_env(:demo_board_pause_ms, 20)

      {:ok, view, _html} = live(conn, ~p"/demo")
      assert await_story_end(view, 100)

      refute has_element?(view, "[data-demo-message]")
      assert card_in?(view, "G20", :ready)
    end

    test "each step waits its own time: 5 s for a message, 5 s for the pause", %{conn: conn} do
      put_env(:demo_board_message_ms, 5_000)
      put_env(:demo_board_pause_ms, 5_000)
      put_env(:demo_board_tick_ms, 3_000)

      {:ok, view, _html} = live(conn, ~p"/demo")
      assert message(view) == :ideation
      assert assigns(view).tick_timer == nil

      story_step(view)
      assert message(view) == nil

      story_step(view)
      assert message(view) == :team_review

      # The review pills, then five seconds before the next step.
      story_step(view)
      assert message(view) == nil
      assert assigns(view).tick_timer == nil

      story_step(view)
      assert message(view) == :backlog_locked
      assert assigns(view).tick_timer == nil

      story_step(view)
      assert message(view) == :moved_to_ready
      assert assigns(view).tick_timer == nil

      story_step(view)
      remaining = Process.read_timer(assigns(view).tick_timer)
      assert remaining > 0 and remaining <= 3_000
    end

    test "the defaults are 10 s per message and 5 s before the second one" do
      source = File.read!("lib/kanban_web/live/demo_board_live.ex")

      assert source =~ "@default_message_ms 10_000"
      assert source =~ "@default_pause_ms 5_000"
    end

    for locale <- ~w(de es fr ja pt zh) do
      test "both messages are translated in #{locale}", %{conn: conn} do
        conn = Plug.Test.init_test_session(conn, %{"locale" => unquote(locale)})
        {:ok, view, _html} = live(conn, ~p"/demo")

        refute has_element?(view, "[data-demo-message]", @ideation)
        assert has_element?(view, ~s([data-demo-message="ideation"]))

        story_step(view)
        story_step(view)

        assert has_element?(view, ~s([data-demo-message="team_review"]))
        refute has_element?(view, "[data-demo-message]", @team_review)

        story_step(view)
        story_step(view)

        assert has_element?(view, ~s([data-demo-message="backlog_locked"]))
        refute has_element?(view, "[data-demo-message]", @backlog_locked)

        story_step(view)

        assert has_element?(view, ~s([data-demo-message="moved_to_ready"]))
        refute has_element?(view, "[data-demo-message]", @moved_to_ready)
      end
    end
  end

  describe "pausing a story message" do
    @pause "[data-demo-message-pause]"

    defp press_pause(view), do: view |> element(@pause) |> render_click()

    # Makes moves until one brings up a message.
    defp until_move_message(view) do
      if is_reference(assigns(view).message_token),
        do: render(view),
        else: tick(view) && until_move_message(view)
    end

    defp paused_card?(view),
      do: has_element?(view, "[data-demo-message] .demo-message-card[data-paused]")

    test "pause shows a play button and resume shows a pause button again", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      assert has_element?(view, ~s(#{@pause}[aria-label="Pause message"] .hero-pause))
      refute paused_card?(view)

      press_pause(view)

      assert assigns(view).paused == :story
      assert paused_card?(view)
      assert has_element?(view, ~s(#{@pause}[aria-label="Play message"] .hero-play))
      assert has_element?(view, ~s(#{@pause}[phx-click="resume_message"]))

      press_pause(view)

      assert assigns(view).paused == nil
      refute paused_card?(view)
      assert has_element?(view, ~s(#{@pause}[aria-label="Pause message"] .hero-pause))
      assert has_element?(view, ~s(#{@pause}[phx-click="pause_message"]))
    end

    test "pausing and playing many times in a row leaves one live timer", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      for _ <- 1..20, do: press_pause(view)

      assert assigns(view).paused == nil
      assert is_reference(assigns(view).story_token)

      story_step(view)

      assert assigns(view).story_step == 1
      assert assigns(view).message == nil
    end

    test "while paused, no timer is live and the card keeps its timer bar", %{conn: conn} do
      put_live_env(:demo_board_message_ms, 10_000)
      {:ok, view, _html} = live(conn, ~p"/demo")

      card =
        ~s([data-demo-message="ideation"] .demo-message-card[style*="--demo-message-ms: 10000ms"])

      press_pause(view)

      assert assigns(view).message_timer == nil
      assert assigns(view).story_token == nil
      assert has_element?(view, card <> "[data-paused] .demo-message-timer")
      assert has_element?(view, "#demo-message-ideation")
    end

    test "resume re-arms the timer with the remaining time, not the full 10 seconds",
         %{conn: conn} do
      put_live_env(:demo_board_message_ms, 10_000)
      {:ok, view, _html} = live(conn, ~p"/demo")
      Process.sleep(60)

      press_pause(view)
      remaining = assigns(view).remaining_ms

      assert remaining > 0 and remaining < 10_000

      Process.sleep(60)
      press_pause(view)
      left = Process.read_timer(assigns(view).message_timer)

      assert left > 0 and left <= remaining
      assert assigns(view).remaining_ms == nil
      assert is_reference(assigns(view).story_token)
    end

    test "a move message resumes with its remaining time too", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      put_live_env(:demo_board_message_ms, 10_000)
      until_move_message(view)
      Process.sleep(60)

      press_pause(view)
      remaining = assigns(view).remaining_ms

      assert assigns(view).paused == :move_message
      assert remaining > 0 and remaining < 10_000

      press_pause(view)

      assert Process.read_timer(assigns(view).message_timer) <= remaining
      assert is_reference(assigns(view).message_token)
    end

    test "while paused, the stale {:story, token} from the cancelled timer does not advance the story",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      stale = assigns(view).story_token

      press_pause(view)
      send(view.pid, {:story, stale})
      render(view)

      assert assigns(view).story_step == 0
      assert assigns(view).message == :ideation
      assert assigns(view).board == DemoBoard.initial_board()

      press_pause(view)
      send(view.pid, {:story, stale})
      render(view)

      assert assigns(view).story_step == 0

      story_step(view)

      assert assigns(view).story_step == 1
    end

    test "while paused, the stale {:move_message, token} and a crafted tick move no card",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      until_move_message(view)
      %{message: message, message_token: stale, board: board, index: index} = assigns(view)

      press_pause(view)
      send(view.pid, {:move_message, stale})
      send(view.pid, {:tick, make_ref()})
      render(view)

      a = assigns(view)
      assert a.message == message
      assert a.board == board
      assert a.index == index
      assert a.tick_token == nil and a.tick_timer == nil

      press_pause(view)
      hide_move_message(view)

      refute assigns(view).message == message and assigns(view).message_token == stale
    end

    test "a queued message after a paused one shows unpaused with a full timer", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)

      until_queued = fn until_queued ->
        a = assigns(view)

        cond do
          is_reference(a.message_token) and a.queued_messages != [] -> :ok
          is_reference(a.message_token) -> hide_move_message(view) && until_queued.(until_queued)
          true -> tick(view) && until_queued.(until_queued)
        end
      end

      until_queued.(until_queued)
      [next | _] = assigns(view).queued_messages
      put_live_env(:demo_board_message_ms, 10_000)

      press_pause(view)
      press_pause(view)
      # The resumed timer is real now; end the message as it would.
      hide_move_message(view)

      a = assigns(view)
      assert a.message == next
      assert a.paused == nil and a.remaining_ms == nil
      assert Process.read_timer(a.message_timer) > 9_000
      refute paused_card?(view)
      assert has_element?(view, ~s(#{@pause}[aria-label="Pause message"]))
    end

    test "pause and resume sent with no message showing are ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      hide_intro(view)
      before = assigns(view)

      render_click(view, "pause_message", %{})
      render_click(view, "resume_message", %{"remaining_ms" => 1})

      a = assigns(view)
      assert a.message == nil
      assert a.paused == nil
      assert a.story_token == before.story_token
      assert Process.alive?(view.pid)
    end

    test "a pause in the last moments before the timer fires still lets the story go on",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      # A timer that has already fired: Process.read_timer/1 answers false for
      # it, as it does when a pause lands just as the message's timer runs out.
      fired = Process.send_after(self(), :fired, 1)
      assert_receive :fired

      :sys.replace_state(view.pid, fn state ->
        put_in(state.socket.assigns.message_timer, fired)
      end)

      press_pause(view)

      assert assigns(view).paused == :story
      assert assigns(view).remaining_ms == 0

      press_pause(view)

      # Resuming arms a 1 ms timer rather than none, so the story never stalls.
      # The test config arms no story timer of its own, so only that timer can
      # reach step 1. The timer is not read here: it can fire, and be cleared,
      # before the test reads it (D493).
      assert await(fn -> assigns(view).story_step == 1 end)
      assert assigns(view).message == nil
    end

    test "a second pause and a play when not paused change nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      token = assigns(view).story_token

      render_click(view, "resume_message", %{})

      assert assigns(view).story_token == token
      assert assigns(view).paused == nil

      render_click(view, "pause_message", %{})
      paused = assigns(view)
      render_click(view, "pause_message", %{"paused" => "false"})

      assert assigns(view) == paused
      assert assigns(view).paused == :story
    end

    test "pause and resume on the Start Again card are ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)
      html = render(view)

      render_click(view, "pause_message", %{})

      assert assigns(view).paused == nil

      render_click(view, "resume_message", %{})

      a = assigns(view)
      assert Process.alive?(view.pid)
      assert a.paused == nil
      assert a.message == :start_again
      assert a.story_token == nil and a.message_token == nil and a.message_timer == nil
      assert render(view) == html
    end

    test "the Start Again card renders no pause button", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      finish_story(view)
      play_script(view)

      assert has_element?(view, ~s([data-demo-message="start_again"]))
      refute has_element?(view, @pause)
    end

    test "every timed message card renders exactly one pause button", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      check = fn check ->
        a = assigns(view)

        if a.message not in [nil, :start_again] do
          buttons =
            view |> render() |> LazyHTML.from_fragment() |> LazyHTML.query(@pause) |> Enum.count()

          assert buttons == 1, "#{a.message} has #{buttons} pause buttons"
        end

        if a.message != :start_again, do: next_step(view, a) && check.(check)
      end

      check.(check)
    end

    test "play the whole script with a pause and resume on a story message and on a move message, and the story still ends on the Start Again card",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")
      story_step(view)
      story_step(view)
      assert assigns(view).message == :team_review

      press_pause(view)
      story_step(view)
      assert assigns(view).message == :team_review
      press_pause(view)

      finish_story(view)
      until_move_message(view)
      message = assigns(view).message

      press_pause(view)
      hide_move_message(view)
      assert assigns(view).message == message
      press_pause(view)

      play_script(view)

      assert has_element?(view, ~s([data-demo-message="start_again"]))
      assert view |> assigns() |> DemoBoard.finished?()
    end

    test "a paused run still shows every message once, in order", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/demo")

      run = fn run, seen ->
        a = assigns(view)

        if a.message in [nil, :start_again] do
          :ok
        else
          press_pause(view)
          press_pause(view)
        end

        a = assigns(view)
        seen = record_message(seen, a.message)

        if a.message == :start_again, do: seen, else: next_step(view, a) && run.(run, seen)
      end

      assert run.(run, []) == DemoBoardLive.message_order()
    end

    for locale <- @locales do
      test "the pause and play labels are translated in #{locale}", %{conn: conn} do
        locale = unquote(locale)
        conn = Plug.Test.init_test_session(conn, %{"locale" => locale})
        {:ok, view, _html} = live(conn, ~p"/demo")

        {pause, play} =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            {KanbanWeb.DemoBoardMessages.pause_label(false),
             KanbanWeb.DemoBoardMessages.pause_label(true)}
          end)

        if locale != "en", do: refute(pause == "Pause message" or play == "Play message")

        assert has_element?(view, ~s(#{@pause}[aria-label="#{pause}"]))
        press_pause(view)
        assert has_element?(view, ~s(#{@pause}[aria-label="#{play}"]))
      end
    end
  end
end
