defmodule KanbanWeb.ImportLive.ScopeSelectionTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.ImportLive.ScopeSelection

  @chosen %{
    by: "projects",
    projects: [],
    epics: [],
    boards: [],
    filters: [],
    jql: "",
    closed_work: "recent",
    restricted: false
  }

  @boards [
    %{id: "7", name: "Team A", filter_id: "10002", open_count: 3},
    %{id: "8", name: "Team B", filter_id: "10003", open_count: 4}
  ]

  # The page's assigns, with nothing loaded unless given.
  defp assigns(chosen \\ %{}, loaded \\ %{}) do
    Map.merge(
      %{
        chosen: Map.merge(@chosen, chosen),
        saved: @chosen,
        projects: nil,
        epics: [],
        details_loading: false,
        lists: %{boards: %{items: loaded[:boards]}, filters: %{items: loaded[:filters]}}
      },
      Map.drop(loaded, [:boards, :filters])
    )
  end

  defp sent(assigns, scope), do: ScopeSelection.from_params(assigns, %{"scope" => scope})

  describe "from_stored/1" do
    test "keeps the ids of the stored boards and filters" do
      stored = %{
        @chosen
        | by: "boards",
          boards: [%{"id" => "7", "name" => "A", "filter_id" => "1"}],
          filters: [%{"id" => "9", "name" => "B"}]
      }

      assert ScopeSelection.from_stored(stored) == %{stored | boards: ["7"], filters: ["9"]}
    end
  end

  describe "from_params/2" do
    test "takes the way, the ticks, the query and the done work from the form" do
      page = assigns(%{}, %{boards: @boards})

      assert sent(page, %{
               "by" => "boards",
               "boards" => ["8", "7"],
               "boards_shown" => ["7", "8"],
               "jql" => "a = b",
               "closed_work" => "all"
             }) == %{@chosen | by: "boards", boards: ["7", "8"], jql: "a = b", closed_work: "all"}
    end

    test "a value the page does not offer, or none, leaves what was chosen" do
      page = assigns(%{by: "jql", jql: "a = b", closed_work: "none"})

      for scope <- [%{}, %{"by" => "sprint", "jql" => ["x"], "closed_work" => "some"}] do
        assert sent(page, scope) == page.chosen
      end

      assert ScopeSelection.from_params(page, %{}) == page.chosen
    end

    test "takes the restricted choice as ticked or not, and nothing else for it" do
      assert sent(assigns(), %{"restricted" => "true"}).restricted
      refute sent(assigns(%{restricted: true}), %{"restricted" => "false"}).restricted

      for chosen <- [true, false], scope <- [%{}, %{"restricted" => ["true"]}] do
        assert sent(assigns(%{restricted: chosen}), scope).restricted == chosen
      end
    end

    test "trims the query, so a space added to it is no change" do
      assert %{jql: "a = b\n OR c = d"} =
               sent(assigns(%{by: "jql"}), %{"jql" => "\n  a = b\n OR c = d "})
    end

    test "unticks only a checkbox the form showed" do
      page = assigns(%{by: "boards", boards: ["7", "8"]}, %{boards: @boards})

      assert %{boards: ["7"]} = sent(page, %{"boards" => ["7"], "boards_shown" => ["7", "8"]})
      assert %{boards: ["7", "8"]} = sent(page, %{"boards" => ["7"], "boards_shown" => ["7"]})
      assert %{boards: ["7", "8"]} = sent(page, %{"by" => "jql"})
    end

    test "drops an id Jira did not list, but keeps it until the list has loaded" do
      scope = %{"boards" => ["7", "99", ""], "filters" => ["99"]}

      assert %{boards: ["7"], filters: ["99"]} = sent(assigns(%{}, %{boards: @boards}), scope)
      assert %{boards: ["7", "99"]} = sent(assigns(), scope)
    end

    test "keeps epics only of the chosen projects" do
      page =
        assigns(%{projects: ["STRA", "STRB"], epics: ["STRA-1", "STRB-3"]}, %{
          projects: [%{key: "STRA"}, %{key: "STRB"}],
          epics: [%{key: "STRA-1"}, %{key: "STRB-3"}]
        })

      assert %{projects: ["STRB"], epics: ["STRB-3"]} =
               sent(page, %{"projects" => ["STRB"], "projects_shown" => ["STRA", "STRB"]})
    end
  end

  describe "keep_listed/3" do
    test "drops what Jira did not list, with the epics of a project it drops" do
      chosen = %{
        @chosen
        | projects: ["STRA", "STRB"],
          epics: ["STRA-1", "STRB-3"],
          boards: ["7", "70"],
          filters: ["9"]
      }

      assert ScopeSelection.keep_listed(chosen, :projects, [%{key: "STRB"}]) ==
               %{chosen | projects: ["STRB"], epics: ["STRB-3"]}

      assert ScopeSelection.keep_listed(chosen, :boards, @boards) == %{chosen | boards: ["7"]}
      assert ScopeSelection.keep_listed(chosen, :filters, []) == %{chosen | filters: []}
    end
  end

  describe "dropped/4" do
    test "names what Jira did not list, by its saved name when it has one" do
      chosen = %{@chosen | projects: ["STRA", "STRB"], boards: ["7", "70", "71"]}
      saved = %{@chosen | boards: [%{"id" => "70", "name" => "Gone", "filter_id" => "1"}]}

      assert ScopeSelection.dropped(chosen, :boards, @boards, saved) == ["Gone", "71"]
      assert ScopeSelection.dropped(chosen, :projects, [%{key: "STRA"}], saved) == ["STRB"]
      assert ScopeSelection.dropped(chosen, :filters, [], saved) == []
    end
  end

  describe "held/1" do
    test "holds the choice of each list that is not on the page, saved keys named as shown" do
      saved = %{@chosen | boards: [%{"id" => "8", "name" => "Team B", "filter_id" => "1"}]}
      page = assigns(%{projects: ["STRA"], epics: ["STRA-1"], boards: ["7"]})

      assert ScopeSelection.held(%{page | saved: saved}) == [
               {:projects, ["STRA"], ["STRA"]},
               {:boards, ["7"], ["7", "8"]},
               {:filters, [], []}
             ]
    end

    test "holds the epics while they load, and nothing the page shows itself" do
      loaded = %{projects: [%{key: "STRA"}], boards: @boards, filters: []}
      page = assigns(%{projects: ["STRA"], epics: ["STRA-1"], boards: ["7"]}, loaded)

      assert ScopeSelection.held(page) == []

      assert ScopeSelection.held(%{page | details_loading: true}) ==
               [{:epics, ["STRA-1"], ["STRA-1"]}]
    end

    test "sent by a form after a reconnect, it brings back the choice, not the saved one" do
      stored = [%{"id" => "8", "name" => "Team B", "filter_id" => "1"}]
      page = %{assigns(%{boards: ["7"]}) | saved: %{@chosen | boards: stored}}
      {:boards, chosen, shown} = page |> ScopeSelection.held() |> List.keyfind(:boards, 0)

      assert %{boards: ["7"]} =
               sent(assigns(%{boards: ["8"]}), %{"boards" => chosen, "boards_shown" => shown})
    end
  end

  describe "ready?/1 and any?/1" do
    test "a way is ready when its own list has loaded; JQL always is" do
      for {by, loaded} <- [
            {"projects", %{projects: []}},
            {"boards", %{boards: []}},
            {"filters", %{filters: []}}
          ] do
        refute %{by: by} |> assigns() |> ScopeSelection.ready?(), by
        assert %{by: by} |> assigns(loaded) |> ScopeSelection.ready?(), by
      end

      assert %{by: "jql"} |> assigns() |> ScopeSelection.ready?()
    end

    test "only the chosen way's own choice counts" do
      everything = %{projects: ["STRA"], boards: ["7"], filters: ["9"], jql: "a = b"}

      for {by, field, none} <- [
            {"projects", :projects, []},
            {"boards", :boards, []},
            {"filters", :filters, []},
            {"jql", :jql, " \n"}
          ] do
        chosen = @chosen |> Map.merge(everything) |> Map.put(:by, by)
        assert ScopeSelection.any?(chosen), by
        refute ScopeSelection.any?(%{chosen | field => none}), by
      end
    end
  end

  describe "attrs/1" do
    test "has the restricted opt-in only when it is chosen" do
      for by <- ~w(projects boards filters jql) do
        lists = %{boards: [], filters: []}
        on = %{by: by, restricted: true} |> assigns(lists) |> ScopeSelection.attrs()
        off = %{by: by} |> assigns(lists) |> ScopeSelection.attrs()

        assert on == Map.put(off, :restricted, true)
        refute Map.has_key?(off, :restricted)
      end
    end

    test "holds only the chosen way's choice, as the page listed it" do
      chosen = %{projects: ["STRA"], epics: ["STRA-1"], boards: ["8"], filters: ["9"], jql: "q"}
      filter = %{id: "9", name: "Bugs", open_count: 1}

      attrs = fn by ->
        chosen
        |> Map.put(:by, by)
        |> assigns(%{boards: @boards, filters: [filter]})
        |> ScopeSelection.attrs()
      end

      assert attrs.("projects") ==
               %{by: "projects", projects: ["STRA"], epics: ["STRA-1"], closed_work: "recent"}

      assert attrs.("boards") ==
               %{by: "boards", boards: [Enum.at(@boards, 1)], closed_work: "recent"}

      assert attrs.("filters") ==
               %{by: "filters", filters: [filter], closed_work: "recent"}

      assert attrs.("jql") ==
               %{by: "jql", jql: "q", closed_work: "recent"}
    end
  end
end
