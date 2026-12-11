defmodule KanbanWeb.API.Agent.EndpointDocsTest do
  @moduledoc """
  Unit tests for the onboarding endpoint catalogue extracted from
  `KanbanWeb.API.AgentJSON` (W2215).
  """
  use ExUnit.Case, async: true

  alias KanbanWeb.API.Agent.EndpointDocs
  alias KanbanWeb.API.AgentJSON

  @repo_prefix "https://raw.githubusercontent.com/cheezy/kanban/refs/heads/main/"
  @docs_prefix @repo_prefix <> "docs/api/"

  # The two routes the router serves through its public pipeline, with no token.
  @public_routes [{"GET", "/api/agent/onboarding"}, {"GET", "/api/openapi.json"}]

  # Every route under /api as {"VERB", "/api/path"}, read from the router so a
  # new route is checked without anyone listing it here (the same reading as
  # api_docs_coverage_test.exs).
  # EndpointDocs is the agent onboarding catalogue. The /api/me person API
  # (W2747) takes a device token, never an agent's, so agents are not told
  # about it, just as they are not told about /oauth.
  defp api_routes do
    for %{path: "/api" <> _ = path, verb: verb} <- KanbanWeb.Router.__routes__(),
        not person_api?(path),
        uniq: true do
      {verb |> Atom.to_string() |> String.upcase(), path}
    end
  end

  defp person_api?("/api/me"), do: true
  defp person_api?("/api/me/" <> _), do: true
  defp person_api?(_path), do: false

  defp documented_routes do
    for {_group, entries} <- EndpointDocs.endpoints(), entry <- entries do
      {entry.method, entry.path}
    end
  end

  defp entry(method, path) do
    EndpointDocs.endpoints()
    |> Map.values()
    |> List.flatten()
    |> Enum.find(&(&1.method == method and &1.path == path))
  end

  describe "endpoints/0" do
    test "has exactly the discovery, management and creation groups" do
      assert EndpointDocs.endpoints() |> Map.keys() |> Enum.sort() ==
               [:creation, :discovery, :management]
    end

    test "every entry has a method, an /api path, auth and a docs page that exists" do
      for {_group, entries} <- EndpointDocs.endpoints(), entry <- entries do
        assert entry.method in ~w(GET POST PATCH PUT DELETE)
        assert String.starts_with?(entry.path, "/api/")
        assert entry.auth_required == {entry.method, entry.path} not in @public_routes
        assert String.starts_with?(entry.documentation_url, @repo_prefix <> "docs/")

        page = String.replace_prefix(entry.documentation_url, @repo_prefix, "")
        assert File.exists?(page), "#{entry.method} #{entry.path} links a missing page: #{page}"
      end
    end

    test "every api route is documented" do
      routes = api_routes()
      documented = documented_routes()

      # Guards against passing on an empty or partial route list.
      assert length(routes) > 20
      assert {"PATCH", "/api/tasks/:id"} in routes
      assert {"PUT", "/api/tasks/:id"} in routes

      missing = Enum.reject(routes, &(&1 in documented))
      assert missing == [], "EndpointDocs omits these router routes: #{inspect(missing)}"

      stale = Enum.reject(documented, &(&1 in routes))
      assert stale == [], "EndpointDocs lists routes the router does not have: #{inspect(stale)}"

      assert documented == Enum.uniq(documented), "EndpointDocs lists a route twice"
    end

    test "complete and mark_reviewed list their real required parameters" do
      complete = entry("PATCH", "/api/tasks/:id/complete")

      assert complete.required_parameters == EndpointDocs.complete_required_parameters()

      for param <- ~w(after_doing_result before_review_result completion_summary
                      actual_complexity actual_files_changed time_spent_minutes
                      explorer_result reviewer_result) do
        assert param in complete.required_parameters, "complete omits #{param}"
        assert complete.description =~ param, "complete's description omits #{param}"
      end

      mark_reviewed = entry("PATCH", "/api/tasks/:id/mark_reviewed")

      assert mark_reviewed.required_parameters == ["after_review_result"]
      assert mark_reviewed.required_parameters == EndpointDocs.mark_reviewed_required_parameters()
      assert mark_reviewed.description =~ "after_review_result"
    end

    test "lists GET /api/boards under discovery (W2220)" do
      boards = Enum.filter(EndpointDocs.endpoints().discovery, &(&1.path == "/api/boards"))

      assert [%{method: "GET", documentation_url: url, description: description}] = boards
      assert url == @docs_prefix <> "get_boards.md"
      assert description =~ "workspace token"
    end

    test "lists the comment endpoints, each once" do
      paths =
        for {_group, entries} <- EndpointDocs.endpoints(),
            entry <- entries,
            entry.path == "/api/tasks/:id/comments",
            do: entry.method

      assert Enum.sort(paths) == ["GET", "POST"]
    end

    test "is what the onboarding payload publishes as api_reference.endpoints" do
      payload = AgentJSON.onboarding(%{base_url: "http://example.test"})

      assert payload.api_reference.endpoints == EndpointDocs.endpoints()
    end
  end

  describe "the claim entries and the Watching Your Agents guide" do
    defp management_entry(method, path) do
      Enum.find(EndpointDocs.endpoints().management, &(&1.method == method and &1.path == path))
    end

    test "the claim entry names claim_id, claimer attribution and subagent roll-up" do
      claim = management_entry("POST", "/api/tasks/claim")

      assert claim.description =~ "REQUIRES before_doing_result parameter"
      assert claim.description =~ "Returns claim_id"
      assert claim.description =~ "it grants nothing"
      assert claim.description =~ "The claiming agent, not the one that created the task"
      assert claim.description =~ ~s|a subagent named "Parent (sub)" counts under its parent|
    end

    test "the unclaim entry says the task leaves its claimer's current work" do
      unclaim = management_entry("POST", "/api/tasks/:id/unclaim")

      assert unclaim.description =~ "returns to Ready"
      assert unclaim.description =~ "leaves its claimer's current work"
    end

    test "the guide states the same claimer and roll-up rules" do
      {:ok, guide} = KanbanWeb.ResourcesLive.HowToData.get_how_to("watching-your-agents")
      content = Enum.map_join(guide.steps, "\n", & &1.content)

      assert content =~ "is the work of the agent that claimed it, not the one that wrote it"
      assert content =~ "its work is rolled up into its parent's card"
    end
  end
end
