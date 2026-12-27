defmodule KanbanWeb.API.AgentAttributionTest do
  use ExUnit.Case, async: true

  alias Kanban.ApiTokens.ApiToken
  alias KanbanWeb.API.AgentAttribution

  defp token(attrs \\ %{}),
    do: struct(ApiToken, Map.merge(%{agent_model: nil, last_agent_name: nil}, attrs))

  describe "resolve/2 (D137 order)" do
    test "the token's agent_model wins, prefixed ai_agent:" do
      api_token = token(%{agent_model: "claude-x", last_agent_name: "Remembered"})
      assert AgentAttribution.resolve(api_token, "Param") == "ai_agent:claude-x"
    end

    test "then a usable agent_name" do
      api_token = token(%{last_agent_name: "Remembered"})
      assert AgentAttribution.resolve(api_token, "Param") == "Param"
    end

    test "then the token's usable last_agent_name" do
      api_token = token(%{last_agent_name: "Remembered"})

      for unusable <- [nil, "", "   ", "Unknown", 42] do
        assert AgentAttribution.resolve(api_token, unusable) == "Remembered",
               "agent_name #{inspect(unusable)} should fall through"
      end
    end

    test "otherwise nil" do
      assert AgentAttribution.resolve(token(), nil) == nil
      api_token = token(%{last_agent_name: "Unknown"})
      assert AgentAttribution.resolve(api_token, "") == nil
    end
  end

  describe "reporting_agent/2 (an after_goal report, D551)" do
    test "the token's agent_model wins, prefixed ai_agent:" do
      api_token = token(%{agent_model: "claude-x"})
      assert AgentAttribution.reporting_agent(api_token, "Param") == "ai_agent:claude-x"
      assert AgentAttribution.reporting_agent(api_token, nil) == "ai_agent:claude-x"
    end

    test "then the request's agent_name, sanitised" do
      assert AgentAttribution.reporting_agent(token(), "Bad\nName") == "BadName"
    end

    test "nil without a usable name, never the remembered last_agent_name" do
      api_token = token(%{last_agent_name: "Remembered"})
      unusable = [nil, "", "   ", "Unknown", 42, %{"a" => 1}, "nul\0"]

      assert Enum.reject(unusable, &(AgentAttribution.reporting_agent(api_token, &1) == nil)) ==
               []
    end
  end

  describe "work_agent/2 (claim and completion, W3168)" do
    test "the token's agent_model wins, prefixed ai_agent:" do
      api_token = token(%{agent_model: "claude-x", last_agent_name: "Remembered"})
      assert AgentAttribution.work_agent(api_token, "Param") == "ai_agent:claude-x"
    end

    test "then the request's agent_name" do
      assert AgentAttribution.work_agent(token(), "Param") == "Param"
    end

    test "otherwise Unknown, never the remembered last_agent_name" do
      api_token = token(%{last_agent_name: "Remembered"})
      assert AgentAttribution.work_agent(api_token, nil) == "Unknown"
    end

    test "the result is sanitised, whichever source it came from" do
      long = String.duplicate("m", 300)
      expected = String.slice("ai_agent:" <> long, 0, 255)

      assert %{agent_model: long} |> token() |> AgentAttribution.work_agent(nil) == expected

      assert AgentAttribution.work_agent(token(), "Bad\u0000\nName") == "BadName"
    end
  end
end
