defmodule Kanban.Imports.Sources.JiraCloud.NormalizeTest do
  use ExUnit.Case, async: true

  alias Kanban.Imports.Item
  alias Kanban.Imports.Sources.JiraCloud.Fields
  alias Kanban.Imports.Sources.JiraCloud.Normalize
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Activity
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Unmapped
  alias Kanban.Imports.Sources.JiraCloud.Normalize.Values
  alias Kanban.Imports.Text.Adf
  alias Kanban.JiraFixtures

  doctest Fields
  doctest Unmapped
  doctest Values

  @site "https://example-site.atlassian.net"

  setup_all do
    ctx =
      Normalize.context(
        site_url: @site,
        field_catalogue: JiraFixtures.load!("field"),
        priorities: JiraFixtures.load!("priority_search")["values"]
      )

    %{ctx: ctx}
  end

  defp issue(fixture, key) do
    fixture
    |> JiraFixtures.load!()
    |> Map.fetch!("issues")
    |> Enum.find(&(&1["key"] == key))
  end

  defp normalize!(issue, ctx) do
    assert {:ok, %Item{} = item} = Normalize.issue(issue, ctx)
    item
  end

  describe "issue/2" do
    test "Normalize.issue/2 maps the fixture issue", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")
      item = normalize!(raw, ctx)

      assert item.external_id == "10019"
      assert item.external_key == "STRA-7"
      assert item.external_url == @site <> "/browse/STRA-7"
      assert item.container_ref == "STRA"
      assert item.kind == :issue
      assert item.source_type == "Story"
      assert item.title == raw["fields"]["summary"]
      assert item.body == Adf.to_text(raw["fields"]["description"])
      assert item.body != ""
      assert item.status == %{id: "10006", name: "To Do", category: :todo}
      assert item.resolution == nil
      assert item.priority == %{id: "2", name: "High", rank: 2}
      assert item.estimate == 6.0
      assert item.labels == ["Backend"]
      assert item.components == [%{name: "API", release_date: nil}]
      assert item.fix_versions == [%{name: "1.1", release_date: ~D[2027-01-15]}]
      assert item.assignee == nil

      assert item.reporter == %{
               account_id: "000000:00000000-0000-0000-0000-000000000001",
               name: "Test Importer",
               email: "importer@example.com"
             }

      assert item.creator == item.reporter
      assert item.parent_external_id == "10013"
      assert item.parent_external_key == "STRA-1"
      assert item.parent_kind == :epic

      assert item.links == [
               %{
                 type: :relates,
                 direction: :inward,
                 external_id: "10029",
                 external_key: "STRA-17"
               }
             ]

      assert item.created_at == ~U[2026-12-12 00:02:48.165Z]
      assert item.updated_at == ~U[2026-12-12 00:05:27.271Z]
      assert item.resolved_at == nil
      assert item.due_date == nil

      assert item.sprint == %{
               name: "STRA Sprint 3",
               state: "future",
               start_date: nil,
               end_date: nil
             }

      assert item.restricted? == false

      assert Enum.map(item.transitions, & &1.field) ==
               ["subtask", "customfield_10020", "Link", "attachment", "attachment"]

      assert item.transitions
             |> Enum.map(& &1.at)
             |> Enum.chunk_every(2, 1, :discard)
             |> Enum.all?(fn [a, b] -> DateTime.compare(a, b) != :gt end)

      assert [%{url: @site <> "/rest/api/3/attachment/content/" <> _} | _] = item.attachments
      assert length(item.attachments) == 2

      assert %{"customfield_10036" => %{name: "Story Points", type: "number", value: 6.0}} =
               item.fields

      refute Map.has_key?(item.fields, "summary")
      refute Map.has_key?(item.fields, "watches")

      assert {:ok, _json} = Jason.encode(item)
    end

    test "maps an in-progress story with comments, attachments and a sprint", %{ctx: ctx} do
      item = normalize!(issue("search_jql_media_and_cut_short", "STRA-17"), ctx)

      assert item.status.category == :in_progress
      assert item.parent_kind == :epic
      assert item.time_estimate_seconds == 86_400
      assert item.due_date == ~D[2027-01-31]
      assert length(item.comments) == 5

      assert item.sprint == %{
               name: "STRA Sprint 2",
               state: "active",
               start_date: ~U[2026-12-06 00:03:47.000Z],
               end_date: ~U[2026-12-20 00:03:47.000Z]
             }

      status_moves = Enum.filter(item.transitions, &(&1.field == "status"))

      assert Enum.map(status_moves, &{&1.from, &1.to}) == [
               {"To Do", "In Progress"},
               {"In Progress", "To Do"},
               {"To Do", "In Progress"}
             ]

      assert hd(status_moves).at == ~U[2026-12-12 00:03:50.232Z]
      assert hd(status_moves).from_id == "10006"
      assert hd(status_moves).to_id == "3"

      assert %{
               external_id: "10004",
               filename: "bundle.zip",
               url: @site <> "/rest/api/3/attachment/content/10004",
               size: 114,
               mime_type: "application/zip",
               created_at: ~U[2026-12-12 00:05:22.358Z]
             } = hd(item.attachments)
    end

    test "the sprint is the active one, else the latest", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")

      closed = %{
        "name" => "Old",
        "state" => "closed",
        "endDate" => "2026-11-01T10:00:00.000+0200"
      }

      active = %{"name" => "Now", "state" => "active"}
      future = %{"name" => "Next", "state" => "future"}

      sprint = fn sprints ->
        normalize!(put_in(raw, ["fields", "customfield_10020"], sprints), ctx).sprint
      end

      assert sprint.([closed, active, future]).name == "Now"
      assert sprint.([closed, future]).name == "Next"
      assert sprint.([closed]).end_date == ~U[2026-11-01 08:00:00.000Z]
      assert sprint.([]) == nil
      assert sprint.(nil) == nil
    end

    test "A sub-task whose parent is a story in another epic points at the story", %{ctx: ctx} do
      item = normalize!(issue("search_jql_page_2", "STRA-8"), ctx)

      assert item.kind == :subtask
      assert item.source_type == "Sub-task"
      assert item.parent_external_id == "10019"
      assert item.parent_external_key == "STRA-7"
      assert item.parent_kind == :issue

      assert normalize!(issue("search_jql_last_page", "STRB-3"), ctx).kind == :subtask
    end

    test "An issue with no description has an empty body", %{ctx: ctx} do
      raw = issue("search_jql_media_and_cut_short", "STRA-29")
      assert raw["fields"]["description"] == nil
      assert normalize!(raw, ctx).body == ""
    end

    test "an epic is kind :epic with no parent", %{ctx: ctx} do
      item = normalize!(issue("search_jql_page_1", "STRA-1"), ctx)

      assert item.kind == :epic
      assert item.parent_external_id == nil
    end

    test "an In Progress status named for review reads as :review", %{ctx: ctx} do
      item = normalize!(issue("search_jql_last_page", "STRB-5"), ctx)
      assert item.status.name == "In Review"
      assert item.status.category == :review
    end

    test "the review name rule applies only to In Progress statuses", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")

      for {name, category_key, expected} <- [
            {"QA Done", "done", :done},
            {"Ready for QA", "new", :todo},
            {"Testing", "indeterminate", :review},
            {"Verify fix", "indeterminate", :review},
            {"Reviewed-ish work", "indeterminate", :in_progress},
            {"Previewing", "indeterminate", :in_progress},
            {"Odd", "unknown", nil}
          ] do
        status = %{"id" => "1", "name" => name, "statusCategory" => %{"key" => category_key}}
        item = normalize!(put_in(raw, ["fields", "status"], status), ctx)
        assert item.status.category == expected, "#{name} should be #{inspect(expected)}"
      end
    end

    test "link types map to the fixed list and a custom name stays a string", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")

      links = [
        %{"type" => %{"name" => "Blocks"}, "outwardIssue" => %{"id" => "1", "key" => "STRA-1"}},
        %{
          "type" => %{"name" => "Duplicate"},
          "inwardIssue" => %{"id" => "2", "key" => "bad key"}
        },
        %{"type" => %{"name" => "Cloners"}, "outwardIssue" => %{"id" => "3"}},
        %{"type" => %{"name" => "Custom"}, "outwardIssue" => %{"id" => "4"}},
        %{"type" => %{"name" => "Blocks"}, "outwardIssue" => %{"id" => "x"}},
        %{"type" => %{"name" => "Blocks"}}
      ]

      item = normalize!(put_in(raw, ["fields", "issuelinks"], links), ctx)

      assert item.links == [
               %{type: :blocks, direction: :outward, external_id: "1", external_key: "STRA-1"},
               %{type: :duplicates, direction: :inward, external_id: "2", external_key: nil},
               %{type: :clones, direction: :outward, external_id: "3", external_key: nil},
               %{type: "Custom", direction: :outward, external_id: "4", external_key: nil}
             ]
    end

    test "an issue with no priority has rank 0 and an unknown one has no rank", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")

      assert normalize!(put_in(raw, ["fields", "priority"], nil), ctx).priority ==
               %{id: nil, name: nil, rank: 0}

      unknown = %{"id" => "99", "name" => "Panic"}

      assert normalize!(put_in(raw, ["fields", "priority"], unknown), ctx).priority ==
               %{id: "99", name: "Panic", rank: nil}
    end

    test "uses the container_ref from the context", %{ctx: ctx} do
      item = normalize!(issue("search_jql_page_2", "STRA-7"), %{ctx | container_ref: "board:7"})
      assert item.container_ref == "board:7"
    end

    test "never takes the URL from the issue", %{ctx: ctx} do
      raw =
        issue("search_jql_page_2", "STRA-7")
        |> Map.put("self", "https://evil.example/rest/api/3/issue/10019")

      assert normalize!(raw, ctx).external_url == @site <> "/browse/STRA-7"
    end

    test "refuses an issue without a numeric id, a well-formed key or fields", %{ctx: ctx} do
      raw = issue("search_jql_page_2", "STRA-7")

      for {field, value} <- [
            {"id", "10019; drop"},
            {"key", "https://evil.example"},
            {"fields", nil}
          ] do
        assert raw |> Map.put(field, value) |> Normalize.issue(ctx) == {:error, :invalid_response}
      end

      assert Normalize.issue(nil, ctx) == {:error, :invalid_response}
    end
  end

  describe "times" do
    test "An offset timestamp becomes UTC", %{ctx: ctx} do
      raw =
        issue("search_jql_page_2", "STRA-7")
        |> put_in(["fields", "created"], "2024-01-15T10:30:00.000+0200")
        |> put_in(["fields", "resolutiondate"], "2024-01-16T00:30:00.000+0200")

      item = normalize!(raw, ctx)

      assert item.created_at == ~U[2024-01-15 08:30:00.000Z]
      # The offset moves the instant back across midnight into the previous day.
      assert item.resolved_at == ~U[2024-01-15 22:30:00.000Z]
    end

    test "utc/1 applies negative offsets and rejects times without one" do
      assert Values.utc("2026-12-11T19:02:43.072-0500") == ~U[2026-12-12 00:02:43.072Z]
      assert Values.utc("2026-12-11T19:02:43.072+05:30") == ~U[2026-12-11 13:32:43.072Z]
      assert Values.utc("2026-12-11T19:02:43Z") == ~U[2026-12-11 19:02:43Z]
      assert Values.utc("2026-12-11T19:02:43") == nil
      assert Values.utc("not a time") == nil
      assert Values.utc(nil) == nil
    end

    test "date/1 reads ISO dates only" do
      assert Values.date("2027-01-31") == ~D[2027-01-31]
      assert Values.date("31/01/2027") == nil
      assert Values.date(20_270_131) == nil
    end

    test "numeric_id/1 and string/1 keep only well-formed values" do
      assert Values.numeric_id("10019") == "10019"
      assert Values.numeric_id("10019a") == nil
      assert Values.numeric_id(10_019) == nil
      assert Values.string("x") == "x"
      assert Values.string(1) == nil
    end
  end

  describe "restriction" do
    test "A restricted comment is marked", %{ctx: ctx} do
      item = normalize!(issue("search_jql_media_and_cut_short", "STRA-17"), ctx)

      restricted = Enum.filter(item.comments, & &1.restricted?)
      assert [%{external_id: "10006", body: nil}] = restricted
      assert hd(restricted).author.name == "Test Importer"

      for comment <- item.comments, !comment.restricted? do
        assert is_binary(comment.body)
        assert %DateTime{} = comment.created_at
      end
    end

    test "a service-desk internal note is restricted" do
      [comment] =
        Activity.comments([
          %{"id" => "1", "body" => %{"type" => "doc", "content" => []}, "jsdPublic" => false}
        ])

      assert comment.restricted?
      assert comment.body == nil
    end

    test "unmapped fields lose restricted text and email addresses", %{ctx: ctx} do
      raw = issue("search_jql_media_and_cut_short", "STRA-17")
      [first | rest] = raw["fields"]["worklog"]["worklogs"]
      comment = %{"type" => "doc", "content" => []}

      restricted =
        Map.merge(first, %{
          "comment" => comment,
          "visibility" => %{"type" => "role", "value" => "Administrators"}
        })

      internal = %{"id" => "2", "comment" => comment, "jsdPublic" => false}
      open = %{"id" => "3", "comment" => comment}
      worklogs = [restricted, internal, open | rest]

      item = normalize!(put_in(raw, ["fields", "worklog", "worklogs"], worklogs), ctx)
      [kept_restricted, kept_internal, kept_open | _] = item.fields["worklog"].value["worklogs"]

      refute Map.has_key?(kept_restricted, "comment")
      assert kept_restricted["timeSpentSeconds"] == first["timeSpentSeconds"]
      refute Map.has_key?(kept_internal, "comment")
      assert kept_open["comment"] == comment

      encoded = Jason.encode!(item.fields)
      assert first["author"]["emailAddress"] == "importer@example.com"
      refute encoded =~ "emailAddress"
      assert kept_restricted["author"]["accountId"] == first["author"]["accountId"]
    end

    test "a sub-task is kept by id and key, not by a title that may be restricted", %{ctx: ctx} do
      raw = issue("search_jql_last_page", "STRB-2")
      assert [%{"fields" => %{"summary" => title}}] = raw["fields"]["subtasks"]

      item = normalize!(raw, ctx)

      assert item.fields["subtasks"].value == [%{"id" => "10047", "key" => "STRB-3"}]
      refute Jason.encode!(item.fields) =~ title

      odd = normalize!(put_in(raw, ["fields", "subtasks"], ["x", %{"key" => "STRB-9"}]), ctx)
      assert odd.fields["subtasks"].value == ["x", %{"key" => "STRB-9"}]
    end

    test "another issue inside any field is kept by id and key alone", %{ctx: ctx} do
      raw = issue("search_jql_last_page", "STRB-2")
      other = %{"id" => "10053", "key" => "STRB-7", "fields" => %{"summary" => "Secret title"}}

      kept = fn value ->
        normalize!(put_in(raw, ["fields", "customfield_1"], value), ctx).fields["customfield_1"].value
      end

      only = %{"id" => "10053", "key" => "STRB-7"}
      assert kept.(other) == only
      assert kept.([other]) == [only]
      # Jira's Parent Link, and the epic of a team-managed project.
      assert kept.(%{"data" => other, "shown" => true}) == %{"data" => only, "shown" => true}

      assert kept.(%{
               "id" => 10_053,
               "key" => "STRB-7",
               "name" => "Secret",
               "summary" => "Secret"
             }) ==
               %{"id" => 10_053, "key" => "STRB-7"}

      # One without a key Jira would give is still an issue.
      assert other |> Map.delete("key") |> kept.() == %{"id" => "10053"}

      # What only looks a little like one is kept.
      for value <- [%{"key" => "high", "name" => "High"}, %{"fields" => ["summary"]}] do
        assert kept.(value) == value
      end
    end

    test "who an issue is restricted to is kept neither as a field nor as a change", %{ctx: ctx} do
      histories = [
        %{
          "id" => "1",
          "created" => "2026-01-01T10:00:00.000+0000",
          "items" => [
            %{"fieldId" => "security", "field" => "security", "toString" => "Board only"},
            %{"field" => "Security Level", "toString" => "Board only"},
            %{"fieldId" => "issuerestriction", "field" => "Restrict to", "toString" => "Legal"},
            %{"fieldId" => "priority", "field" => "priority", "toString" => "High"}
          ]
        }
      ]

      assert histories |> Activity.transitions(%{}) |> Enum.map(& &1.field) == ["priority"]

      raw = issue("search_jql_last_page", "STRB-2")
      assert Map.has_key?(raw["fields"], "issuerestriction")
      refute Map.has_key?(normalize!(raw, ctx).fields, "issuerestriction")
    end

    test "an issue with a security level is restricted", %{ctx: ctx} do
      raw =
        issue("search_jql_page_2", "STRA-7")
        |> put_in(["fields", "security"], %{"id" => "10000", "name" => "Level 1"})

      assert normalize!(raw, ctx).restricted?
    end

    test "an issue restricted to roles in a team-managed project is restricted", %{ctx: ctx} do
      raw = issue("search_jql_last_page", "STRB-2")
      assert %{"issuerestrictions" => empty} = raw["fields"]["issuerestriction"]
      assert empty == %{}
      refute normalize!(raw, ctx).restricted?

      restricted_to = fn restrictions ->
        raw
        |> put_in(["fields", "issuerestriction", "issuerestrictions"], restrictions)
        |> normalize!(ctx)
      end

      assert restricted_to.(%{"projectrole" => [%{"id" => "10002"}]}).restricted?
      refute restricted_to.(nil).restricted?
    end

    test "restricted?/1 takes a restriction in an unknown shape for a restriction" do
      for open <-
            [nil, %{}, [], "", %{"shouldDisplay" => true}, %{"issuerestrictions" => []}] ++
              [%{"issuerestrictions" => %{"projectrole" => []}, "shouldDisplay" => false}] do
        refute Normalize.restricted?(%{"issuerestriction" => open}), inspect(open)
      end

      for shut <- [
            "Administrators",
            ["10002"],
            [%{"id" => "10002"}],
            %{"roles" => ["10002"]},
            %{"issuerestrictions" => ["10002"]},
            %{"issuerestrictions" => %{}, "roles" => ["10002"], "shouldDisplay" => true}
          ] do
        assert Normalize.restricted?(%{"issuerestriction" => shut}), inspect(shut)
      end

      for level <- ["Level 1", 10_000, %{"id" => "10000"}, []] do
        assert Normalize.restricted?(%{"security" => level}), inspect(level)
      end

      refute Normalize.restricted?(%{"security" => nil})
      refute Normalize.restricted?(%{})
    end
  end

  describe "people" do
    test "A missing email leaves nil", %{ctx: ctx} do
      raw =
        issue("search_jql_page_2", "STRA-7")
        |> update_in(["fields", "reporter"], &Map.delete(&1, "emailAddress"))
        |> put_in(["fields", "creator", "emailAddress"], "  ")

      item = normalize!(raw, ctx)

      assert item.reporter == %{
               account_id: "000000:00000000-0000-0000-0000-000000000001",
               name: "Test Importer",
               email: nil
             }

      assert item.creator.email == nil
    end
  end

  describe "story points" do
    test "Story points found from the field catalogue", %{ctx: ctx} do
      catalogue = JiraFixtures.load!("field")

      assert Fields.story_points_fields(catalogue) == ["customfield_10036", "customfield_10016"]
      assert Fields.story_points_field(catalogue) == "customfield_10036"
      assert ctx.story_points_fields == ["customfield_10036", "customfield_10016"]

      raw = issue("search_jql_page_2", "STRA-7")
      assert normalize!(raw, ctx).estimate == 6.0

      # The site's other story-point field is empty on every fixture issue.
      only_estimate = Enum.reject(catalogue, &(&1["id"] == "customfield_10036"))
      ctx_estimate = Normalize.context(site_url: @site, field_catalogue: only_estimate)
      assert normalize!(raw, ctx_estimate).estimate == nil

      filled = put_in(raw, ["fields", "customfield_10016"], 3)
      assert normalize!(filled, ctx_estimate).estimate == 3
      # Story Points wins when both are filled.
      assert normalize!(filled, ctx).estimate == 6.0
    end

    test "a catalogue without a story-point field gives no estimate" do
      catalogue = [
        %{"id" => "customfield_1", "name" => "Story Points", "schema" => %{"type" => "string"}},
        %{"id" => "summary", "name" => "Story points", "schema" => %{"type" => "number"}},
        %{"name" => "Story Points", "schema" => %{"type" => "number"}}
      ]

      assert Fields.story_points_fields(catalogue) == []
      assert Fields.story_points_field(catalogue) == nil
      assert Fields.story_points_fields(%{"not" => "a list"}) == []
    end

    test "finds the sprint field, indexes the catalogue and ranks priorities" do
      catalogue = JiraFixtures.load!("field")

      assert Fields.sprint_field(catalogue) == "customfield_10020"
      assert Fields.sprint_field(nil) == nil

      assert %{"customfield_10036" => %{name: "Story Points", type: "number"}} =
               Fields.index(catalogue)

      assert Fields.index([%{"id" => "../x", "name" => "Bad"}]) == %{}

      ranks = Fields.priority_ranks(JiraFixtures.load!("priority_search")["values"])
      assert ranks == %{"1" => 1, "2" => 2, "3" => 3, "4" => 4, "5" => 5}
      assert Fields.priority_ranks([%{"id" => "x"}, %{"name" => "No id"}]) == %{}
    end
  end

  describe "context/1" do
    test "normalises the site and refuses one that is not Atlassian Cloud" do
      assert Normalize.context(site_url: "https://Example-Site.atlassian.net/").site_url == @site
      assert_raise ArgumentError, fn -> Normalize.context(site_url: "https://evil.example") end
      assert_raise ArgumentError, fn -> Normalize.context(site_url: @site, bogus: 1) end
    end
  end

  describe "activity" do
    test "transitions/2 gives a status change the categories of both statuses" do
      histories = [
        %{
          "id" => "1",
          "created" => "2026-01-01T10:00:00.000+0000",
          "items" => [
            %{"fieldId" => "status", "from" => "1", "to" => "4"},
            %{"fieldId" => "status", "from" => "4", "to" => "99"},
            # A priority's id is not a status id, even when it is the same number.
            %{"fieldId" => "priority", "from" => "1", "to" => "4"}
          ]
        }
      ]

      assert histories
             |> Activity.transitions(%{"1" => :todo, "4" => :review})
             |> Enum.map(&{&1.from_category, &1.to_category}) ==
               [{:todo, :review}, {:review, nil}, {nil, nil}]
    end

    test "transitions/2 keeps who changed a comment and when, not its text or id" do
      history = %{
        "id" => "1",
        "created" => "2026-01-01T10:00:00.000+0000",
        "author" => %{"displayName" => "Ana"},
        "items" => [
          %{"field" => "Comment", "from" => "499", "fromString" => "Salaries", "to" => "500"},
          %{"field" => "labels", "from" => "1", "fromString" => "Comment", "toString" => "b"}
        ]
      }

      assert [comment, labels] = Activity.transitions([history], %{})

      assert %{field: "Comment", from: nil, to: nil, from_id: nil, to_id: nil} = comment
      assert comment.at == ~U[2026-01-01 10:00:00.000Z]
      assert comment.actor.name == "Ana"
      assert %{field: "labels", from: "Comment", to: "b", from_id: "1"} = labels
    end

    test "transitions/2 sorts histories oldest first and skips malformed entries" do
      histories = [
        %{
          "id" => "2",
          "created" => "2026-01-01T10:00:00.000+0000",
          "items" => [%{"fieldId" => "b"}]
        },
        %{
          "id" => "1",
          "created" => "2026-01-01T10:00:00.000+0000",
          "items" => [%{"fieldId" => "a"}]
        },
        # 09:00 at -0200 is 11:00 UTC, after the other two despite its earlier clock time.
        %{
          "id" => "0",
          "created" => "2026-01-01T09:00:00.000-0200",
          "items" => [%{"field" => "c"}, "junk"]
        },
        "junk"
      ]

      assert histories |> Activity.transitions(%{}) |> Enum.map(& &1.field) == ["a", "b", "c"]
      assert Activity.transitions(nil, %{}) == []
    end

    test "attachments/2 builds URLs from the site and drops non-numeric ids" do
      attachments = [
        %{"id" => "10", "filename" => "a.png", "content" => "https://evil.example/a.png"},
        %{"id" => "../x", "filename" => "b.png"}
      ]

      assert [%{external_id: "10", url: @site <> "/rest/api/3/attachment/content/10"}] =
               Activity.attachments(attachments, @site)

      assert Activity.attachments(nil, @site) == []
    end
  end
end
