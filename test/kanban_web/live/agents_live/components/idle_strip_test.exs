defmodule KanbanWeb.AgentsLive.Components.IdleStripTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Kanban.Agents.Agent
  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.Components.IdleStrip
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters
  alias KanbanWeb.LocalTime

  @at ~N[2026-12-22 16:02:27]
  @strip "[data-wall-idle]"
  @entry "[data-wall-idle-agent]"
  @name "[data-wall-idle-name]"
  @owner "[data-agent-owner]"
  @last_active "[data-wall-idle-last-active]"

  defp agent(name, attrs \\ []) do
    owner = %{id: 7, name: "Ana", email: "ana@example.com"}
    base = [name: name, owner_key: "7", owner: owner, status: :idle, last_active_at: @at]
    struct!(Agent, Keyword.merge(base, attrs))
  end

  defp render(agents), do: fragment(&IdleStrip.idle_strip/1, agents: agents)

  # The wall as the page renders it with no tile.
  defp wall(status, agents) do
    no_counts =
      DataLoader.count_assigns([], %{task_sets: LiveRoster.empty(), timezone: "Etc/UTC"})

    assigns = [status: status, idle_agents: agents] ++ no_tiles()
    fragment(&Wall.wall/1, Map.merge(no_counts, Map.new(assigns)))
  end

  # The rest of what a wall with no tile and no board takes.
  defp no_tiles do
    [needs_you_tiles: [], working_tiles: [], groups: [], needs_you_count: 0] ++
      [reviewable_task_ids: MapSet.new(), boards: [], connected_count: 1, latest_activity: []]
  end

  defp fragment(component, assigns),
    do: component |> render_component(assigns) |> LazyHTML.from_fragment()

  defp in_locale(locale, fun), do: Gettext.with_locale(KanbanWeb.Gettext, locale, fun)

  defp all(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp attr(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  defp style(html, selector), do: html |> attr(selector, "style") |> Enum.join()

  describe "idle_strip/1" do
    test "idle_strip/1 renders the count, names, owners and last activity" do
      html = render([agent("codex"), agent("cursor", owner_key: "8", owner: %{name: "Priya"})])

      assert all(html, "h2") == ["Idle · 2"]
      assert all(html, @name) == ["codex", "cursor"]
      assert all(html, @owner) == ["· Operator Ana", "· Operator Priya"]

      time = LocalTime.format(@at, :short_datetime)
      assert all(html, @last_active) == List.duplicate("· Last active #{time}", 2)
    end

    test "idle_strip/1 orders by the most recent activity" do
      ago = &NaiveDateTime.add(@at, -&1, :hour)

      html =
        render([
          agent("never", last_active_at: nil),
          agent("oldest", last_active_at: ago.(30)),
          agent("newest", last_active_at: ago.(1)),
          agent("zed", last_active_at: ago.(3)),
          agent("abe", last_active_at: ago.(3))
        ])

      assert all(html, @name) == ~w(newest abe zed oldest never)
    end

    test "idle_strip/1 renders nothing for no agents" do
      assert (&IdleStrip.idle_strip/1) |> render_component(agents: []) |> String.trim() == ""
    end

    test "idle_strip/1 renders an agent with no last activity or owner" do
      html = render([agent("codex", owner_key: "none", owner: nil, last_active_at: nil)])

      assert all(html, "h2") == ["Idle · 1"]
      assert all(html, @name) == ["codex"]
      # Neither leaves its separator or its label behind.
      assert count(html, "#{@owner}, #{@last_active}, time") == 0
      refute html |> all(@entry) |> hd() =~ "·"
    end

    test "names an owner without a name by email" do
      html = render([agent("codex", owner: %{name: nil, email: "sam@example.com"})])
      assert all(html, @owner) == ["· Operator sam@example.com"]
    end

    test "links each agent to its live panel in the same tab, by its key only" do
      agents = [agent("codex"), agent("codex", owner_key: "8")]
      html = render(agents)

      keys = for %{name: name, owner_key: key} <- agents, do: AgentKey.encode({name, key})
      assert attr(html, "#{@entry} > a", "href") == Enum.map(keys, &"/agents/live/#{&1}")
      assert attr(html, @entry, "id") == Enum.map(keys, &"wall-idle-#{&1}")
      assert attr(html, "#{@entry} > a", "data-phx-link") == ~w(redirect redirect)
      assert attr(html, "a", "target") == []
      assert html |> all("a .sr-only") |> hd() == "Open details of codex"
    end

    test "marks only the entry of the agent whose panel is open, recent or folded away" do
      agents = [agent("codex"), agent("codex", owner_key: "8")]

      for listed <- [
            [agents: agents, selected_agent: {"codex", "8"}],
            [agents: [], older: agents, open?: true, selected_agent: {"codex", "8"}]
          ] do
        html = fragment(&IdleStrip.idle_strip/1, listed)

        assert attr(html, @entry, "data-selected") == ~w(false true)
        assert attr(html, "[data-wall-open-panel]", "aria-expanded") == ~w(false true)
        assert [plain, marked] = attr(html, @entry, "style")
        refute plain =~ "--stride-violet"
        assert marked =~ "--stride-violet"
      end
    end

    test "shows the time in the viewer's own zone, through local_time" do
      LocalTime.put_timezone("America/Toronto")
      html = render([agent("codex")])

      assert all(html, "time") == [LocalTime.format(@at, :short_datetime, "America/Toronto")]
      assert attr(html, "time", "datetime") == [LocalTime.utc_iso8601(@at)]
    end

    test "renders a name and an owner holding markup as text" do
      markup = "<script>alert('x')</script>"
      html = render([agent(markup, owner: %{name: "<b>Ana</b>"})])

      assert all(html, @name) == [markup]
      assert all(html, @owner) == ["· Operator <b>Ana</b>"]
      assert count(html, "script, b") == 0
    end

    test "is a labelled section and no live region" do
      html = render([agent("codex")])

      assert attr(html, "section", "aria-label") == ["Idle"]
      assert count(html, "[aria-live], [role=status], [role=log]") == 0
    end

    # The width in pixels is the browser's; what a component can promise is that
    # no part of an entry refuses to wrap or to shrink.
    test "lets many agents and a long name or owner wrap, and separates the parts in text" do
      long = String.duplicate("a", 120)
      html = render(for n <- 1..40, do: agent("#{long}#{n}", owner: %{name: long}))

      assert all(html, "h2") == ["Idle · 40"]
      assert count(html, @entry) == 40

      one = render([agent(long, owner: %{name: long})])
      assert style(one, "ul") =~ "flex-wrap: wrap"
      assert style(one, @entry) =~ "max-width: 100%"
      assert style(one, "#{@entry} > div") =~ "flex-wrap: wrap"
      assert style(one, "#{@entry} > div") =~ "overflow-wrap: anywhere"
      assert style(one, "#{@entry} > div") =~ "min-height: 44px"

      for part <- [@entry, @name, @owner, @last_active] do
        assert {part, true} == {part, style(one, part) =~ "min-width: 0"}
      end

      refute style(one, "*") =~ ~r/nowrap|ellipsis|overflow: hidden|opacity/
    end

    @words %{
      "de" => {"Untätig", "Zuletzt aktiv", "Details von codex öffnen"},
      "en" => {"Idle", "Last active", "Open details of codex"},
      "es" => {"Inactivo", "Última actividad", "Abrir los detalles de codex"},
      "fr" => {"Inactif", "Dernière activité", "Ouvrir les détails de codex"},
      "ja" => {"アイドル", "最終アクティブ", "codex の詳細を開く"},
      "pt" => {"Ocioso", "Última atividade", "Abrir os detalhes de codex"},
      "zh" => {"空闲", "最近活动", "打开 codex 的详情"}
    }

    test "idle_strip/1 renders in all seven locales" do
      assert @words |> Map.keys() |> Enum.sort() ==
               KanbanWeb.Gettext |> Gettext.known_locales() |> Enum.sort()

      for {locale, {idle, last_active, open}} <- @words do
        {html, time} =
          in_locale(locale, fn ->
            {render([agent("codex")]), LocalTime.format(@at, :short_datetime)}
          end)

        assert {locale, all(html, "h2")} == {locale, ["#{idle} · 1"]}
        assert {locale, all(html, @last_active)} == {locale, ["· #{last_active} #{time}"]}
        assert {locale, html |> all("a .sr-only") |> hd()} == {locale, open}

        # The longer German words too: nothing pins them to one line on a phone.
        refute style(html, "*") =~ "nowrap"
      end
    end
  end

  describe "the line that folds the older agents" do
    @line "[data-wall-idle-older] > button"

    defp fold(agents, older, open? \\ false),
      do: fragment(&IdleStrip.idle_strip/1, agents: agents, older: older, open?: open?)

    test "With no older agent there is no folded line" do
      html = fold([agent("codex")], [], true)
      assert count(html, "#{@line}, [data-wall-idle-older]") == 0
      assert all(html, @name) == ["codex"]
    end

    # Edge case: only older agents and no recent one.
    test "With only older agents the strip shows the line alone" do
      html = fold([], [agent("codex")])

      assert all(html, @strip) == ["Show 1 not seen in 24 hours"]
      assert count(html, "h2, ul") == 0
      assert attr(html, "section", "aria-label") == ["Idle"]
    end

    test "The strip heading and folded line read correctly with one agent and with many" do
      many = for n <- 1..4, do: agent("agent#{n}")

      one = fold([agent("codex")], [agent("cursor")])
      assert all(one, "h2") == ["Idle · 1"]
      assert all(one, @line) == ["Show 1 not seen in 24 hours"]

      html = fold(many, many)
      assert all(html, "h2") == ["Idle · 4"]
      assert all(html, @line) == ["Show 4 not seen in 24 hours"]
    end

    test "is a button that says whether its list is open, and names it only when it is there" do
      older = [agent("cursor")]
      closed = fold([], older)
      open = fold([], older, true)

      assert attr(closed, @line, "type") == ["button"]
      assert attr(closed, @line, "phx-click") == ["toggle_older_idle"]
      assert attr(closed, @line, "aria-expanded") == ["false"]
      assert attr(closed, @line, "aria-controls") == []
      assert count(closed, @entry) == 0

      assert attr(open, @line, "aria-expanded") == ["true"]
      assert attr(open, @line, "aria-controls") == attr(open, "ul", "id")
      assert all(open, @line) == all(closed, @line)
      assert style(open, @line) =~ "min-height: 44px"
      refute style(open, "*") =~ ~r/nowrap|ellipsis|overflow: hidden|opacity/
    end

    test "opens a list of each one's name, owner and last activity, the latest first" do
      older = [
        agent("aider", last_active_at: nil),
        agent("cursor", last_active_at: NaiveDateTime.add(@at, -30, :hour)),
        agent("gemini", owner_key: "8", owner: %{name: "Priya"})
      ]

      html = fold([agent("codex")], older, true)
      list = "#wall-idle-older-list"

      assert all(html, "[data-wall-idle-recent] #{@name}") == ["codex"]
      assert all(html, "#{list} #{@name}") == ~w(gemini cursor aider)

      assert all(html, "#{list} #{@owner}") == [
               "· Operator Priya" | List.duplicate("· Operator Ana", 2)
             ]

      assert all(html, "#{list} time") ==
               for(
                 at <- [@at, NaiveDateTime.add(@at, -30, :hour)],
                 do: LocalTime.format(at, :short_datetime)
               )
    end

    test "renders a name and an owner holding markup as text" do
      html = fold([], [agent("<script>x</script>", owner: %{name: "<b>Ana</b>"})], true)

      assert all(html, @name) == ["<script>x</script>"]
      assert count(html, "script, b") == 0
    end

    @folded %{
      "de" =>
        {"1 anzeigen, seit 24 Stunden nicht gesehen", "4 anzeigen, seit 24 Stunden nicht gesehen"},
      "en" => {"Show 1 not seen in 24 hours", "Show 4 not seen in 24 hours"},
      "es" => {"Mostrar 1 no visto en 24 horas", "Mostrar 4 no vistos en 24 horas"},
      "fr" =>
        {"Afficher 1 agent non vu depuis 24 heures", "Afficher 4 agents non vus depuis 24 heures"},
      "ja" => {"24 時間見られていない 1 件を表示", "24 時間見られていない 4 件を表示"},
      "pt" => {"Mostrar 1 não visto há 24 horas", "Mostrar 4 não vistos há 24 horas"},
      "zh" => {"显示 24 小时内未出现的 1 个", "显示 24 小时内未出现的 4 个"}
    }

    test "reads correctly with one agent and with many in all seven locales" do
      assert @folded |> Map.keys() |> Enum.sort() ==
               KanbanWeb.Gettext |> Gettext.known_locales() |> Enum.sort()

      many = for n <- 1..4, do: agent("agent#{n}")

      for {locale, {one, four}} <- @folded do
        lines =
          in_locale(locale, fn ->
            Enum.map([[agent("codex")], many], &all(fold([], &1), @line))
          end)

        assert {locale, lines} == {locale, [[one], [four]]}
      end
    end
  end

  describe "the strip on the wall" do
    # Edge case: the status filter Idle with only older agents.
    test "Idle with only older agents shows the folded line in place of the message" do
      no_counts =
        DataLoader.count_assigns([], %{task_sets: LiveRoster.empty(), timezone: "Etc/UTC"})

      wall = fn status ->
        assigns = [status: status, idle_agents: [], older_idle_agents: [agent("codex")]]
        fragment(&Wall.wall/1, Map.merge(no_counts, Map.new(assigns ++ no_tiles())))
      end

      assert all(wall.(:idle), @strip) == ["Show 1 not seen in 24 hours"]
      assert count(wall.(:idle), "#wall-empty") == 0

      # All still says that no task is claimed; the other statuses fold nothing.
      assert all(wall.(nil), "#wall-empty") == ["No task is claimed right now."]
      assert count(wall.(nil), @strip) == 1
      assert count(wall.(:quiet), @strip) == 0
    end

    test "All with no task claimed shows the empty message and the strip together" do
      html = wall(nil, [agent("codex")])

      assert all(html, "#wall-empty") == ["No task is claimed right now."]
      assert count(html, "[data-wall-cards] #{@strip}") == 1
      assert all(html, @name) == ["codex"]
    end

    test "Idle shows the strip in place of the message, which stays when no agent is idle" do
      html = wall(:idle, [agent("codex")])
      assert count(html, @strip) == 1
      assert count(html, "#wall-empty") == 0

      html = wall(:idle, [])
      assert count(html, @strip) == 0
      assert all(html, "#wall-empty") == ["No agent matches the status “Idle”."]
    end

    test "every other status hides the strip and keeps its message" do
      for status <- Filters.statuses() -- [:idle] do
        html = wall(status, [agent("codex")])
        assert {status, count(html, @strip)} == {status, 0}
        assert {status, count(html, "#wall-empty")} == {status, 1}
      end
    end

    test "comes after the grid and before the Latest activity panel" do
      html = wall(nil, [agent("codex")])

      assert count(html, "[data-wall-cards] > #wall-grid + div > #{@strip}") == 1
      assert count(html, "[data-wall-cards] + div > [data-wall-latest-activity]") == 1
    end
  end
end
