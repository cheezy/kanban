defmodule Kanban.Imports.Planner.CredentialScanTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Planner.CredentialScan

  # Built at run time so no literal token is in the source.
  defp token, do: "ghp_" <> String.duplicate("b", 24)

  defp item(overrides),
    do: struct!(%Item{external_id: "1", external_key: "STRA-7", title: "Plain"}, overrides)

  defp comment(body, restricted? \\ false),
    do: %{external_id: "c", author: nil, body: body, created_at: nil, restricted?: restricted?}

  defp scan_field(name, value),
    do:
      [fields: %{"f" => %{name: name, type: "json", value: value}}]
      |> item()
      |> CredentialScan.scan()

  test "an item with no credential-shaped text has no warning" do
    assert [body: "API tokens are never logged"] |> item() |> CredentialScan.scan() == []
  end

  test "names the issue and the field, never the value" do
    item =
      item(
        title: "rotate #{token()}",
        body: "use #{token()}",
        comments: [comment("fine"), comment("again #{token()}"), comment("and #{token()}")],
        fields: %{
          "customfield_1" => %{
            name: "Deploy notes",
            type: "json",
            value: %{"steps" => ["x", token()]}
          },
          "customfield_2" => %{
            name: nil,
            type: "string",
            value: "auth_token=#{String.duplicate("z", 24)}"
          },
          "customfield_3" => %{name: "Clean", type: "string", value: "nothing here"}
        }
      )

    warnings = CredentialScan.scan(item)

    assert warnings == [
             %{key: "STRA-7", field: :title, name: nil},
             %{key: "STRA-7", field: :description, name: nil},
             %{key: "STRA-7", field: :comments, name: nil},
             %{key: "STRA-7", field: :custom, name: "Deploy notes"},
             %{key: "STRA-7", field: :custom, name: "customfield_2"}
           ]

    refute inspect(warnings) =~ token()
  end

  test "finds an Atlassian API token, never returning it" do
    atlassian = "ATATT3x" <> String.duplicate("Fk9_", 45)
    warnings = [body: "JIRA_TOKEN=#{atlassian}"] |> item() |> CredentialScan.scan()

    assert warnings == [%{key: "STRA-7", field: :description, name: nil}]
    refute inspect(warnings) =~ atlassian
  end

  test "a restricted comment is not scanned" do
    assert [comments: [comment(token(), true)]] |> item() |> CredentialScan.scan() == []
  end

  test "a custom field nested deeper than the walk is not scanned" do
    deep = Enum.reduce(1..10, token(), fn _level, value -> [value] end)
    shallow = Enum.reduce(1..3, token(), fn _level, value -> [value] end)

    assert scan_field("Deep", deep) == []
    assert [%{field: :custom, name: "Shallow"}] = scan_field("Shallow", shallow)
  end
end
