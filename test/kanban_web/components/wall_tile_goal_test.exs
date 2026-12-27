defmodule KanbanWeb.WallTileGoalTest do
  @moduledoc """
  Contract tests for the tile `KanbanWeb.WallTile` renders for a goal whose
  after-goal step failed (W3369).
  """
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.LocalTime
  alias KanbanWeb.WallTile

  @locales ~w(de en es fr ja pt zh)
  @attempts "[data-wall-goal-attempts]"
  @finisher "[data-wall-goal-finisher]"

  defp tile(attrs) do
    {command, attrs} = Map.pop(attrs, :command, "git push origin main")

    Map.merge(
      %{
        kind: :goal,
        group: :needs_you,
        need: :failure,
        id: 41,
        name: nil,
        owner_key: nil,
        identifier: "G41",
        title: "Ship the wall",
        board_id: 5,
        attempts: 3,
        last_attempt_at: ~U[2026-12-01 18:56:00Z],
        agent: "Claude Opus",
        owner_name: "Dana",
        person: nil,
        finished_last_task: true,
        last_hook_outcome: %{
          hook: "after_goal",
          state: "failed",
          attempt: 3,
          failed_command: command
        }
      },
      attrs
    )
  end

  defp render(attrs \\ %{}, opts \\ []),
    do: attrs |> markup(opts) |> LazyHTML.from_fragment()

  defp markup(attrs, opts \\ []),
    do: render_component(&WallTile.tile/1, Keyword.merge([tile: tile(attrs)], opts))

  defp text(html, selector),
    do: html |> LazyHTML.query(selector) |> LazyHTML.text() |> squish()

  defp squish(text), do: text |> String.split() |> Enum.join(" ")
  defp count(html, selector), do: html |> LazyHTML.query(selector) |> Enum.count()

  defp attribute(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  test "the tile names the goal, its finisher, the failed step, the attempts and the last one" do
    html = render()

    assert text(html, "[data-wall-tile-name]") == "Goal G41"
    assert text(html, "[data-wall-tile-title]") == "Ship the wall"
    assert attribute(html, "[data-wall-tile-title]", "title") == ["Ship the wall"]
    assert text(html, @finisher) == "Last task finished by Claude Opus · Operator Dana"
    assert text(html, "[data-wall-goal-state]") == "Failed"
    assert text(html, "[data-agent-hook-outcome-label]") == "after_goal #3 failed:"
    assert text(html, "[data-agent-hook-command]") == "git push origin main"
    assert text(html, @attempts) == "3 attempts last attempt Dec 1, 6:56 PM"
  end

  test "Open goal is a link to the goal's page that names the goal" do
    html = render()

    assert attribute(html, "a", "href") == ["/boards/5/goals/41"]
    assert attribute(html, "a", "data-wall-action") == ["goal"]
    assert text(html, "a") == "Open goal G41"
  end

  test "the tile opens no panel and is never marked" do
    html = render(%{}, selected?: true)

    assert count(html, "[data-wall-opener], button, [phx-click]") == 0
    assert attribute(html, "[data-wall-tile]", "data-selected") == ["false"]
    refute markup(%{}, selected?: true) =~ "--stride-violet"
  end

  test "a viewer who may change the board can mark the goal as finished" do
    html = render(%{}, finishable?: true)

    assert text(html, "button") == "Mark as finished G41"
    assert attribute(html, "button", "id") == ["wall-goal-41-finish"]
    assert attribute(html, "button", "type") == ["button"]
    assert [click] = attribute(html, "button", "phx-click")
    # The opener takes the focus back when the dialog closes.
    assert [["push_focus", _], ["push", push]] = Jason.decode!(click)
    assert push == %{"event" => "open_finish_goal", "value" => %{"id" => 41}}
    assert text(html, "a") == "Open goal G41"
  end

  test "a failed goal without a command shows no command line" do
    html = render(%{command: nil})

    assert count(html, "[data-agent-hook-command]") == 0
    assert text(html, "[data-agent-hook-outcome]") == "after_goal #3 failed"
  end

  test "a goal finished by a person names the person, and one by nobody known has no line" do
    person = render(%{agent: nil, owner_name: nil, person: "Robin"})
    assert text(person, @finisher) == "Last task finished by Robin"
    assert count(person, "[data-agent-owner]") == 0

    assert count(render(%{agent: nil, owner_name: nil}), @finisher) == 0
  end

  test "an agent that did not finish the last task is named for the last attempt" do
    html = render(%{finished_last_task: false})
    assert text(html, @finisher) == "Last attempt by Claude Opus · Operator Dana"
  end

  test "one attempt is singular, and an attempt without a time shows none" do
    assert text(render(%{attempts: 1, last_attempt_at: nil}), @attempts) == "1 attempt"
  end

  test "the title, the names and the command are escaped" do
    evil = "<img src=x onerror=alert(1)>"
    markup = markup(%{title: evil, agent: evil, owner_name: evil, command: evil})
    html = LazyHTML.from_fragment(markup)

    refute markup =~ "<img"
    assert count(html, "img") == 0
    assert text(html, "[data-wall-tile-title]") == evil
    assert text(html, "[data-agent-hook-command]") == evil
  end

  test "the last attempt is in the viewer's time zone" do
    LocalTime.put_timezone("America/New_York")
    assert text(render(), "[data-wall-goal-last-attempt]") == "last attempt Dec 1, 1:56 PM"
  end

  test "dom_id/1 names the goal" do
    assert %{} |> tile() |> WallTile.dom_id() == "wall-goal-41"
    assert attribute(render(), "[data-wall-tile]", "id") == ["wall-goal-41"]
  end

  test "the tile's own text is translated in every locale" do
    parts =
      for locale <- @locales, into: %{} do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          html = render(%{}, finishable?: true)

          {locale,
           %{
             finisher: text(html, @finisher),
             attempt_by: text(render(%{finished_last_task: false}), @finisher),
             attempts: text(html, "#{@attempts} > span:first-child"),
             last: text(html, "[data-wall-goal-last-attempt]"),
             action: text(html, "a"),
             finish: text(html, "button")
           }}
        end)
      end

    english = %{
      finisher: "Last task finished by",
      attempt_by: "Last attempt by",
      attempts: "attempts",
      last: "last attempt",
      action: "Open goal",
      finish: "Mark as finished"
    }

    # The words, not the whole text: the time in it differs by locale anyway.
    for {key, words} <- english do
      assert parts["en"][key] =~ words

      for locale <- @locales -- ["en"],
          do: refute(parts[locale][key] =~ words, "#{locale} leaves #{key} in English")
    end

    for locale <- @locales do
      assert parts[locale].finisher =~ "Claude Opus"
      assert parts[locale].attempts =~ "3"
    end
  end
end
