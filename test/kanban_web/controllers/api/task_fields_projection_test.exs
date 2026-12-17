defmodule KanbanWeb.API.TaskFieldsProjectionTest do
  use KanbanWeb.ConnCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures

  alias Kanban.ApiTokens
  alias Kanban.Columns
  alias Kanban.Tasks
  alias KanbanWeb.API.ErrorDocs
  alias KanbanWeb.API.TaskFieldsProjection
  alias KanbanWeb.API.TaskJSON

  describe "resolve/1" do
    test "returns {:ok, nil} when fields is absent" do
      assert TaskFieldsProjection.resolve(%{}) == {:ok, nil}
      assert TaskFieldsProjection.resolve(%{"id" => "42"}) == {:ok, nil}
    end

    test "returns {:ok, nil} for a blank or effectively-empty fields value" do
      assert TaskFieldsProjection.resolve(%{"fields" => ""}) == {:ok, nil}
      assert TaskFieldsProjection.resolve(%{"fields" => "   "}) == {:ok, nil}
      assert TaskFieldsProjection.resolve(%{"fields" => ",, ,"}) == {:ok, nil}
    end

    test "rejects a present-but-non-binary fields shape (W2094)" do
      assert TaskFieldsProjection.resolve(%{"fields" => ["title"]}) == {:error, :invalid_shape}

      assert TaskFieldsProjection.resolve(%{"fields" => %{"x" => "title"}}) ==
               {:error, :invalid_shape}
    end

    test "mutual exclusion still wins over the shape check (W2094)" do
      assert TaskFieldsProjection.resolve(%{"fields" => ["title"], "response_view" => "slim"}) ==
               {:error, :mutually_exclusive}
    end

    test "trimming is Unicode-wide, by design (W2094)" do
      # String.trim/1 strips any Unicode whitespace — NBSP and tab included —
      # so programmatically-generated names with exotic padding still resolve.
      assert TaskFieldsProjection.resolve(%{"fields" => " title ,\tstatus\t"}) ==
               {:ok, ~w(id identifier title status)}
    end

    test "always leads with id and identifier, without duplicating them" do
      assert TaskFieldsProjection.resolve(%{"fields" => "review_status"}) ==
               {:ok, ~w(id identifier review_status)}

      assert TaskFieldsProjection.resolve(%{"fields" => "identifier,title,id"}) ==
               {:ok, ~w(id identifier title)}
    end

    test "splits, trims, drops blanks, and deduplicates in string space" do
      assert TaskFieldsProjection.resolve(%{"fields" => " title , ,title,status,"}) ==
               {:ok, ~w(id identifier title status)}
    end

    test "rejects unknown names, all of them, in request order" do
      assert TaskFieldsProjection.resolve(%{"fields" => "title,bogus,status,zzz,bogus"}) ==
               {:error, {:unknown_fields, ~w(bogus zzz)}}
    end

    test "never mints atoms from requested names" do
      value = "no_such_field_#{System.unique_integer([:positive])}"

      assert {:error, {:unknown_fields, [^value]}} =
               TaskFieldsProjection.resolve(%{"fields" => value})

      assert_raise ArgumentError, fn -> String.to_existing_atom(value) end
    end

    test "rejects fields combined with response_view regardless of either value" do
      for rv <- ["slim", "full", "", "bogus"] do
        assert TaskFieldsProjection.resolve(%{"fields" => "title", "response_view" => rv}) ==
                 {:error, :mutually_exclusive}
      end

      assert TaskFieldsProjection.resolve(%{"fields" => "", "response_view" => "slim"}) ==
               {:error, :mutually_exclusive}
    end
  end

  describe "unknown_field_message/1" do
    test "names the field and the endpoint" do
      assert TaskFieldsProjection.unknown_field_message("bogus") ==
               "bogus is not in the allow-listed fields for GET /api/tasks/:id"
    end
  end

  describe "labels projection (W2239)" do
    test "fields=labels is accepted" do
      assert TaskFieldsProjection.resolve(%{"fields" => "labels"}) ==
               {:ok, ["id", "identifier", "labels"]}

      assert TaskFieldsProjection.resolve(%{"fields" => "title,labels"}) ==
               {:ok, ["id", "identifier", "title", "labels"]}
    end
  end

  describe "key_files projection (D503)" do
    setup %{conn: conn} do
      user = user_fixture()
      board = ai_optimized_board_fixture(user)

      {:ok, {_token_struct, plain_token}} =
        ApiTokens.create_api_token(user, board, %{"name" => "Projection Token"})

      column = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Backlog"))

      conn =
        conn
        |> put_req_header("accept", "application/json")
        |> put_req_header("authorization", "Bearer #{plain_token}")

      {:ok, task} =
        Tasks.create_task(column, %{
          "title" => "Task with key files",
          "complexity" => "small",
          "created_by_id" => user.id,
          "key_files" => [
            %{"file_path" => "lib/a.ex", "note" => "Why a changes", "position" => 0},
            %{"file_path" => "lib/b.ex", "note" => nil, "position" => 1}
          ]
        })

      %{conn: conn, column: column, user: user, task: task}
    end

    test "fields=key_files returns key_files as the full view does", %{conn: conn, task: task} do
      projected =
        json_response(get(conn, ~p"/api/tasks/#{task.id}?fields=key_files"), 200)["data"]

      full = json_response(get(conn, ~p"/api/tasks/#{task.id}"), 200)["data"]

      assert projected == %{
               "id" => task.id,
               "identifier" => task.identifier,
               "key_files" => [
                 %{"file_path" => "lib/a.ex", "note" => "Why a changes", "position" => 0},
                 %{"file_path" => "lib/b.ex", "note" => nil, "position" => 1}
               ]
             }

      assert projected["key_files"] == full["key_files"]
    end

    test "fields=key_files on a task with no key files returns an empty list", %{
      conn: conn,
      column: column,
      user: user
    } do
      {:ok, bare} =
        Tasks.create_task(column, %{"title" => "No key files", "created_by_id" => user.id})

      projected =
        json_response(get(conn, ~p"/api/tasks/#{bare.id}?fields=key_files"), 200)["data"]

      full = json_response(get(conn, ~p"/api/tasks/#{bare.id}"), 200)["data"]

      assert projected["key_files"] == []
      assert projected["key_files"] == full["key_files"]
    end

    test "fields=complexity,key_files returns exactly those fields", %{conn: conn, task: task} do
      projected =
        json_response(get(conn, ~p"/api/tasks/#{task.id}?fields=complexity,key_files"), 200)[
          "data"
        ]

      assert projected |> Map.keys() |> Enum.sort() == ~w(complexity id identifier key_files)
      assert projected["complexity"] == "small"
      assert length(projected["key_files"]) == 2
    end

    test "an unknown field still returns 422", %{conn: conn, task: task} do
      response =
        json_response(get(conn, ~p"/api/tasks/#{task.id}?fields=key_files,key_filez"), 422)

      assert response["error"] == "task fields rejected"
      [%{"field" => "fields", "errors" => errors}] = response["failures"]
      assert Enum.map(errors, & &1["field"]) == ["key_filez"]
    end

    test "the projection allow-list matches the documented field list" do
      documented = documented_projectable_fields()

      assert documented == TaskJSON.projectable_field_names(),
             "docs/api/get_tasks_id.md must list exactly the allow-listed names, in order"

      doc = File.read!("docs/api/get_tasks_id.md")
      assert doc =~ "these #{length(documented)} names"
    end

    test "the unknown-field 422 guidance names only fields the projection rejects" do
      %{common_causes: causes} = ErrorDocs.get_docs(:show_unknown_fields)

      [examples] =
        Enum.find_value(causes, fn cause ->
          Regex.run(~r/\(for example ([a-z_, ]+)\)/, cause, capture: :all_but_first)
        end)

      named = examples |> String.replace(" or ", " ") |> String.split([",", " "], trim: true)

      assert named != []
      assert Enum.filter(named, &(&1 in TaskJSON.projectable_field_names())) == []
    end
  end

  # The backticked names of the Fields Projection "Allow-list" bullet in
  # docs/api/get_tasks_id.md: everything between the source-of-truth
  # reference and the sentence that starts the 422 rule.
  defp documented_projectable_fields do
    doc = File.read!("docs/api/get_tasks_id.md")

    [_, after_source] =
      String.split(doc, "`KanbanWeb.API.TaskJSON.projectable_field_names/0`):", parts: 2)

    [list, _] = String.split(after_source, "Naming anything else", parts: 2)

    ~r/`([a-z_]+)`/
    |> Regex.scan(list, capture: :all_but_first)
    |> List.flatten()
  end
end
