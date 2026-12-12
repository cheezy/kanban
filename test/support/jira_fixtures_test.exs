defmodule Kanban.JiraFixturesTest do
  use ExUnit.Case, async: true

  alias Kanban.JiraFixtures
  alias Kanban.Tasks.CredentialShapes

  # Every endpoint the MVP Jira adapter calls (design Appendix A, Phase 1),
  # with the fixtures recorded for it. The write-back marker is Phase 3 and
  # attachment content is binary, so neither has a JSON fixture.
  @endpoint_fixtures %{
    "GET /rest/api/3/myself" => ["myself"],
    "GET /rest/api/3/serverInfo" => ["server_info"],
    "GET /rest/api/3/project/search" => ["project_search"],
    "GET /rest/agile/1.0/board" => ["board_list"],
    "GET /rest/agile/1.0/board/{id}/configuration" => ["board_configuration"],
    "GET /rest/api/3/filter/{id}" => ["filter"],
    "GET /rest/api/3/field" => ["field"],
    "GET /rest/api/3/priority/search" => ["priority_search"],
    "GET /rest/api/3/status" => ["status"],
    "GET /rest/api/3/issuetype" => ["issuetype"],
    "GET /rest/api/3/issueLinkType" => ["issue_link_type"],
    "GET /rest/api/3/configuration/timetracking/options" => ["timetracking_options"],
    "POST /rest/api/3/search/approximate-count" => ["approximate_count"],
    "POST /rest/api/3/search/jql" => [
      "search_jql_page_1",
      "search_jql_page_2",
      "search_jql_last_page",
      "search_jql_media_and_cut_short"
    ],
    "GET /rest/api/3/issue/{id}/comment" => ["issue_comment_page_1", "issue_comment_page_2"],
    "GET /rest/api/3/issue/{id}/changelog" => ["issue_changelog_page_1", "issue_changelog_page_2"],
    "GET /rest/agile/1.0/board/{id}/sprint" => ["board_sprint"],
    "429 from any endpoint" => ["rate_limited_429", "rate_limited_429.headers"]
  }

  @placeholder_host "example-site.atlassian.net"
  @placeholder_account_id "000000:00000000-0000-0000-0000-000000000001"

  describe "load!/1" do
    test "decodes every recorded fixture" do
      names = JiraFixtures.names()
      assert length(names) == 24

      for name <- names do
        decoded = JiraFixtures.load!(name)

        assert is_map(decoded) or (is_list(decoded) and decoded != []),
               "#{name} did not decode to a JSON object or a non-empty array"
      end
    end

    test "raises ArgumentError for a name that is not a fixture" do
      assert_raise ArgumentError, ~r/no Jira fixture named "search_issues"/, fn ->
        JiraFixtures.load!("search_issues")
      end
    end

    test "raises ArgumentError for a path instead of a name" do
      assert_raise ArgumentError, fn -> JiraFixtures.load!("../saml/idp_metadata") end
    end

    test "the first search page carries a nextPageToken and the last page none" do
      page_1 = JiraFixtures.load!("search_jql_page_1")
      assert %{"isLast" => false, "nextPageToken" => token, "issues" => [_ | _]} = page_1
      assert is_binary(token)

      assert %{"issues" => [_ | _]} = JiraFixtures.load!("search_jql_page_2")

      last = JiraFixtures.load!("search_jql_last_page")
      assert last["isLast"] == true
      refute Map.has_key?(last, "nextPageToken")
    end

    test "an issue's ADF description holds a media node whose alt names one of its attachments" do
      %{"issues" => issues} = JiraFixtures.load!("search_jql_media_and_cut_short")

      issue = Enum.find(issues, &(&1["key"] == "STRA-17"))
      filenames = MapSet.new(issue["fields"]["attachment"], & &1["filename"])
      media = media_nodes(issue["fields"]["description"])

      assert [_ | _] = media

      for %{"attrs" => attrs} <- media do
        assert attrs["type"] == "file"
        assert attrs["alt"] in filenames
      end
    end

    test "an issue's embedded comments and changelog are cut short in search results" do
      %{"issues" => issues} = JiraFixtures.load!("search_jql_media_and_cut_short")
      issue = Enum.find(issues, &(&1["key"] == "STRA-29"))

      comment = issue["fields"]["comment"]
      assert comment["total"] > length(comment["comments"])

      changelog = issue["changelog"]
      assert changelog["total"] > length(changelog["histories"])
    end

    test "the comment and changelog pages page through the whole list" do
      comments_1 = JiraFixtures.load!("issue_comment_page_1")
      comments_2 = JiraFixtures.load!("issue_comment_page_2")

      assert length(comments_1["comments"]) + length(comments_2["comments"]) ==
               comments_1["total"]

      assert %{"isLast" => false} = JiraFixtures.load!("issue_changelog_page_1")
      assert %{"isLast" => true} = JiraFixtures.load!("issue_changelog_page_2")
    end

    test "the 429 fixture records the body and the rate-limit headers" do
      assert %{"status" => 429, "errorMessages" => [_]} = JiraFixtures.load!("rate_limited_429")

      headers =
        "rate_limited_429.headers"
        |> JiraFixtures.load!()
        |> Map.new(fn {name, value} -> {String.downcase(name), value} end)

      assert %{"retry-after" => _, "x-ratelimit-reset" => _, "ratelimit-reason" => _} = headers
    end
  end

  describe "coverage of the MVP adapter's endpoints" do
    test "every endpoint the MVP adapter calls has at least one fixture" do
      names = MapSet.new(JiraFixtures.names())

      for {endpoint, fixtures} <- @endpoint_fixtures, fixture <- fixtures do
        assert fixture in names, "#{endpoint}: missing fixture #{fixture}.json"
      end
    end

    test "every fixture belongs to an endpoint" do
      listed = @endpoint_fixtures |> Map.values() |> List.flatten() |> MapSet.new()
      assert MapSet.new(JiraFixtures.names()) == listed
    end
  end

  describe "scrubbing" do
    # Each check scans the raw text and a percent-decoded copy of it, so an id
    # or address inside a query string (accountId=000000%3A...) is checked like
    # a JSON value. Each one also asserts it matched at least once, so a broken
    # pattern or a changed file format fails instead of passing on no matches.
    setup do
      files = JiraFixtures.dir() |> Path.join("*") |> Path.wildcard(match_dot: true)
      raw = Map.new(files, &{Path.basename(&1), File.read!(&1)})

      json =
        for {file, text} <- raw, String.ends_with?(file, ".json"), into: %{} do
          {file, Jason.decode!(text)}
        end

      texts = Map.new(raw, fn {file, text} -> {file, text <> "\n" <> percent_decode(text)} end)
      %{texts: texts, json: json}
    end

    test "the check covers every file in the directory", %{texts: texts} do
      assert map_size(texts) == length(JiraFixtures.names()) + 1
      assert Map.has_key?(texts, "README.md")
    end

    test "no email address other than example.com", %{texts: texts} do
      emails = scan(texts, ~r/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/)
      assert emails != []

      for {file, email} <- emails do
        assert String.ends_with?(email, "@example.com"), "#{file} holds #{email}"
      end
    end

    test "no Atlassian site but the placeholder", %{texts: texts} do
      hosts = scan(texts, ~r/[\w-]+\.atlassian\.net/)
      assert hosts != []

      for {file, host} <- hosts do
        assert host == @placeholder_host, "#{file} names the site #{host}"
      end
    end

    test "no account id but the placeholder, anywhere in the text", %{texts: texts} do
      ids =
        scan(
          texts,
          ~r/\b\d{6}:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b/i
        )

      assert ids != []

      for {file, id} <- ids do
        assert id == @placeholder_account_id, "#{file} holds account id #{id}"
      end

      assert scan(texts, ~r/\b[0-9a-f]{24}\b/) == [], "a legacy 24-hex account id is present"
    end

    test "every user object carries only the placeholder identity", %{json: json} do
      users = for {file, data} <- json, user <- user_objects(data), do: {file, user}
      assert users != []

      for {file, user} <- users do
        assert user["accountId"] == @placeholder_account_id, "#{file}: #{inspect(user)}"
        assert user["displayName"] in [nil, "Test Importer"], "#{file}: #{user["displayName"]}"
        assert user["emailAddress"] in [nil, "importer@example.com"], "#{file}: email"
        assert user["timeZone"] in [nil, "Etc/GMT+5"], "#{file}: #{user["timeZone"]}"

        for {_size, url} <- user["avatarUrls"] || %{} do
          assert String.starts_with?(url, "https://avatar.example/"), "#{file}: #{url}"
        end
      end
    end

    test "no token or other credential shape", %{texts: texts} do
      for {file, text} <- texts do
        refute text =~ ~r/ATATT3x[A-Za-z0-9_=-]{20,}/, "#{file} holds an Atlassian token shape"
        refute CredentialShapes.match?(text), "#{file} holds a credential shape"
      end
    end

    test "no avatar host that could identify the account", %{texts: texts} do
      for {file, text} <- texts do
        refute text =~ "gravatar", "#{file} holds a gravatar URL"
        refute text =~ "avatar-management", "#{file} holds an Atlassian avatar URL"
      end
    end
  end

  # Decodes %XX escapes only, leaving a lone % alone (URI.decode/1 raises on one).
  defp percent_decode(text) do
    Regex.replace(~r/%([0-9A-Fa-f]{2})/, text, fn _escape, hex ->
      <<String.to_integer(hex, 16)>>
    end)
  end

  defp scan(texts, regex) do
    for {file, text} <- texts, [match | _] <- Regex.scan(regex, text), do: {file, match}
  end

  defp user_objects(%{"accountId" => _} = user), do: [user]

  defp user_objects(map) when is_map(map),
    do: map |> Map.values() |> Enum.flat_map(&user_objects/1)

  defp user_objects(list) when is_list(list), do: Enum.flat_map(list, &user_objects/1)
  defp user_objects(_value), do: []

  defp media_nodes(%{"type" => "media"} = node), do: [node]
  defp media_nodes(%{"content" => content}), do: Enum.flat_map(content, &media_nodes/1)
  defp media_nodes(_node), do: []
end
