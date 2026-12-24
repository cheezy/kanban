defmodule Kanban.Imports.Item.DecoderTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Item.Decoder

  @at ~U[2026-10-01 09:00:00Z]

  defp person(name), do: %{account_id: "acc-" <> name, name: name, email: nil}

  defp full_item do
    %Item{
      external_id: "10001",
      external_key: "STRA-1",
      external_url: "https://acme.atlassian.net/browse/STRA-1",
      container_ref: "STRA",
      kind: :subtask,
      source_type: "Sub-task",
      title: "Fix login",
      body: "Steps to reproduce",
      status: %{id: "3", name: "In Progress", category: :in_progress},
      resolution: "Duplicate",
      priority: %{id: "2", name: "High", rank: 2},
      estimate: 3.5,
      time_estimate_seconds: 7200,
      labels: ["auth", "login"],
      components: [%{name: "Web", release_date: nil}],
      fix_versions: [%{name: "1.2", release_date: ~D[2026-12-01]}],
      assignee: person("Ana"),
      reporter: person("Ben"),
      creator: person("Cy"),
      parent_external_id: "10000",
      parent_external_key: "STRA-0",
      parent_kind: :issue,
      initiative: %Item{external_id: "9", external_key: "INIT-9", kind: :initiative, title: "Q4"},
      links: [
        %{type: :blocks, direction: :outward, external_id: "10002", external_key: "STRA-2"},
        %{type: "Causes", direction: :inward, external_id: "10003", external_key: nil}
      ],
      created_at: @at,
      updated_at: @at,
      resolved_at: @at,
      due_date: ~D[2026-12-24],
      sprint: %{name: "Sprint 4", state: "active", start_date: @at, end_date: @at},
      comments: [
        %{
          external_id: "c1",
          author: person("Ana"),
          body: "Looks good",
          created_at: @at,
          restricted?: false
        },
        %{external_id: "c2", author: nil, body: nil, created_at: @at, restricted?: true}
      ],
      attachments: [
        %{
          external_id: "a1",
          filename: "trace.txt",
          url: "https://acme.atlassian.net/rest/api/3/attachment/content/a1",
          size: 120,
          mime_type: "text/plain",
          author: person("Ben"),
          created_at: @at,
          restricted?: true,
          comment_external_id: "c1"
        }
      ],
      transitions: [
        %{
          field: "status",
          from: "To Do",
          to: "In Progress",
          from_id: "1",
          to_id: "3",
          from_category: :todo,
          to_category: :in_progress,
          at: @at,
          actor: person("Ana")
        }
      ],
      hidden_file_ids: ["10555"],
      hidden_file_marks: [":mark"],
      restricted?: true,
      fields: %{"environment" => %{name: "Environment", type: "string", value: "Safari 18"}}
    }
  end

  defp round_trip(item), do: item |> Jason.encode!() |> Jason.decode!()

  test "a staged item decodes back to the item that was staged" do
    item = full_item()
    assert item |> round_trip() |> Decoder.decode() == {:ok, item}
  end

  test "a minimal item decodes with the struct's defaults" do
    item = %Item{external_id: "1", external_key: "STRA-1"}
    assert item |> round_trip() |> Decoder.decode() == {:ok, item}
  end

  test "an unknown kind or status category becomes nil, never an atom" do
    data = %{
      "external_id" => "1",
      "external_key" => "STRA-1",
      "kind" => "story_of_doom",
      "status" => %{"id" => "1", "name" => "Odd", "category" => "elsewhere"}
    }

    assert {:ok, %Item{kind: nil, status: %{category: nil, name: "Odd"}}} = Decoder.decode(data)
  end

  test "a change staged with no status categories, or an unknown one, has none" do
    data = %{
      "external_id" => "1",
      "external_key" => "STRA-1",
      "transitions" => [
        %{"field" => "status", "to_id" => "3"},
        %{"field" => "status", "from_category" => "elsewhere", "to_category" => "done"}
      ]
    }

    assert {:ok, %Item{transitions: [old, odd]}} = Decoder.decode(data)
    assert {old.from_category, old.to_category} == {nil, nil}
    assert {odd.from_category, odd.to_category} == {nil, :done}
  end

  test "an unknown link type stays a string and a link with no known direction is dropped" do
    data = %{
      "external_id" => "1",
      "external_key" => "STRA-1",
      "links" => [
        %{"type" => "Follows", "direction" => "inward", "external_id" => "2"},
        %{"type" => "blocks", "direction" => "sideways", "external_id" => "3"},
        "not a link"
      ]
    }

    assert {:ok, %Item{links: [%{type: "Follows", direction: :inward, external_id: "2"}]}} =
             Decoder.decode(data)
  end

  test "an attachment is restricted unless it is marked visible" do
    file = %{"external_id" => "1", "url" => "https://acme.atlassian.net/x", "filename" => "a.txt"}
    marked = for mark <- [false, true, nil, "false"], do: Map.put(file, "restricted?", mark)

    {:ok, item} =
      Decoder.decode(%{
        "external_id" => "1",
        "external_key" => "STRA-1",
        "attachments" => [file | marked],
        "comments" => [%{"restricted?" => false}]
      })

    assert Enum.map(item.attachments, & &1.restricted?) == [true, false, true, true, true]
  end

  test "values of the wrong shape become nil or empty" do
    data = %{
      "external_id" => "1",
      "external_key" => "STRA-1",
      "title" => 42,
      "estimate" => "three",
      "time_estimate_seconds" => -5,
      "labels" => ["ok", 7],
      "created_at" => "yesterday",
      "due_date" => "soon",
      "comments" => "none",
      "restricted?" => "yes",
      "fields" => %{"x" => "not a field"}
    }

    assert {:ok, item} = Decoder.decode(data)

    assert %Item{
             title: nil,
             estimate: nil,
             time_estimate_seconds: nil,
             labels: ["ok"],
             created_at: nil,
             due_date: nil,
             comments: [],
             restricted?: false,
             fields: %{}
           } = item
  end

  test "data with no id or key, or that is not a map, cannot be decoded" do
    assert Decoder.decode(%{"external_key" => "STRA-1"}) == :error
    assert Decoder.decode(%{"external_id" => "1", "external_key" => 1}) == :error
    assert Decoder.decode(%{"kind" => "issue"}) == :error
    assert Decoder.decode(nil) == :error
    assert Decoder.decode("STRA-1") == :error
  end
end
