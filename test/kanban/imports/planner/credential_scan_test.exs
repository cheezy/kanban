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

  describe "labels" do
    # Long enough that Import's cut to 40 characters leaves no whole token.
    defp long_name, do: "deploy key for staging #{token()}"
    defp cut(name), do: String.slice(name, 0, 40)

    test "a label the task gets is scanned, after the comments" do
      item = item(labels: ["fine", token()], comments: [comment(token())])

      assert CredentialScan.scan(item, ["fine", token()]) == [
               %{key: "STRA-7", field: :comments, name: nil},
               %{key: "STRA-7", field: :labels, name: nil}
             ]

      # Given another name on the Mapping page, it is not written.
      assert [%{field: :comments}] = CredentialScan.scan(item, ["fine", "Deploy"])
      assert [%{field: :comments}] = CredentialScan.scan(item)
    end

    test "a label cut from a name that holds a credential is found, whatever named it" do
      name = long_name()

      for {overrides, label} <- [
            {[labels: [name]], cut(name)},
            {[labels: ["  " <> name]], cut(name)},
            {[components: [%{name: name}]], cut("component: " <> name)},
            {[fix_versions: [%{name: name}]], cut("release: " <> name)},
            {[sprint: %{name: name}], cut("sprint: " <> name)},
            {[status: %{name: name}], cut("jira-status: " <> name)},
            {[initiative: %{title: name}], "initiative: PLATFORM-12345 deploy k…"}
          ] do
        item = item(overrides)
        # The label alone no longer looks like a credential.
        plain = item([])
        refute CredentialScan.secret_label?(plain, label)
        assert {overrides, true} == {overrides, CredentialScan.secret_label?(item, label)}
        assert [%{field: :labels}] = CredentialScan.scan(item, ["fine", label])
        refute CredentialScan.secret_label?(item, "fine")
      end
    end

    # A label takes the first spelling in the run, so another issue's can differ.
    test "a cut label is found in whatever case this issue spells the name" do
      secret = token()

      for {jira, label} <- [
            {"deploy key for staging #{secret}", "Deploy Key for staging #{secret}"},
            {"DEPLOY KEY for staging #{secret}", "deploy key for staging #{secret}"},
            {"istanbul key for staging #{secret}", "İstanbul key for staging #{secret}"}
          ] do
        item = item(labels: [jira])
        label = cut(label)

        plain = item([])

        refute CredentialScan.secret_label?(plain, label)
        assert {jira, true} == {jira, CredentialScan.secret_label?(item, label)}
        assert [%{field: :labels}] = CredentialScan.scan(item, [label])
      end
    end

    test "a label given another name, or only alike at the start, is not one cut from it" do
      for {jira, label} <- [
            {"Use key #{token()}", "Use key vault"},
            {"platform-#{token()}", "platform-api"}
          ] do
        item = item(labels: [jira])

        refute CredentialScan.secret_label?(item, label), label
        assert CredentialScan.scan(item, [label]) == []
      end
    end
  end

  test "secret_sources/1 and secret_name?/2 judge a label that belongs to many issues" do
    secret = long_name()
    items = [item(labels: ["fine", secret]), item(labels: [secret])]

    assert CredentialScan.secret_sources(items) == [secret]
    assert CredentialScan.secret_sources([]) == []

    assert CredentialScan.secret_name?(secret, [])
    cut = cut(secret)
    assert CredentialScan.secret_name?(cut, [secret])
    refute CredentialScan.secret_name?(cut, [])
    refute CredentialScan.secret_name?("fine", [secret])
  end

  test "a custom field named after a credential is warned about by its id" do
    assert [%{field: :custom, name: "f"}] = scan_field("Token #{token()}", token())
  end

  test "secret_title?/2 checks the task's title and the whole Jira title" do
    long = String.duplicate("a", 250) <> " " <> token()

    cut = String.slice(long, 0, 255)
    secret? = fn jira, title -> [title: jira] |> item() |> CredentialScan.secret_title?(title) end

    assert secret?.("Plain", token())
    assert secret?.(long, cut)
    refute secret?.("Plain", cut)
    refute secret?.(nil, nil)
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
