defmodule Kanban.AgentActivity.SessionSignalTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.SessionSignal

  @key String.duplicate("a1", 32)

  defp invalid(params) do
    assert {:error, {:invalid_signal, errors}} = SessionSignal.validate(params)
    errors
  end

  describe "validate/1" do
    test "accepts a body with only session_key" do
      assert {:ok, signal} = SessionSignal.validate(%{"session_key" => @key})

      assert signal == %{
               session_key: @key,
               agent_name: nil,
               activity: nil,
               client_plugin: nil,
               client_version: nil
             }
    end

    test "accepts every optional field and maps client to its stored names" do
      params = %{
        "session_key" => @key,
        "agent_name" => "Claude",
        "activity" => "after_goal",
        "client" => %{"plugin" => "stride", "version" => "1.95.0"}
      }

      assert {:ok,
              %{
                agent_name: "Claude",
                activity: "after_goal",
                client_plugin: "stride",
                client_version: "1.95.0"
              }} = SessionSignal.validate(params)
    end

    test "accepts both activities" do
      for activity <- ["after_review", "after_goal"] do
        assert {:ok, %{activity: ^activity}} =
                 SessionSignal.validate(%{"session_key" => @key, "activity" => activity})
      end
    end

    test "ignores unknown keys such as claim_id and session_id" do
      params = %{"session_key" => @key, "claim_id" => 7, "session_id" => "raw-session"}

      assert {:ok, signal} = SessionSignal.validate(params)
      refute Map.has_key?(signal, :claim_id)
      refute Map.has_key?(signal, :session_id)
    end

    test "refuses a missing session_key" do
      assert invalid(%{}) == %{"session_key" => ["can't be blank"]}
    end

    test "refuses a session_key that is not 64 lowercase hex characters" do
      for key <- [
            String.upcase(@key),
            String.slice(@key, 0, 63),
            @key <> "a",
            String.duplicate("g", 64),
            "raw-session-id",
            @key <> "\n",
            42
          ] do
        assert invalid(%{"session_key" => key}) == %{
                 "session_key" => ["must be 64 lowercase hexadecimal characters"]
               }
      end
    end

    test "refuses an activity other than after_review or after_goal" do
      for activity <- ["after_doing", "", 1] do
        assert %{"activity" => [message]} =
                 invalid(%{"session_key" => @key, "activity" => activity})

        assert message == "must be one of: after_review, after_goal"
      end
    end

    test "refuses an agent_name over 255 characters, counted in code points" do
      assert {:ok, _} =
               SessionSignal.validate(%{
                 "session_key" => @key,
                 "agent_name" => String.duplicate("é", 255)
               })

      assert invalid(%{"session_key" => @key, "agent_name" => String.duplicate("a", 256)}) ==
               %{"agent_name" => ["must be a string of at most 255 characters"]}

      assert %{"agent_name" => _} = invalid(%{"session_key" => @key, "agent_name" => 5})
    end

    test "refuses a client that is not an object or has over-long fields" do
      assert invalid(%{"session_key" => @key, "client" => "stride"}) ==
               %{"client" => ["must be an object"]}

      long = String.duplicate("p", 41)

      assert invalid(%{"session_key" => @key, "client" => %{"plugin" => long, "version" => long}}) ==
               %{
                 "client.plugin" => ["must be a string of at most 40 characters"],
                 "client.version" => ["must be a string of at most 40 characters"]
               }
    end

    test "session_signal: a client name with a null character is a 422 naming the field" do
      for field <- ["plugin", "version"] do
        params = %{"session_key" => @key, "client" => %{field => "str\u0000ide"}}

        assert invalid(params) == %{
                 "client.#{field}" => ["contains characters that are not allowed"]
               }
      end
    end

    test "collects every field error in one pass and quotes no submitted value" do
      errors =
        invalid(%{
          "session_key" => "secret-raw-id",
          "activity" => "secret-activity",
          "agent_name" => String.duplicate("x", 300)
        })

      assert Map.keys(errors) |> Enum.sort() == ["activity", "agent_name", "session_key"]
      refute inspect(errors) =~ "secret"
    end

    test "refuses a JSON array body" do
      assert invalid(%{"_json" => [%{"session_key" => @key}]}) ==
               %{"body" => ["must be a JSON object"]}
    end
  end

  describe "the activities a signal can carry" do
    # The controller's telemetry tag has one clause per activity, so a new
    # activity must add a clause there before this list changes.
    test "are exactly after_review and after_goal" do
      assert Kanban.AgentActivity.AgentSession.activities() == ~w(after_review after_goal)
    end
  end
end
