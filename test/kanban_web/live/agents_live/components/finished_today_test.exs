defmodule KanbanWeb.AgentsLive.Components.FinishedTodayTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.AgentKey
  alias KanbanWeb.AgentsLive.Components.FinishedToday

  @locales ~w(de en es fr ja pt zh)
  @toggle "#wall-finished-today-toggle"

  # A row as `Kanban.Agents.FinishedToday` makes it.
  defp row(id, attrs \\ []) do
    Map.merge(
      %{
        id: id,
        identifier: "W#{id}",
        title: "Task #{id}",
        agent: {"Claude", "7"},
        person: nil,
        duration_ms: 192_000,
        ending: :no_review
      },
      Map.new(attrs)
    )
  end

  defp render(rows, open? \\ false) do
    (&FinishedToday.finished_today/1)
    |> render_component(rows: rows, open?: open?)
    |> LazyHTML.from_fragment()
  end

  defp all(html, selector), do: LazyHTML.query(html, selector)
  defp count(html, selector), do: html |> all(selector) |> Enum.count()
  defp text(html, selector), do: html |> all(selector) |> LazyHTML.text() |> squish()
  defp squish(text), do: text |> String.split() |> Enum.join(" ")
  defp attribute(html, selector, name), do: html |> all(selector) |> LazyHTML.attribute(name)

  defp ids(html), do: attribute(html, "[data-finished-task]", "data-finished-task")

  # 44px for a finger, and 24px, the smallest target WCAG 2.2 AA accepts, from md up.
  defp compact?(html, selector) do
    [class] = attribute(html, selector, "class")
    [style] = attribute(html, selector, "style")
    "min-h-11 md:min-h-6" == heights(class) and not (style =~ "height")
  end

  defp heights(class),
    do: class |> String.split() |> Enum.filter(&(&1 =~ "min-h-")) |> Enum.join(" ")

  test "Finished today: a row is compact from the md width up and 44px high below it" do
    assert [row(1)] |> render() |> compact?("[data-finished-replay]")
  end

  # Edge case: a row with no link.
  test "Finished today: a row completed by a person, with no link, has the same height as one with a link" do
    html = render([row(1, agent: nil)])
    assert compact?(html, "[data-finished-task] > span:first-child")
  end

  test "Finished today: the Show more button is compact from the md width up and 44px high below it" do
    html = 1..11 |> Enum.map(&row/1) |> render()
    assert compact?(html, @toggle)
  end

  # Edge case: a title of several lines.
  test "Finished today: a long title and several details still wrap inside the row" do
    long = "A long title " |> String.duplicate(30) |> String.trim()
    html = render([row(1, title: long, ending: :waiting)])

    row = "[data-finished-task]"

    assert text(html, row) =~ long
    assert html |> attribute(row, "style") |> hd() =~ "flex-wrap: wrap"
    assert html |> attribute(row, "style") |> hd() =~ "overflow-wrap: anywhere"
  end

  # Edge case: nothing completed today.
  test "With nothing completed today the card shows its empty text" do
    html = render([])

    assert text(html, "[data-finished-today-empty]") == "No task has been completed today."
    assert text(html, "h2#wall-finished-today-title") == "Finished today"
    assert count(html, "ul, button") == 0
    assert count(render([row(1)]), "[data-finished-today-empty]") == 0
  end

  test "a row says the task, who completed it, how long it took and how it ended" do
    html = render([row(1)])

    assert text(html, "[data-finished-replay]") == "W1 Task 1"
    assert text(html, "[data-finished-by]") == "Completed by Claude"
    assert text(html, "[data-finished-duration]") == "Time from claim to completion 3m 12s"
    assert text(html, "[data-finished-ending]") == "No review needed"
  end

  test "a row completed by an agent links to the replay of its task" do
    key = AgentKey.encode({"Claude", "7"})

    assert attribute(render([row(5)]), "[data-finished-task] a", "href") ==
             ["/agents/live/#{key}/tasks/5"]
  end

  # Edge case: completed by a person.
  test "A task completed by a person names the person and has no replay link" do
    person = %{id: 7, name: "Ada", email: "ada@example.com"}

    for {person, shown} <- [
          {person, "Ada"},
          {%{person | name: nil}, "ada@example.com"},
          {nil, "A person"}
        ] do
      html = render([row(1, agent: nil, person: person)])

      assert text(html, "[data-finished-by]") == "Completed by #{shown}"
      assert text(html, "[data-finished-task]") =~ "W1 Task 1"
      assert count(html, "a") == 0
    end
  end

  # Edge case: no claim time.
  test "A task with no claim time shows no duration" do
    assert count(render([row(1, duration_ms: nil)]), "[data-finished-duration]") == 0
  end

  test "Approved, No review needed and Waiting for review are each named correctly" do
    for {ending, shown} <- [
          approved: "Approved",
          no_review: "No review needed",
          waiting: "Waiting for review"
        ] do
      assert text(render([row(1, ending: ending)]), "[data-finished-ending]") == shown
    end

    assert count(render([row(1, ending: nil)]), "[data-finished-ending]") == 0
  end

  describe "the rest" do
    # Edge case: exactly 10 tasks.
    test "Ten tasks show 10 rows and no button" do
      html = 1..10 |> Enum.map(&row/1) |> render()

      assert length(ids(html)) == 10
      assert count(html, @toggle) == 0
    end

    # Edge case: 11 tasks.
    test "Eleven tasks show 10 rows and a button for the rest" do
      html = 1..11 |> Enum.map(&row/1) |> render()

      assert ids(html) == for(id <- 1..10, do: "W#{id}")
      assert text(html, @toggle) == "Show 1 more finished task"
      assert attribute(html, @toggle, "aria-expanded") == ["false"]
      assert attribute(html, @toggle, "aria-controls") == []
    end

    test "opens below the button, which keeps its place and its text" do
      rows = Enum.map(1..12, &row/1)
      html = render(rows, true)

      assert ids(html) == for(id <- 1..12, do: "W#{id}")
      assert text(html, @toggle) == "Show 2 more finished tasks"
      assert text(render(rows), @toggle) == "Show 2 more finished tasks"
      assert attribute(html, @toggle, "aria-expanded") == ["true"]
      assert attribute(html, @toggle, "aria-controls") == ["wall-finished-today-rest"]
      assert count(html, "#{@toggle} + #wall-finished-today-rest > [data-finished-task]") == 2
    end

    test "shows nothing more when it was left open and ten rows remain" do
      html = 1..10 |> Enum.map(&row/1) |> render(true)

      assert length(ids(html)) == 10
      assert count(html, "#{@toggle}, #wall-finished-today-rest") == 0
    end
  end

  test "text from a task, an agent or a person is escaped" do
    markup = "<img src=x>"

    for attrs <- [
          [title: markup],
          [agent: {markup, "7"}],
          [agent: nil, person: %{id: 7, name: markup, email: "a@example.com"}]
        ] do
      html = render([row(1, attrs)])
      assert count(html, "img") == 0
      assert text(html, "[data-finished-task]") =~ markup
    end
  end

  test "is no live region and puts no control inside another" do
    html = 1..11 |> Enum.map(&row/1) |> render(true)

    assert count(html, "[aria-live], [role=status], [role=alert], [role=log]") == 0
    assert count(html, "a a, a button, button a, button button") == 0
  end

  test "every text is translated in every locale" do
    rows =
      for(
        {ending, id} <- Enum.with_index([:approved, :no_review, :waiting]),
        do: row(id, ending: ending)
      ) ++ [row(9, agent: nil)] ++ Enum.map(10..17, &row/1)

    texts = fn locale ->
      Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
        html = render(rows)
        empty = render([])

        endings =
          for ending <- [:approved, :no_review, :waiting], do: "[data-finished-ending=#{ending}]"

        by_nobody = "[data-finished-task=W9]"

        shown =
          ["h2", @toggle, "#{by_nobody} [data-finished-by]"] ++
            ["#{by_nobody} [data-finished-duration]" | endings]

        [text(empty, "[data-finished-today-empty]") | Enum.map(shown, &text(html, &1))]
      end)
    end

    english = texts.("en")

    for locale <- @locales -- ["en"],
        translated = texts.(locale),
        {own, en} <- Enum.zip(translated, english) do
      assert own != "", "#{locale} has no text for #{inspect(en)}"
      assert own != en, "#{locale} does not translate #{inspect(en)}"
    end
  end
end
