defmodule KanbanWeb.AgentsLive.Components.WallStatsTest do
  # Not async: one test changes the configured thresholds.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Kanban.Agents
  alias KanbanWeb.AgentsLive.Components.WallStats

  # No two numbers are the same, so a count shown under another's label fails.
  @fleet %{working: 7, waiting: 2, idle: 3, silent: 4, failed_hook: 5, stuck: 0}
  @today %{created_today: 11, claimed_today: 9, completed_today: 8, approved_today: 6}

  defp cards(assigns \\ []) do
    (&WallStats.wall_stats/1)
    |> render_component(
      Keyword.merge([fleet_health: @fleet, between_tasks_count: 1, stats: @today], assigns)
    )
    |> LazyHTML.from_fragment()
  end

  # Every count of a card, in order: {marker, label, number, caption or nil}.
  defp stats(html, card) do
    for stat <- LazyHTML.query(html, "[data-wall-#{card}] > dl > [data-wall-stat]") do
      {attr(stat, "data-wall-stat"), text(stat, "dt"), text(stat, "[data-wall-stat-value]"),
       text(stat, "[data-wall-stat-caption]")}
    end
  end

  defp attr(node, name), do: node |> LazyHTML.attribute(name) |> List.first()

  defp text(node, selector) do
    case node |> LazyHTML.query(selector) |> Enum.to_list() do
      [] -> nil
      [found] -> found |> LazyHTML.text() |> String.trim()
    end
  end

  defp caption(html, marker),
    do: text(html, "[data-wall-stat=#{marker}] [data-wall-stat-caption]")

  describe "the fleet card" do
    test "wall_stats/1 renders the five fleet numbers with their captions" do
      assert stats(cards(), "fleet") == [
               {"working", "Working", "7", "of which 1 between tasks"},
               {"waiting", "Waiting", "2", "on review"},
               {"idle", "Idle", "3", "no task"},
               {"silent", "Silent", "4", "over 30 min"},
               {"failed_hook", "Failed hook", "5", "needs you"}
             ]
    end

    test "wall_stats/1 adds Stuck only above zero, as the roster does" do
      stuck = cards(fleet_health: %{@fleet | stuck: 1})

      assert stuck |> stats("fleet") |> List.last() == {"stuck", "Stuck", "1", nil}
      assert stuck |> stats("fleet") |> length() == 6
    end

    test "wall_stats/1 leaves out the between-tasks caption at zero" do
      assert caption(cards(between_tasks_count: 1), "working") == "of which 1 between tasks"

      none = cards(between_tasks_count: 0)

      assert caption(none, "working") == nil

      assert Enum.map(~w(waiting idle silent failed_hook), &caption(none, &1)) ==
               ["on review", "no task", "over 30 min", "needs you"]
    end

    test "wall_stats/1 takes the Silent minutes from the thresholds" do
      original = Application.get_env(:kanban, Agents, [])
      on_exit(fn -> Application.put_env(:kanban, Agents, original) end)

      Application.put_env(:kanban, Agents, Keyword.put(original, :silent_minutes, 45))

      assert caption(cards(), "silent") == "over 45 min"
    end
  end

  describe "the Today card" do
    test "wall_stats/1 renders the four Today numbers" do
      html = cards()

      assert stats(html, "today") == [
               {"created_today", "Created", "11", nil},
               {"claimed_today", "Claimed", "9", nil},
               {"completed_today", "Completed", "8", nil},
               {"approved_today", "Approved", "6", nil}
             ]

      # The caption under the numbers also names the card.
      assert html |> LazyHTML.query("[data-wall-today]") |> attr("aria-labelledby") ==
               "wall-today-label"

      assert text(html, "[data-wall-today] > #wall-today-label") == "Today"
    end
  end

  test "the stat cards render in all seven locales" do
    for {locale, fleet_name, fleet, today_name, today} <- [
          {"en", "Fleet",
           [
             {"Working", "of which 1 between tasks"},
             {"Waiting", "on review"},
             {"Idle", "no task"},
             {"Silent", "over 30 min"},
             {"Failed hook", "needs you"}
           ], "Today", ~w(Created Claimed Completed Approved)},
          {"de", "Agentenflotte",
           [
             {"Aktiv", "davon 1 zwischen Aufgaben"},
             {"Wartend", "in Prüfung"},
             {"Untätig", "keine Aufgabe"},
             {"Stumm", "über 30 Min."},
             {"Fehlgeschlagener Hook", "braucht Sie"}
           ], "Heute", ~w(Erstellt Übernommen Abgeschlossen Genehmigt)},
          {"es", "Flota de agentes",
           [
             {"Trabajando", "de los cuales 1 entre tareas"},
             {"Esperando", "en revisión"},
             {"Inactivo", "sin tarea"},
             {"En silencio", "más de 30 min"},
             {"Hook fallido", "te necesita"}
           ], "Hoy", ~w(Creadas Reclamadas Completadas Aprobadas)},
          {"fr", "Flotte d’agents",
           [
             {"Au travail", "dont 1 entre deux tâches"},
             {"En attente", "en relecture"},
             {"Inactif", "aucune tâche"},
             {"Silencieux", "plus de 30 min"},
             {"Hook en échec", "a besoin de vous"}
           ], "Aujourd'hui", ~w(Créées Réservées Terminées Approuvées)},
          {"ja", "エージェントの状況",
           [
             {"作業中", "うち1件はタスク間"},
             {"待機中", "レビュー中"},
             {"アイドル", "タスクなし"},
             {"応答なし", "30分超"},
             {"フック失敗", "要対応"}
           ], "今日", ~w(作成 クレーム 完了 承認)},
          {"pt", "Frota de agentes",
           [
             {"A trabalhar", "dos quais 1 entre tarefas"},
             {"Em espera", "em revisão"},
             {"Ocioso", "sem tarefa"},
             {"Silencioso", "mais de 30 min"},
             {"Hook com falha", "precisa de você"}
           ], "Hoje", ~w(Criadas Reservadas Concluídas Aprovadas)},
          {"zh", "代理概况",
           [
             {"工作中", "其中 1 个在任务间隙"},
             {"等待中", "审核中"},
             {"空闲", "无任务"},
             {"无信号", "超过 30 分钟"},
             {"钩子失败", "需要处理"}
           ], "今天", ~w(创建 认领 完成 批准)}
        ] do
      html = Gettext.with_locale(KanbanWeb.Gettext, locale, fn -> cards() end)
      words = for {_marker, label, _number, caption} <- stats(html, "fleet"), do: {label, caption}
      labels = for {_marker, label, _number, _caption} <- stats(html, "today"), do: label

      assert {locale, words} == {locale, fleet}
      assert {locale, labels} == {locale, today}
      assert html |> LazyHTML.query("[data-wall-fleet]") |> attr("aria-label") == fleet_name
      assert text(html, "#wall-today-label") == today_name
    end
  end

  test "the cards stack when there is no room, and a long word never widens a phone's page" do
    html = cards()

    for selector <- ["[data-wall-stats]", "[data-wall-fleet] > dl"] do
      assert html |> LazyHTML.query(selector) |> attr("style") =~ "flex-wrap: wrap;"
    end

    classes = html |> LazyHTML.query("[data-wall-today] > dl") |> attr("class") |> String.split()
    assert "grid-cols-2" in classes

    refute html |> LazyHTML.to_html() =~ "nowrap"
  end
end
