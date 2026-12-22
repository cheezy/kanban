defmodule KanbanWeb.LiveAgentPanel.ActionsTest do
  use ExUnit.Case, async: true
  use Gettext, backend: KanbanWeb.Gettext

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias KanbanWeb.LiveAgentPanel.Actions

  @locales ~w(de es fr ja pt zh)
  @release "[data-live-panel-release]"

  defp card(task \\ []) do
    %{
      task:
        Map.merge(
          %{
            id: 2519,
            board_id: 55,
            identifier: "W2519",
            title: "Add the roster card",
            column: "Doing",
            status: :in_progress,
            claimed_at: ~U[2026-12-18 11:38:00Z]
          },
          Map.new(task)
        ),
      goal: %{id: 490, board_id: 56, identifier: "G490"}
    }
  end

  defp actions(card, owner_board_ids) do
    (&Actions.actions/1)
    |> render_component(card: card, owner_board_ids: owner_board_ids)
    |> LazyHTML.from_fragment()
  end

  defp dialog(release \\ []) do
    release =
      Map.merge(
        %{
          task_id: 2519,
          identifier: "W2519",
          title: "Add the roster card",
          agent_name: "Claude Code",
          opening: 3
        },
        Map.new(release)
      )

    (&Actions.release_dialog/1)
    |> render_component(release: release)
    |> LazyHTML.from_fragment()
  end

  defp texts(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp attribute(html, selector, name),
    do: html |> LazyHTML.query(selector) |> LazyHTML.attribute(name)

  describe "actions/1" do
    test "Actions renders Release task for an owner" do
      html = actions(card(), MapSet.new([55]))

      assert texts(html, "a, button") == ["Open task", "Open goal", "Release task"]
      assert attribute(html, @release, "id") == ["release-task-button-2519"]
      assert attribute(html, @release, "type") == ["button"]

      # Focus is pushed before the dialog opens, so closing it returns here.
      [click] = attribute(html, @release, "phx-click")
      assert [["push_focus", _], ["push", %{"event" => "open_release"}]] = Jason.decode!(click)
    end

    test "Actions hides Release task for a modify member" do
      # A modify member owns other boards, or none, but not the task's.
      for owned <- [nil, MapSet.new(), MapSet.new([56])] do
        assert texts(actions(card(), owned), "a, button") == ["Open task", "Open goal"]
      end
    end

    test "hides Release task for a task the server would refuse" do
      for task <- [[column: "Review"], [claimed_at: nil], [status: :blocked]] do
        assert texts(actions(card(task), MapSet.new([55])), "button") == []
      end
    end

    test "offers Release task in a Doing column however its name is cased" do
      html = actions(card(column: " doing "), MapSet.new([55]))

      assert texts(html, @release) == ["Release task"]
    end
  end

  describe "release_dialog/1" do
    test "Actions renders the confirmation with the task and agent" do
      html = dialog()

      assert attribute(html, "[role=dialog]", "aria-label") == ["Release task"]
      assert texts(html, "[data-release-title]") == ["Add the roster card"]
      assert texts(html, "[data-release-agent]") == ["Agent: Claude Code"]

      body = texts(html, "[data-release-dialog]") |> Enum.join()
      assert body =~ "W2519"

      assert body =~
               "The task goes back to Ready and the agent is told to stop on its next signal."

      # Cancel comes before the destructive button.
      assert texts(html, "[data-release-dialog] button") == ["Cancel", "Release task"]
      assert attribute(html, "[data-release-confirm]", "phx-value-id") == ["2519"]
      assert attribute(html, "[data-release-confirm]", "class") == ["btn btn-error"]
      assert attribute(html, "[data-delayed-modal]", "id") == ["release-task-2519-3"]
    end

    test "renders the title and the agent name as plain text" do
      html = dialog(title: "<img src=x onerror=alert(1)>", agent_name: "<b>bold</b>")

      assert texts(html, "[data-release-title]") == ["<img src=x onerror=alert(1)>"]
      assert texts(html, "[data-release-agent]") == ["Agent: <b>bold</b>"]
      assert html |> LazyHTML.query("img, b") |> Enum.empty?()
    end

    test "lets a long translation and a long name wrap" do
      html = dialog()

      [buttons] = attribute(html, "[data-release-dialog] > div", "class")
      assert "flex-wrap" in String.split(buttons)

      for selector <- ["p:has([data-release-title])", "[data-release-agent]"] do
        assert [style] = attribute(html, selector, "style")
        assert style =~ "overflow-wrap: anywhere"
      end
    end

    test "is translated in every locale" do
      # Not "Cancel", which "Cancelar" contains.
      english = [
        "Release task",
        "The task goes back to Ready and the agent is told to stop on its next signal."
      ]

      for locale <- @locales do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          body = dialog() |> texts("[data-release-dialog]") |> Enum.join()

          for message <- english, do: refute(body =~ message, "#{locale}: #{message}")
          assert body =~ gettext("Release task")
          assert body =~ gettext("Agent: %{name}", name: "Claude Code")
        end)
      end
    end
  end
end
