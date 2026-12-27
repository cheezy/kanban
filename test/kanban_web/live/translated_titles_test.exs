defmodule KanbanWeb.TranslatedTitlesTest do
  @moduledoc """
  The browser titles of the board's dialogs, the archive and the metrics pages follow
  the person's language (D558).
  """
  use KanbanWeb.ConnCase

  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures
  import Phoenix.LiveViewTest

  @locales ~w(en de es fr ja pt zh)

  # Each title in the order of @locales.
  @dialogs %{
    new_column:
      {"New column", "Neue Spalte", "Nueva columna", "Nouvelle colonne", "新しい列", "Nova coluna",
       "新建列"},
    edit_column:
      {"Edit Column", "Spalte bearbeiten", "Editar columna", "Modifier la colonne", "列を編集",
       "Editar coluna", "编辑列"},
    edit_task:
      {"Edit Task", "Aufgabe bearbeiten", "Editar tarea", "Modifier la tâche", "タスクを編集",
       "Editar tarefa", "编辑任务"},
    members:
      {"Manage Members", "Mitglieder verwalten", "Gestionar miembros", "Gérer les membres",
       "メンバーを管理", "Gerenciar membros", "管理成员"},
    settings:
      {"Board Settings", "Board-Einstellungen", "Configuración del tablero",
       "Paramètres du tableau", "ボード設定", "Configurações do quadro", "看板设置"}
  }

  @archive %{
    archive:
      {"Stride · Archive", "Stride · Archiv", "Stride · Archivo", "Stride · Archives",
       "Stride · アーカイブ", "Stride · Arquivo", "Stride · 归档"}
  }

  @metrics %{
    dashboard:
      {"Metrics Dashboard", "Metriken-Dashboard", "Panel de métricas",
       "Tableau de bord des métriques", "メトリクスダッシュボード", "Painel de métricas", "指标仪表盘"},
    throughput:
      {"Throughput Metrics", "Durchsatz-Metriken", "Métricas de rendimiento",
       "Métriques du débit", "スループットメトリクス", "Métricas de produtividade", "吞吐量指标"},
    cycle_time:
      {"Cycle Time Metrics", "Zykluszeit-Metriken", "Métricas de tiempo de ciclo",
       "Métriques du temps de cycle", "サイクルタイムメトリクス", "Métricas de tempo de ciclo", "周期时间指标"},
    lead_time:
      {"Lead Time Metrics", "Durchlaufzeit-Metriken", "Métricas de tiempo de entrega",
       "Métriques du délai", "リードタイムメトリクス", "Métricas de tempo de entrega", "前置时间指标"},
    wait_time:
      {"Wait Time Metrics", "Wartezeit-Metriken", "Métricas de tiempo de espera",
       "Métriques du temps d'attente", "待ち時間メトリクス", "Métricas de tempo de espera", "等待时间指标"},
    workspace:
      {"Stride · Metrics", "Stride · Kennzahlen", "Stride · Métricas", "Stride · Mesures",
       "Stride · メトリクス", "Stride · Métricas", "Stride · 指标"}
  }

  setup [:register_and_log_in_user]

  setup %{user: user} do
    board = board_fixture(user)
    column = column_fixture(board)
    task = task_fixture(column)

    %{
      board: board,
      paths: %{
        new_column: ~p"/boards/#{board}/columns/new",
        edit_column: ~p"/boards/#{board}/columns/#{column}/edit",
        new_task: ~p"/boards/#{board}/columns/#{column}/tasks/new",
        edit_task: ~p"/boards/#{board}/tasks/#{task}/edit",
        members: ~p"/boards/#{board}/members",
        settings: ~p"/boards/#{board}/settings",
        archive: ~p"/boards/#{board}/archive",
        dashboard: ~p"/boards/#{board}/metrics",
        throughput: ~p"/boards/#{board}/metrics/throughput",
        cycle_time: ~p"/boards/#{board}/metrics/cycle-time",
        lead_time: ~p"/boards/#{board}/metrics/lead-time",
        wait_time: ~p"/boards/#{board}/metrics/wait-time",
        workspace: ~p"/metrics"
      }
    }
  end

  test "each board dialog's title is translated in every web locale", ctx do
    assert KanbanWeb.Gettext |> Gettext.known_locales() |> Enum.sort() == Enum.sort(@locales)
    assert_translated(ctx, @dialogs)
  end

  test "the task form's heading is translated in every web locale",
       %{conn: conn, paths: paths} do
    headings = %{
      new_task:
        {"New Task", "Neue Aufgabe", "Nueva tarea", "Nouvelle tâche", "新しいタスク", "Nova tarefa",
         "新任务"},
      edit_task: @dialogs.edit_task
    }

    for {page, by_locale} <- headings,
        {locale, heading} <- Enum.zip(@locales, Tuple.to_list(by_locale)) do
      {:ok, view, _html} = conn |> in_locale(locale) |> live(paths[page])
      assert has_element?(view, "h1", heading), "#{heading} in #{locale}"
    end
  end

  test "the archive page's title is translated in every web locale", ctx do
    assert_translated(ctx, @archive)
  end

  test "each metrics page's title is translated in every web locale", ctx do
    assert_translated(ctx, @metrics)
  end

  test "the English titles stay as they are", %{conn: conn, paths: paths} do
    for titles <- [@dialogs, @archive, @metrics], {page, by_locale} <- titles do
      assert titles(conn, paths[page]) == both(elem(by_locale, 0)), "#{page}"
    end
  end

  test "a second view in another locale keeps its own metrics title",
       %{conn: conn, paths: paths} do
    {:ok, english, _html} = live(conn, paths.cycle_time)
    {:ok, german, _html} = conn |> in_locale("de") |> live(paths.cycle_time)

    {:ok, english_again, _html} = live(conn, paths.cycle_time)

    assert page_title(english) == tab("Cycle Time Metrics")
    assert page_title(german) =~ "Zykluszeit-Metriken · "
    assert page_title(english_again) == tab("Cycle Time Metrics")
  end

  defp assert_translated(%{conn: conn, paths: paths}, titles) do
    for {page, by_locale} <- titles,
        {locale, title} <- Enum.zip(@locales, Tuple.to_list(by_locale)) do
      conn |> in_locale(locale) |> titles(paths[page]) |> assert_title(title, locale)
    end
  end

  # The words after the title are translated too.
  defp assert_title({first, connected}, title, locale) do
    assert String.starts_with?(first, title <> " · "), "#{title} in #{locale}: #{first}"
    assert connected == first
  end

  defp in_locale(conn, locale), do: Plug.Test.init_test_session(conn, %{"locale" => locale})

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
end
