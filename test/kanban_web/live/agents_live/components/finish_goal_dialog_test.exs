defmodule KanbanWeb.AgentsLive.Components.FinishGoalDialogTest do
  @moduledoc "Contract tests for the dialog that confirms Mark as finished (W3370)."
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.AgentsLive.Components.FinishGoalDialog

  @locales ~w(de en es fr ja pt zh)

  defp render(attrs \\ %{}) do
    goal = Map.merge(%{id: 41, identifier: "G41", title: "Ship the wall", opening: 1}, attrs)

    (&FinishGoalDialog.finish_goal_dialog/1)
    |> render_component(goal: goal)
    |> LazyHTML.from_fragment()
  end

  defp text(html, selector) do
    html |> LazyHTML.query(selector) |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp click(html, selector),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute("phx-click")

  test "it names the goal and says that nothing is pushed" do
    html = render()

    assert text(html, "[data-finish-goal-dialog] h2") == "Mark as finished"
    assert text(html, "[data-finish-goal-title]") == "Ship the wall"

    assert text(html, "[data-finish-goal-note]") ==
             "Stride will not push anything itself. Check that the goal's work is pushed first."
  end

  test "confirm keeps the focus on the page and sends the goal's id" do
    html = render()

    assert [confirm] = click(html, "[data-finish-goal-confirm]")
    ops = Jason.decode!(confirm)
    assert ["push", %{"event" => "finish_goal", "value" => %{"id" => 41}}] = List.last(ops)
    assert confirm =~ "#wall-side"
    assert click(html, "[data-finish-goal-cancel]") == ["cancel_finish_goal"]
  end

  test "the title is escaped" do
    evil = "<img src=x onerror=alert(1)>"
    html = render(%{title: evil})

    assert html |> LazyHTML.query("img") |> Enum.empty?()
    assert text(html, "[data-finish-goal-title]") == evil
  end

  test "its text is translated in every locale" do
    texts =
      for locale <- @locales, into: %{} do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          html = render()

          {locale,
           for(part <- ["h2", "p:nth-of-type(2)", "p:nth-of-type(3)"], do: text(html, part))}
        end)
      end

    refute "" in texts["en"]

    for locale <- @locales -- ["en"],
        {translated, english} <- Enum.zip(texts[locale], texts["en"]) do
      refute translated in ["", english], "#{locale} leaves #{inspect(english)} in English"
    end
  end
end
