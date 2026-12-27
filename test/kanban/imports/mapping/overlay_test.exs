defmodule Kanban.Imports.Mapping.OverlayTest do
  # Pure functions over hand-built items: no Repo.
  use ExUnit.Case, async: true

  import Kanban.ImportsFixtures

  alias Kanban.Imports.Mapping
  alias Kanban.Imports.Mapping.Defaults
  alias Kanban.Imports.Mapping.Overlay

  @qa %{id: "7", name: "QA Testing", category: :in_progress}

  defp items do
    [
      jira_item("PROJ-1", status: @qa, labels: ["api"]),
      jira_item("PROJ-2", source_type: "Bug", status: jira_status(:done), labels: ["Backend"])
    ]
  end

  defp stored(tables), do: struct!(Mapping, tables) |> Mapping.to_stored()

  defp build(tables), do: Overlay.build(items(), stored(tables))

  describe "build/2" do
    test "with nothing changed is the default mapping" do
      assert Overlay.build(items(), nil) == Defaults.from_items(items())
      assert build(%{}) == Defaults.from_items(items())
    end

    test "a changed value wins, and every other one keeps its default" do
      mapping =
        build(%{
          types: %{"Bug" => "work"},
          priorities: %{"Gone" => "low"},
          stories_as_goals: true
        })

      assert mapping.types == %{"Bug" => "work", "Story" => "work"}
      assert mapping.priorities == Defaults.from_items(items()).priorities
      assert mapping.stories_as_goals
    end

    test "a status's Stride status follows its column, and its Jira category stays" do
      for {column, status} <- [
            {"Backlog", "open"},
            {"Doing", "in_progress"},
            {"Review", "in_progress"},
            {"Done", "completed"}
          ] do
        assert %{"7" => entry} = build(%{statuses: %{"7" => %{"column" => column}}}).statuses

        assert entry == %{
                 "name" => "QA Testing",
                 "category" => "in_progress",
                 "column" => column,
                 "status" => status
               }
      end
    end

    test "a stored value that no issue has any more is ignored" do
      mapping =
        build(%{
          statuses: %{"99" => %{"column" => "Done"}},
          types: %{"Gone" => "goal"},
          labels: %{"gone" => %{"name" => "x", "color" => "red"}, "api" => %{"into" => "gone"}}
        })

      assert Map.keys(mapping.statuses) == ["5", "7"]
      refute Map.has_key?(mapping.types, "Gone")
      refute Map.has_key?(mapping.labels, "gone")
      assert mapping.labels["api"] == Defaults.from_items(items()).labels["api"]
    end

    test "the label a status brings comes and goes with its column" do
      assert Map.has_key?(build(%{}).labels, "jira-status: qa testing")
      refute Map.has_key?(build(%{}).labels, "jira-status: done")

      moved = build(%{statuses: %{"5" => %{"column" => "Review"}}}).labels
      assert Map.has_key?(moved, "jira-status: done")
    end

    test "a merged label has the name and color of the label it was merged into" do
      labels =
        build(%{
          labels: %{
            "backend" => %{"name" => "Server", "color" => "blue"},
            "api" => %{"into" => "backend"}
          }
        }).labels

      assert %{"name" => "Server", "color" => "blue"} = labels["backend"]
      refute Map.has_key?(labels["backend"], "into")

      assert %{"name" => "Server", "color" => "blue", "into" => "backend", "jira_name" => "api"} =
               labels["api"]
    end

    test "a merged label keeps the names it has in Jira and on its own" do
      changes = %{"name" => "Public API", "color" => "blue", "into" => "backend"}

      assert %{"name" => "Backend", "jira_name" => "api", "own_name" => "Public API"} =
               build(%{labels: %{"api" => changes}}).labels["api"]
    end

    test "a merge goes on through a label that no issue has any more" do
      through_gone = %{"api" => %{"into" => "gone"}, "gone" => %{"into" => "backend"}}
      assert %{"into" => "backend"} = build(%{labels: through_gone}).labels["api"]
    end

    test "merges that run in a circle end" do
      circle = %{"api" => %{"into" => "backend"}, "backend" => %{"into" => "api"}}
      assert build(%{labels: circle}).labels == Defaults.from_items(items()).labels
    end

    test "a stored mapping that cannot be read raises instead of importing the defaults" do
      assert_raise ArgumentError, fn -> Overlay.build(items(), %{"version" => 99}) end
    end
  end

  describe "defaults/2" do
    test "has the labels of the saved columns, and no other change" do
      stored =
        stored(%{
          statuses: %{"5" => %{"column" => "Review"}},
          types: %{"Bug" => "work"},
          labels: %{"api" => %{"name" => "API", "color" => "red"}}
        })

      defaults = Overlay.defaults(items(), stored)

      assert defaults.statuses["5"]["column"] == "Done"
      assert defaults.types["Bug"] == "defect"
      assert defaults.labels["api"]["name"] == "api"
      assert Map.has_key?(defaults.labels, "jira-status: done")
    end
  end
end
