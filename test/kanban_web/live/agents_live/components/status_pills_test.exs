defmodule KanbanWeb.AgentsLive.Components.StatusPillsTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Kanban.Agents.LiveRoster
  alias KanbanWeb.AgentsLive.Components.StatusPills
  alias KanbanWeb.AgentsLive.Components.Wall
  alias KanbanWeb.AgentsLive.DataLoader
  alias KanbanWeb.AgentsLive.Filters

  defp group(assigns \\ []) do
    (&StatusPills.status_pills/1)
    |> render_component(assigns)
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#agents-status-pills")
  end

  defp pills(assigns \\ []), do: assigns |> group() |> LazyHTML.query("button") |> Enum.to_list()

  defp attr(pill, name), do: pill |> LazyHTML.attribute(name) |> List.first()
  defp text(pill), do: pill |> LazyHTML.text() |> String.trim()

  describe "status_pills/1" do
    test "renders All and every status of Filters.statuses/0 in order" do
      pills = pills()

      assert Enum.map(pills, &text/1) ==
               ["All", "Waiting for you", "Active", "Quiet", "Silent"] ++
                 ["Failed hook", "Between tasks", "Waiting", "Idle"]

      assert Enum.map(pills, &attr(&1, "id")) ==
               ["agents-status-all" | Enum.map(Filters.statuses(), &"agents-status-#{&1}")]
    end

    test "marks only the chosen status as pressed" do
      for status <- [nil | Filters.statuses()] do
        pills = pills(status: status)
        {[chosen], others} = Enum.split_with(pills, &(attr(&1, "aria-pressed") == "true"))

        assert attr(chosen, "id") == "agents-status-#{status || :all}"
        assert Enum.map(others, &attr(&1, "aria-pressed")) == List.duplicate("false", 8)

        # Not by colour alone: only the chosen pill has the check mark.
        assert chosen |> LazyHTML.query(".hero-check") |> Enum.count() == 1
        assert Enum.all?(others, &(&1 |> LazyHTML.query(".hero-check") |> Enum.empty?()))
      end
    end

    test "each pill patches to its status on the wall and keeps the board" do
      hrefs =
        for pill <- pills(board_id: 7, status: :quiet) do
          assert [["patch", %{"href" => href}]] = pill |> attr("phx-click") |> Jason.decode!()
          href
        end

      assert hrefs == [
               "/agents?board_id=7"
               | Enum.map(Filters.statuses(), &"/agents?board_id=7&status=#{&1}")
             ]
    end

    test "every pill has a label in all seven locales" do
      for {locale, labels} <- [
            {"en",
             ["All", "Waiting for you", "Active", "Quiet", "Silent"] ++
               ["Failed hook", "Between tasks", "Waiting", "Idle"]},
            {"de",
             ["Alle", "Wartet auf Sie", "Aktiv", "Ruhig", "Stumm"] ++
               ["Fehlgeschlagener Hook", "Zwischen Aufgaben", "Wartend", "Untätig"]},
            {"es",
             ["Todos", "Esperándote", "Activo", "Tranquilo", "En silencio"] ++
               ["Hook fallido", "Entre tareas", "Esperando", "Inactivo"]},
            {"fr",
             ["Tous", "Vous attend", "Actif", "Calme", "Silencieux"] ++
               ["Hook en échec", "Entre deux tâches", "En attente", "Inactif"]},
            {"ja", ~w(すべて あなた待ち アクティブ 静か 応答なし フック失敗 タスク間 待機中 アイドル)},
            {"pt",
             ["Todos", "Aguardando você", "Ativo", "Quieto", "Silencioso"] ++
               ["Hook com falha", "Entre tarefas", "Em espera", "Ocioso"]},
            {"zh", ~w(全部 等待您处理 活跃 安静 无信号 钩子失败 任务间隙 等待中 空闲)}
          ] do
        rendered =
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> Enum.map(pills(), &text/1) end)

        assert {locale, rendered} == {locale, labels}
      end
    end

    test "label/1 gives a pill its text, and no status All, in every locale" do
      for locale <- ~w(en de es fr ja pt zh) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          labels = Enum.map([nil | Filters.statuses()], &StatusPills.label/1)

          assert labels == Enum.map(pills(), &text/1)
          assert labels == Enum.uniq(labels)
        end)
      end
    end

    test "names the group, wraps, and gives a phone 44-pixel targets with a visible ring" do
      group = group()

      assert attr(group, "role") == "group"
      assert attr(group, "aria-label") == "Status"
      assert attr(group, "style") =~ "flex-wrap: wrap;"

      for pill <- pills() do
        classes = pill |> attr("class") |> String.split()

        assert "min-h-11" in classes
        assert "min-w-11" in classes
        assert "focus-visible:outline-2" in classes
        # The ring's own colour, as the chosen pill's text colour would hardly show.
        assert "focus-visible:outline-[var(--ink)]" in classes
        # An inline height would win over the class.
        refute attr(pill, "style") =~ "min-height"
        assert attr(pill, "type") == "button"
      end
    end
  end

  describe "the pills on the wall, from the status of a URL" do
    # The wall as the page renders it for the filters parsed from `url`.
    defp wall(url) do
      params = Plug.Conn.Query.decode(URI.parse(url).query || "")

      no_counts =
        DataLoader.count_assigns([], %{task_sets: LiveRoster.empty(), timezone: "Etc/UTC"})

      assigns = [
        needs_you_tiles: [],
        working_tiles: [],
        groups: [],
        needs_you_count: 0,
        reviewable_task_ids: MapSet.new(),
        idle_agents: [],
        boards: [%{id: 7, name: "Team"}],
        board_id: Filters.parse_board_id(params["board_id"]),
        status: Filters.parse_status(params["status"]),
        connected_count: 0,
        latest_activity: []
      ]

      (&Wall.wall/1)
      |> render_component(Map.merge(no_counts, Map.new(assigns)))
      |> LazyHTML.from_fragment()
    end

    defp pressed(wall) do
      wall
      |> LazyHTML.query(~s(#agents-status-pills button[aria-pressed="true"]))
      |> Enum.map(&attr(&1, "id"))
    end

    defp carried(wall),
      do: wall |> LazyHTML.query("#agents-filter-form input[name=status]") |> attr("value")

    test "the pressed pill and the status the board form carries are the same one" do
      for status <- Filters.statuses() do
        wall = wall("/agents?status=#{status}")

        assert pressed(wall) == ["agents-status-#{status}"]
        assert carried(wall) == to_string(status)
      end

      for url <- ["/agents", "/agents?status=bogus"] do
        wall = wall(url)

        assert pressed(wall) == ["agents-status-all"]
        assert carried(wall) == ""
      end
    end

    test "an old bookmarked URL opens on its status and board, whatever the order of its query" do
      for url <- [
            "/agents?board_id=7&status=silent&view=wall",
            "/agents?view=wall&status=silent&board_id=7"
          ] do
        wall = wall(url)

        assert pressed(wall) == ["agents-status-silent"]

        # The pill of the same status leads back to the page's own address.
        assert [["patch", %{"href" => "/agents?board_id=7&status=silent"}]] =
                 wall
                 |> LazyHTML.query("#agents-status-silent")
                 |> attr("phx-click")
                 |> Jason.decode!()
      end
    end
  end
end
