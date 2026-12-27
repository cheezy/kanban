defmodule KanbanWeb.AgentsLive.Components.UpNextTest do
  @moduledoc "Every state of the Up next card (W3372), rendered without a page."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.AgentsLive.Components.UpNext

  @locales ~w(en de es fr ja pt zh)
  @boards [%{id: 1, user_access: :owner}, %{id: 2, user_access: :read_only}]

  # A row as `Kanban.Agents.UpNext` makes it.
  defp row(id, attrs \\ []) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        type: :work,
        priority: :high,
        board_id: 1,
        assigned_to: %{name: nil, email: nil}
      },
      Map.new(attrs)
    )
  end

  defp waiting(id, attrs \\ []),
    do: row(id, [reason: {:waiting_for, %{identifier: "W9", title: "First"}}] ++ attrs)

  defp render(card, opts \\ []) do
    base = %{ready: [], blocked: []}
    card = Map.merge(base, Map.new(card))

    counts = %{ready_count: length(card.ready), blocked_count: length(card.blocked)}
    assigns = Keyword.merge([up_next: Map.merge(counts, card), working: 1, boards: @boards], opts)

    (&UpNext.up_next/1) |> render_component(assigns) |> LazyHTML.from_fragment()
  end

  defp all(html, selector), do: LazyHTML.query(html, selector)
  defp count(html, selector), do: html |> all(selector) |> Enum.count()
  defp text(html, selector), do: html |> all(selector) |> LazyHTML.text() |> squish()
  defp squish(text), do: text |> String.split() |> Enum.join(" ")
  defp attribute(html, selector, name), do: html |> all(selector) |> LazyHTML.attribute(name)

  # 44px for a finger, and 24px, the smallest target WCAG 2.2 AA accepts, from md up.
  defp compact?(html, selector) do
    [class] = attribute(html, selector, "class")
    [style] = attribute(html, selector, "style")
    "min-h-11 md:min-h-6" == heights(class) and not (style =~ "height")
  end

  defp heights(class),
    do: class |> String.split() |> Enum.filter(&(&1 =~ "min-h-")) |> Enum.join(" ")

  test "Up next: a row is compact from the md width up and 44px high below it" do
    for card <- [[ready: [row(1)]], [blocked: [waiting(1)]]] do
      html = render(card)
      assert compact?(html, "[data-up-next-task] a")
    end
  end

  # Edge case: a lost board.
  test "Up next: a row whose board the viewer has lost has the same height as one with a link" do
    html = render([ready: [row(1)]], boards: [])
    assert compact?(html, "[data-up-next-task] > span:first-child")
  end

  # Edge case: a title of several lines.
  test "Up next: a long title and several details still wrap inside the row" do
    long = "A long title " |> String.duplicate(30) |> String.trim()
    html = render(blocked: [waiting(1, title: long, also: [:waiting_for_missing])])

    row = "[data-up-next-task]"

    assert text(html, row) =~ long
    assert html |> attribute(row, "style") |> hd() =~ "flex-wrap: wrap"
    assert html |> attribute(row, "style") |> hd() =~ "overflow-wrap: anywhere"
  end

  test "an empty Ready column says that nothing is ready to start" do
    html = render([], working: 0)

    assert text(html, "h2#wall-up-next-title") == "Up next"
    assert text(html, "[data-up-next-none]") == "Nothing is ready to start."
    assert count(html, "ul, a, [data-up-next-nobody]") == 0
  end

  # Edge case: everything in Ready is blocked.
  test "a card with only blocked tasks says that none can start" do
    html = render([blocked: [waiting(1), waiting(2)]], working: 0)

    assert text(html, "[data-up-next-none]") == "No task can start yet."
    assert text(html, "#wall-up-next-blocked") == "2 tasks in Ready cannot start yet"
    assert count(html, "[data-up-next-blocked] [data-up-next-task]") == 2
    assert count(html, "[data-up-next-ready], [data-up-next-nobody]") == 0
  end

  test "the card lists three and counts them all" do
    html =
      render(
        ready: Enum.map(1..3, &row/1),
        ready_count: 12,
        blocked: Enum.map(4..6, &waiting/1),
        blocked_count: 7
      )

    assert text(html, "#wall-up-next-ready") == "12 tasks are ready to start"
    assert text(html, "#wall-up-next-blocked") == "7 tasks in Ready cannot start yet"

    assert attribute(html, "[data-up-next-ready] li", "data-up-next-task") == ~w(W1 W2 W3)
    assert attribute(html, "[data-up-next-blocked] li", "data-up-next-task") == ~w(W4 W5 W6)
    assert count(html, "[data-up-next-none]") == 0
  end

  test "one task is counted in the singular" do
    html = render(ready: [row(1)], blocked: [waiting(2)])
    assert text(html, "#wall-up-next-ready") == "1 task is ready to start"
    assert text(html, "#wall-up-next-blocked") == "1 task in Ready cannot start yet"
  end

  test "ready tasks with no agent working say so, and only then" do
    assert text(render([ready: [row(1)]], working: 0), "[data-up-next-nobody]") ==
             "No agent is working."

    assert count(render([ready: [row(1)]], working: 1), "[data-up-next-nobody]") == 0
  end

  test "a row has the task and its priority in words" do
    html = render(ready: [row(1, priority: :critical)])

    assert text(html, "[data-up-next-task] a") == "W1 Task 1"
    assert text(html, "[data-up-next-priority]") == "Critical priority"
    assert count(html, "[data-up-next-reason], [data-up-next-assignee]") == 0
  end

  test "a task assigned to a person names them" do
    for {person, shown} <- [
          {%{name: "Ada", email: "ada@example.com"}, "Ada"},
          {%{name: nil, email: "ada@example.com"}, "ada@example.com"}
        ] do
      html = render(ready: [row(1, assigned_to: person)])
      assert text(html, "[data-up-next-assignee]") == "Assigned to #{shown}"
    end
  end

  test "each reason is said in words" do
    other = %{identifier: "W9", title: "First"}

    for {reason, shown} <- [
          {{:waiting_for, other}, "Waiting for W9 First"},
          {{:waiting_for_archived, other}, "Waiting for W9 First, which is archived"},
          {:waiting_for_missing, "Waiting for a task that is no longer on the board"},
          {:blocked, "Marked as blocked"},
          {:in_progress, "Marked as in progress"},
          {:completed, "Marked as completed"},
          {{:shares_files, other}, "Shares files with W9 First, which is in progress"}
        ] do
      html = render(blocked: [row(1, reason: reason)])
      assert text(html, "[data-up-next-reason]") == shown
    end
  end

  test "a task that waits for tasks in different states says each reason" do
    archived = {:waiting_for_archived, %{identifier: "W8", title: "Second"}}
    html = render(blocked: [waiting(1, also: [archived, :waiting_for_missing])])

    assert html |> all("[data-up-next-reason]") |> Enum.map(&squish(LazyHTML.text(&1))) ==
             [
               "Waiting for W9 First",
               "Waiting for W8 Second, which is archived",
               "Waiting for a task that is no longer on the board"
             ]
  end

  test "each task links to its page, or to the board for a viewer who may only read it" do
    html = render(ready: [row(1)], blocked: [waiting(2), waiting(3, board_id: 2)])

    assert attribute(html, "[data-up-next-task] a", "href") ==
             ["/boards/1/tasks/1/edit", "/boards/1/tasks/2/edit", "/boards/2?q=W3"]
  end

  test "a task of a board the viewer has just lost is no link" do
    html = render(ready: [row(1, board_id: 3)])
    assert text(html, "[data-up-next-task]") =~ "W1 Task 1"
    assert count(html, "a") == 0
  end

  test "titles and names are escaped" do
    bad = "<script>alert(1)</script>"

    html =
      render(
        ready: [row(1, title: bad, assigned_to: %{name: bad, email: nil})],
        blocked: [row(2, reason: {:waiting_for, %{identifier: "W9", title: bad}})]
      )

    assert count(html, "script") == 0
    assert text(html, "[data-up-next-reason]") == "Waiting for W9 #{bad}"
  end

  test "the card is a named region and announces nothing" do
    html = render(ready: [row(1)], blocked: [waiting(2)])

    assert attribute(html, "section", "aria-labelledby") == ["wall-up-next-title"]

    assert attribute(html, "ul", "aria-labelledby") ==
             ["wall-up-next-ready", "wall-up-next-blocked"]

    assert count(html, "[aria-live], [role=status], [role=alert]") == 0
  end

  # Edge case: every locale has the reason (D536).
  test "the new reason is translated in every web locale" do
    shown =
      for locale <- @locales, into: %{} do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          html = render(blocked: [row(1, reason: :in_progress), row(2, reason: :completed)])
          {locale, html |> all("[data-up-next-reason]") |> Enum.map(&squish(LazyHTML.text(&1)))}
        end)
      end

    assert shown == %{
             "en" => ["Marked as in progress", "Marked as completed"],
             "de" => ["Als in Bearbeitung markiert", "Als abgeschlossen markiert"],
             "es" => ["Marcada como en progreso", "Marcada como completada"],
             "fr" => ["Marquée comme en cours", "Marquée comme terminée"],
             "ja" => ["進行中に設定されています", "完了に設定されています"],
             "pt" => ["Marcada como em progresso", "Marcada como concluída"],
             "zh" => ["已标记为进行中", "已标记为已完成"]
           }
  end

  # Edge case: "Every Locale: the new text" (D546).
  test "the archived reason is translated in every web locale" do
    reason = {:waiting_for_archived, %{identifier: "W9", title: "First"}}

    shown =
      for locale <- @locales, into: %{} do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          {locale, text(render(blocked: [row(1, reason: reason)]), "[data-up-next-reason]")}
        end)
      end

    assert shown == %{
             "en" => "Waiting for W9 First, which is archived",
             "de" => "Wartet auf W9 First, das archiviert ist",
             "es" => "Esperando a W9 First, que está archivada",
             "fr" => "En attente de W9 First, qui est archivée",
             "ja" => "アーカイブ済みの W9 First の完了待ち",
             "pt" => "Aguardando W9 First, que está arquivada",
             "zh" => "等待已归档的 W9 First"
           }
  end

  test "every text is translated in every language" do
    card = [
      ready: [row(1, assigned_to: %{name: "Ada", email: nil})],
      blocked:
        for {reason, id} <-
              Enum.with_index(
                [
                  {:waiting_for, %{identifier: "W9", title: "X"}},
                  {:waiting_for_archived, %{identifier: "W9", title: "X"}},
                  :waiting_for_missing,
                  :blocked,
                  :in_progress,
                  :completed,
                  {:shares_files, %{identifier: "W9", title: "X"}}
                ],
                2
              ) do
          row(id, reason: reason)
        end
    ]

    selectors =
      ~w(h2 #wall-up-next-ready #wall-up-next-blocked [data-up-next-nobody] [data-up-next-assignee])

    shown =
      for locale <- @locales do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          html = render(card, working: 0)

          reasons =
            for node <- all(html, "[data-up-next-reason]"), do: squish(LazyHTML.text(node))

          none = [
            text(render([]), "[data-up-next-none]"),
            text(render(blocked: [waiting(1)]), "[data-up-next-none]")
          ]

          Enum.map(selectors, &text(html, &1)) ++ reasons ++ none
        end)
      end

    # Spanish and Portuguese may share a text, so each is held against the English.
    [english | translated] = shown
    assert Enum.uniq(english) == english

    for texts <- translated,
        {text, source} <- Enum.zip(texts, english),
        do: assert(text not in ["", source], inspect({text, source}))
  end
end
