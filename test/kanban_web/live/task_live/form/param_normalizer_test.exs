defmodule KanbanWeb.TaskLive.Form.ParamNormalizerTest do
  use ExUnit.Case, async: true

  alias Kanban.Tasks.Task
  alias KanbanWeb.TaskLive.Form.ParamNormalizer

  describe "preserve_stored_values/2" do
    test "keeps testing_strategy keys the form has no inputs for" do
      task = %Task{
        testing_strategy: %{
          "unit_tests" => ["old"],
          "edge_cases" => ["Board with zero tasks"],
          "coverage_target" => "100%"
        }
      }

      params = %{"testing_strategy" => %{"unit_tests" => ["new"], "manual_tests" => []}}

      assert %{"testing_strategy" => merged} =
               ParamNormalizer.preserve_stored_values(params, task)

      assert merged == %{
               "unit_tests" => ["new"],
               "edge_cases" => ["Board with zero tasks"],
               "coverage_target" => "100%"
             }
    end

    test "keeps integration_points keys the form has no inputs for" do
      task = %Task{integration_points: %{"telemetry_events" => ["a"], "notes" => "keep"}}
      params = %{"integration_points" => %{"telemetry_events" => ["b"]}}

      assert %{"integration_points" => %{"telemetry_events" => ["b"], "notes" => "keep"}} =
               ParamNormalizer.preserve_stored_values(params, task)
    end

    test "does not add empty lists for keys the stored map never had" do
      task = %Task{integration_points: %{"modules" => ["A"], "telemetry_events" => ["t"]}}

      params = %{
        "integration_points" => %{
          "telemetry_events" => [],
          "external_apis" => [],
          "pubsub_broadcasts" => ["p"]
        }
      }

      assert %{"integration_points" => merged} =
               ParamNormalizer.preserve_stored_values(params, task)

      assert merged == %{
               "modules" => ["A"],
               "telemetry_events" => [],
               "pubsub_broadcasts" => ["p"]
             }
    end

    test "leaves params alone when the field was not submitted" do
      task = %Task{testing_strategy: %{"edge_cases" => ["x"]}}
      params = %{"title" => "T"}

      assert ParamNormalizer.preserve_stored_values(params, task) == params
    end

    test "keeps a nil map nil when the form submitted only empty lists" do
      task = %Task{testing_strategy: nil, integration_points: nil}

      params = %{
        "title" => "T",
        "integration_points" => %{"external_apis" => [], "telemetry_events" => []},
        "testing_strategy" => %{"unit_tests" => ["New test"], "manual_tests" => []}
      }

      assert ParamNormalizer.preserve_stored_values(params, task) == %{
               "title" => "T",
               "testing_strategy" => %{"unit_tests" => ["New test"]}
             }
    end

    test "drops an empty list for a list field the task never had" do
      task = %Task{pitfalls: nil, out_of_scope: ["Stored"], technology_requirements: nil}

      params = %{
        "pitfalls" => [],
        "out_of_scope" => [],
        "technology_requirements" => ["Ecto"]
      }

      assert ParamNormalizer.preserve_stored_values(params, task) == %{
               "out_of_scope" => [],
               "technology_requirements" => ["Ecto"]
             }
    end
  end

  describe "normalize_array_params/1 with the blank entry of an embed with no rows (D592)" do
    for field <- ~w[key_files verification_steps behaviour_test_matrix] do
      test "#{field} becomes an empty list" do
        assert ParamNormalizer.normalize_array_params(%{unquote(field) => [""]}) ==
                 %{unquote(field) => []}
      end
    end

    test "the rows of a list are kept, and a missing field is not added" do
      rows = %{"key_files" => [%{"file_path" => "lib/a.ex"}]}
      assert ParamNormalizer.normalize_array_params(rows) == rows
    end
  end

  describe "normalize_array_params/1 with indexed embed maps (D384)" do
    test "orders numeric keys and drops _persistent_id" do
      params = %{
        "key_files" => %{
          "10" => %{"file_path" => "lib/c.ex", "_persistent_id" => "10"},
          "2" => %{"file_path" => "lib/b.ex", "_persistent_id" => "2"},
          "0" => %{"file_path" => "lib/a.ex", "_persistent_id" => "0"}
        }
      }

      assert ParamNormalizer.normalize_array_params(params)["key_files"] == [
               %{"file_path" => "lib/a.ex"},
               %{"file_path" => "lib/b.ex"},
               %{"file_path" => "lib/c.ex"}
             ]
    end

    test "non-numeric indexed keys do not raise" do
      for field <- ~w[key_files verification_steps behaviour_test_matrix] do
        params = %{
          field => %{
            "x" => %{"note" => "crafted key"},
            "1abc" => %{"note" => "trailing junk"},
            "-1" => %{"note" => "negative"},
            "1" => %{"note" => "second"},
            "0" => %{"note" => "first"}
          }
        }

        assert ParamNormalizer.normalize_array_params(params)[field] == [
                 %{"note" => "first"},
                 %{"note" => "second"}
               ]
      end
    end

    test "a row that is not a map is dropped rather than raising" do
      params = %{"key_files" => %{"0" => "not a row", "1" => %{"file_path" => "lib/a.ex"}}}

      assert ParamNormalizer.normalize_array_params(params)["key_files"] == [
               %{"file_path" => "lib/a.ex"}
             ]

      assert ParamNormalizer.normalize_array_params(%{"key_files" => %{"x" => %{}}})[
               "key_files"
             ] == []
    end
  end
end
