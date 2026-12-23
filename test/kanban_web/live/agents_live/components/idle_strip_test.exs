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

    assigns = [status: status, idle_agents: agents, tiles: [], empty?: true, boards: []]
    more = [connected_count: 1, latest_activity: []]
    fragment(&Wall.wall/1, Map.merge(no_counts, Map.new(assigns ++ more)))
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
      assert attr(html, "#{@entry} > a", "id") == Enum.map(keys, &"wall-idle-#{&1}")
      assert attr(html, "#{@entry} > a", "data-phx-link") == ~w(redirect redirect)
      assert attr(html, "a", "target") == []
      assert html |> all("a .sr-only") |> hd() == "Open live view of codex"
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

      assert attr(html, "section", "aria-labelledby") == attr(html, "h2", "id")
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
      assert style(one, "a") =~ "flex-wrap: wrap"
      assert style(one, "a") =~ "overflow-wrap: anywhere"
      assert style(one, "a") =~ "min-height: 44px"

      for part <- [@entry, @name, @owner, @last_active] do
        assert {part, true} == {part, style(one, part) =~ "min-width: 0"}
      end

      refute style(one, "*") =~ ~r/nowrap|ellipsis|overflow: hidden|opacity/
    end

    @words %{
      "de" => {"Untätig", "Zuletzt aktiv", "Live-Ansicht von codex öffnen"},
      "en" => {"Idle", "Last active", "Open live view of codex"},
      "es" => {"Inactivo", "Última actividad", "Abrir la vista en vivo de codex"},
      "fr" => {"Inactif", "Dernière activité", "Ouvrir la vue en direct de codex"},
      "ja" => {"アイドル", "最終アクティブ", "codex のライブビューを開く"},
      "pt" => {"Ocioso", "Última atividade", "Abrir a visualização ao vivo de codex"},
      "zh" => {"空闲", "最近活动", "打开 codex 的实时视图"}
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

  describe "the strip on the wall" do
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
