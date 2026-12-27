defmodule Kanban.Imports.Rewrite.BundleTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Queries
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Bundle
  alias Kanban.Imports.Rewrite.Bundle.Cap
  alias Kanban.Imports.Rewrite.Bundle.Entry
  alias Kanban.Imports.Rewrite.SourceIds
  alias Kanban.Imports.RewriteFile

  doctest Bundle

  # Fake tokens, built at run time so no literal token is in the source.
  defp atlassian_token, do: "ATATT3x" <> String.duplicate("Fk9_", 45)
  defp github_token, do: "ghp_" <> String.duplicate("b", 24)

  defp decoded(%{bytes: bytes}), do: Jason.decode!(bytes)

  defp item_keys(bundle, section \\ "items"),
    do: bundle |> decoded() |> Map.fetch!(section) |> Enum.map(& &1["key"])

  defp only_item(bundle) do
    [item] = decoded(bundle)["items"]
    item
  end

  defp at(minutes), do: DateTime.add(~U[2026-10-01 09:00:00Z], minutes, :minute)

  describe "build/2: the bytes and the hash" do
    test "Bytes hash to the stored hash" do
      items = [
        jira_item("PAY-10", body: "Ünïcode café — “quoted” text\n\nSecond paragraph"),
        jira_item("PAY-2", comments: [jira_comment("Looks good", at(1))])
      ]

      bundle = Bundle.build(items, [jira_item("PAY-1", status: jira_status(:done))])

      assert bundle.sha256 == Rewrite.sha256_hex(bundle.bytes)
      assert Bundle.build(items, [jira_item("PAY-1", status: jira_status(:done))]) == bundle
      assert item_keys(bundle) == ["PAY-2", "PAY-10"]
      assert item_keys(bundle, "context_items") == ["PAY-1"]

      workspace = org_workspace_fixture(organization_fixture())
      run = run_fixture(workspace, status: :imported)
      rewrite = rewrite_fixture(run, board_fixture(user_fixture()))

      assert {:ok, pending} =
               Queries.transition_rewrite(rewrite, :pending,
                 bundle_json: bundle.bytes,
                 mapping_version: 0
               )

      stored = Repo.reload!(pending)

      assert stored.bundle_json == bundle.bytes
      assert stored.bundle_sha256 == bundle.sha256
      assert Rewrite.sha256_hex(stored.bundle_json) == stored.bundle_sha256
    end

    test "the top-level keys come in a fixed order" do
      assert Bundle.build([jira_item("PAY-1")], []).bytes =~
               ~r/\A\{"version":1,"items":\[\{"key":"PAY-1",.*\],"context_items":\[\],"held_out":\[\],"context_held_out":\[\],"files":\[\],"files_not_copied":\[\]\}\z/s
    end
  end

  describe "build/3: the source files" do
    defp attachment(id, name, overrides \\ %{}) do
      Map.merge(
        %{
          external_id: id,
          filename: name,
          url: "https://example-site.atlassian.net/rest/api/3/attachment/content/#{id}",
          size: 3,
          mime_type: "text/plain",
          author: nil,
          created_at: at(0),
          restricted?: false,
          comment_external_id: nil
        },
        Map.new(overrides)
      )
    end

    defp stored(id, overrides \\ []) do
      struct!(
        %RewriteFile{
          id: 900 + String.to_integer(id),
          external_id: id,
          external_key: "PAY-1",
          filename: "stored-#{id}.txt",
          content_type: "text/plain",
          byte_size: 3,
          sha256: String.duplicate("a", 64),
          inserted_at: at(9)
        },
        overrides
      )
    end

    defp build(items, context, stored, reasons) do
      sources = %{
        rewrite_id: 42,
        stored: Map.new(stored, &{&1.external_id, &1}),
        reasons: reasons
      }

      Bundle.build(items, context, sources)
    end

    test "lists a held file with the eight keys and its issue, in a fixed order" do
      item = jira_item("PAY-1", attachments: [attachment("1", "a.txt")])
      bundle = build([item], [], [stored("1")], %{})

      sha = String.duplicate("a", 64)

      assert bundle.bytes =~
               ~s("files":[{"id":901,"filename":"stored-1.txt","content_type":"text/plain",) <>
                 ~s("byte_size":3,"sha256":"#{sha}","comment_id":null,) <>
                 ~s("uploaded_at":"2026-10-01T09:09:00Z",) <>
                 ~s("download_url":"/api/import_rewrites/42/files/901","key":"PAY-1"}])

      # The time it was attached in Jira, when it is known.
      dated = build([item], [], [stored("1", uploaded_at: at(2))], %{})
      assert [%{"uploaded_at" => "2026-10-01T09:02:00Z"}] = decoded(dated)["files"]
    end

    test "lists every other visible file as a link with its reason" do
      item =
        jira_item("PAY-1",
          attachments: [
            attachment("1", "a.txt"),
            attachment("2", "b.txt"),
            attachment("3", "c.zip", mime_type: "application/zip"),
            attachment("4", "d.txt")
          ]
        )

      # The second was held by an earlier attempt, whatever a later one says.
      bundle = build([item], [], [stored("2")], %{"1" => :quota, "2" => :failed})

      assert [%{"filename" => "stored-2.txt"}] = decoded(bundle)["files"]

      expected =
        for {id, name, reason} <- [
              {"1", "a.txt", "quota"},
              {"3", "c.zip", "type_not_stored"},
              {"4", "d.txt", "failed"}
            ] do
          %{
            "key" => "PAY-1",
            "filename" => name,
            "url" => "https://example-site.atlassian.net/rest/api/3/attachment/content/#{id}",
            "reason" => reason
          }
        end

      assert decoded(bundle)["files_not_copied"] == expected
    end

    test "a file only a restricted comment points at is nowhere in the bytes" do
      change = %{field: "attachment", from: nil, from_id: nil, at: at(1), actor: nil}

      item =
        jira_item("PAY-1",
          attachments: [
            attachment("1", "secret.txt", restricted?: true),
            attachment("2", "open.txt")
          ],
          transitions: [
            Map.merge(change, %{to: "secret.txt", to_id: "1"}),
            Map.merge(change, %{field: "Attachment ", to: "secret.txt", to_id: "1"}),
            Map.merge(change, %{from: "secret.txt", from_id: "1", to: "open.txt", to_id: "2"}),
            Map.merge(change, %{to: "secret.txt"}),
            Map.merge(change, %{to: "open.txt", to_id: "2"})
          ]
        )

      # Even one that is somehow held.
      bundle = build([item], [item], [stored("1", filename: "secret.txt")], %{"1" => :failed})

      refute bundle.bytes =~ "secret.txt"
      assert [%{"filename" => "open.txt"}] = decoded(bundle)["files_not_copied"]
      assert [%{"filename" => "open.txt"}] = only_item(bundle)["attachments"]
      assert [%{"to" => "open.txt"}] = only_item(bundle)["transitions"]
    end

    test "a context or held-out issue's files are in neither list" do
      context = jira_item("PAY-1", attachments: [attachment("1", "context.txt")])

      held_out =
        jira_item("PAY-2", body: github_token(), attachments: [attachment("2", "held.txt")])

      item = jira_item("PAY-3")
      bundle = build([held_out, item], [context], [stored("1"), stored("2")], %{})

      assert %{"files" => [], "files_not_copied" => []} = decoded(bundle)
      assert Bundle.sent_items([held_out, item]) == [item]
    end
  end

  describe "lists_file?/2" do
    test "is true only for the id of a file in files" do
      item =
        jira_item("PAY-1", attachments: [attachment("1", "a.txt"), attachment("2", "b.txt")])

      %{bytes: bytes} = build([item], [], [stored("1")], %{"2" => :failed})

      assert Bundle.lists_file?(bytes, 901)
      refute Bundle.lists_file?(bytes, 902)
    end

    test "is false for a bundle with no files, or none listed" do
      refute Bundle.lists_file?(~s({"items":[{"id":901}]}), 901)
      refute Bundle.lists_file?(Bundle.build([], []).bytes, 901)
    end
  end

  describe "build/2: what an item carries" do
    test "source ids on the description and each comment's paragraphs" do
      comment = jira_comment("First\n\nSecond", at(5), external_id: "10231")
      item = jira_item("PAY-1", body: "Users can export\n\nAs CSV", comments: [comment])

      json = [item] |> Bundle.build([]) |> only_item()

      expected_description =
        %{description: item.body}
        |> SourceIds.for_issue()
        |> Enum.map(&%{"id" => &1.id, "text" => &1.text})

      assert json["description"] == expected_description

      assert [%{"id" => "10231", "author" => "Jane Doe", "paragraphs" => paragraphs}] =
               json["comments"]

      expected_ids =
        %{comments: [%{id: "10231", body: comment.body}]}
        |> SourceIds.for_issue()
        |> Enum.map(& &1.id)

      assert Enum.map(paragraphs, & &1["id"]) == expected_ids
    end

    test "a rewritten item has hints and a context-only item has none" do
      bundle =
        Bundle.build(
          [jira_item("PAY-1", priority: %{id: "1", name: "Blocker", rank: 1}, labels: ["api"])],
          [jira_item("PAY-2", status: jira_status(:in_progress))]
        )

      assert only_item(bundle)["hints"] == %{
               "type" => "work",
               "priority" => "critical",
               "complexity" => "small",
               "labels" => ["api", "jira-status: To Do"]
             }

      assert [%{"hints" => nil}] = decoded(bundle)["context_items"]
    end

    test "people are names only and attachments carry no Jira URL" do
      item =
        jira_item("PAY-1",
          assignee: jira_person("Ana"),
          comments: [jira_comment("Hi", at(1))],
          attachments: [
            %{
              external_id: "att-1",
              filename: "shot.png",
              url: "https://example.atlassian.net/secure/attachment/1/shot.png",
              size: 10,
              mime_type: "image/png",
              author: jira_person("Ana"),
              created_at: at(2)
            }
          ]
        )

      bundle = Bundle.build([item], [])
      json = only_item(bundle)

      assert json["assignee"] == "Ana"
      assert [%{"id" => "att-1", "filename" => "shot.png"} = attachment] = json["attachments"]
      refute Map.has_key?(attachment, "url")
      refute bundle.bytes =~ "acc-"
      refute bundle.bytes =~ "atlassian.net"
    end

    test "the rest of the item is kept, since a rewritten issue has no task of its own" do
      initiative = jira_item("PLAT-7", kind: :initiative, title: "Platform reliability")

      item =
        jira_item("PAY-1",
          external_url: "https://example.atlassian.net/browse/PAY-1",
          reporter: jira_person("Rui"),
          creator: jira_person("Cora"),
          components: [%{name: "Billing", release_date: nil}],
          fix_versions: [%{name: "v2", release_date: ~D[2026-12-01]}],
          resolution: "Won't Do",
          sprint: %{name: "Sprint 4", state: "active", start_date: at(0), end_date: nil},
          updated_at: at(10),
          resolved_at: at(20),
          initiative: initiative
        )

      bundle = Bundle.build([item], [])
      json = only_item(bundle)

      assert {json["reporter"], json["creator"]} == {"Rui", "Cora"}
      assert json["components"] == [%{"name" => "Billing", "release_date" => nil}]
      assert json["fix_versions"] == [%{"name" => "v2", "release_date" => "2026-12-01"}]
      assert json["resolution"] == "Won't Do"
      assert json["sprint"]["name"] == "Sprint 4"
      assert json["sprint"]["state"] == "active"
      assert json["created_at"] == DateTime.to_iso8601(item.created_at)
      assert json["updated_at"] == 10 |> at() |> DateTime.to_iso8601()
      assert json["resolved_at"] == 20 |> at() |> DateTime.to_iso8601()
      assert json["initiative"] == %{"key" => "PLAT-7", "title" => "Platform reliability"}
      refute bundle.bytes =~ "acc-"
      refute bundle.bytes =~ "atlassian.net"
    end

    test "a comment with no id or no text is left out without raising" do
      item =
        jira_item("PAY-1",
          comments: [
            jira_comment("No id", at(1), external_id: nil),
            jira_comment(nil, at(2)),
            jira_comment("Kept", at(3), external_id: "c-9")
          ]
        )

      assert [%{"id" => "c-9"}] = [item] |> Bundle.build([]) |> only_item() |> Map.get("comments")
    end
  end

  describe "build/2: restricted issues" do
    test "Restricted issue left out" do
      bundle =
        Bundle.build(
          [jira_item("PAY-1"), jira_item("PAY-2", restricted?: true, title: "Secret plan")],
          [jira_item("PAY-3", restricted?: true, status: jira_status(:done))]
        )

      assert item_keys(bundle) == ["PAY-1"]
      assert item_keys(bundle, "context_items") == []
      assert bundle.held_out == []
      refute bundle.bytes =~ "PAY-2"
      refute bundle.bytes =~ "PAY-3"
      refute bundle.bytes =~ "Secret plan"
    end

    test "one to rewrite goes in once the run lets the agent have it, background never does" do
      items = [jira_item("PAY-1"), jira_item("PAY-2", restricted?: true, title: "Secret plan")]
      done = [jira_item("PAY-3", restricted?: true, status: jira_status(:done))]
      bundle = Bundle.build(items, done, nil, restricted?: true)

      assert item_keys(bundle) == ["PAY-1", "PAY-2"]
      assert bundle.bytes =~ "Secret plan"
      assert item_keys(bundle, "context_items") == []
      refute bundle.bytes =~ "PAY-3"

      assert [%{external_key: "PAY-1"}, %{external_key: "PAY-2"}] =
               Bundle.sent_items(items, restricted?: true)

      assert [%{external_key: "PAY-1"}] = Bundle.sent_items(items, [])
    end

    test "one with a credential is held out, and warned about only when it would be sent" do
      item = jira_item("PAY-2", restricted?: true, title: "Use #{github_token()}")

      assert Bundle.credential_warnings(item, []) == []

      assert Bundle.credential_warnings(item, restricted?: true) ==
               [%{key: "PAY-2", field: :title, name: nil}]

      assert Bundle.build([item], [], nil, restricted?: true).held_out == ["PAY-2"]
    end

    test "a restricted comment is left out" do
      # A restricted comment's text is never fetched; one that somehow kept
      # it is left out all the same.
      leaked = jira_comment("internal note", at(2), restricted?: true)
      item = jira_item("PAY-1", comments: [jira_restricted_comment(at(1)), leaked])
      bundle = Bundle.build([item], [])

      assert only_item(bundle)["comments"] == []
      refute bundle.bytes =~ "internal note"
    end
  end

  describe "build/2: credential-shaped issues" do
    test "Credential-shaped issue held out" do
      token = github_token()

      items = [
        jira_item("PAY-1"),
        jira_item("PAY-2", title: "Leaky title", body: "use #{token}"),
        jira_item("PAY-3", comments: [jira_comment("saw #{token}", at(1))]),
        jira_item("PAY-4",
          fields: %{"customfield_1" => %{name: "Notes", type: "string", value: token}}
        ),
        # Labels are not in the preview's scan; the bundle's own check finds it.
        jira_item("PAY-5", labels: [token])
      ]

      bundle = Bundle.build(items, [])

      assert item_keys(bundle) == ["PAY-1"]
      assert bundle.held_out == ["PAY-2", "PAY-3", "PAY-4", "PAY-5"]
      assert decoded(bundle)["held_out"] == bundle.held_out
      refute bundle.bytes =~ token
      refute bundle.bytes =~ "Leaky title"
    end

    test "credential_warnings/1 names a field for each issue that is held out" do
      token = github_token()

      component = jira_item("PAY-4", components: [%{external_id: "1", name: token}])

      items = [
        jira_item("PAY-1"),
        jira_item("PAY-2", title: "Use #{token}", body: "use #{token}"),
        jira_item("PAY-3", labels: [token]),
        component
      ]

      assert Enum.map(items, &Bundle.credential_warnings/1) == [
               [],
               [
                 %{key: "PAY-2", field: :title, name: nil},
                 %{key: "PAY-2", field: :description, name: nil}
               ],
               [%{key: "PAY-3", field: :labels, name: nil}],
               [%{key: "PAY-4", field: :other, name: nil}]
             ]

      # It agrees with the bundle, which never names a restricted issue.
      assert Bundle.build(items, []).held_out == ["PAY-2", "PAY-3", "PAY-4"]
      assert Bundle.credential_warnings(%{component | restricted?: true}) == []
    end

    test "credential_warnings/1 agrees with the bundle on a comment's author" do
      comment = %{jira_comment("Fine", at(1)) | author: %{name: github_token()}}
      sent = jira_item("PAY-1", comments: [comment])
      # With no text the comment is not sent, and neither is its author.
      unsent = jira_item("PAY-2", comments: [%{comment | body: nil}])

      assert Bundle.credential_warnings(sent) == [%{key: "PAY-1", field: :other, name: nil}]
      assert Bundle.credential_warnings(unsent) == []
      assert Bundle.build([sent, unsent], []).held_out == ["PAY-1"]
    end

    test "two values next to each other are never read as one credential" do
      value = String.duplicate("a1", 12)
      split = jira_item("PAY-1", labels: ["password:", value])
      whole = jira_item("PAY-2", labels: ["password: #{value}"])

      assert Bundle.credential_warnings(split) == []
      assert Bundle.build([split, whole], []).held_out == ["PAY-2"]
    end

    test "a key header in an issue with millions of characters of comments holds it out" do
      # Together the comments are longer than the pattern can be read across.
      text = "plain words " |> String.duplicate(2_700)
      comments = for minute <- 1..160, do: jira_comment(text, at(minute))
      header = Enum.join(["-----BEGIN", "PRIVATE", "KEY-----"], " ")

      item = jira_item("PAY-1", labels: [header], comments: comments)

      assert Bundle.build([item], []).held_out == ["PAY-1"]
      assert Bundle.build([%{item | labels: []}], []).held_out == []
    end

    test "an Atlassian API token holds its issue out" do
      bundle = Bundle.build([jira_item("PAY-1", body: "JIRA_TOKEN=#{atlassian_token()}")], [])

      assert bundle.held_out == ["PAY-1"]
      refute bundle.bytes =~ "ATATT3x"
    end

    test "a file whose cleaned name is a credential holds its issue out" do
      file = %{external_id: "1", url: nil, size: 3, mime_type: "text/plain", restricted?: false}
      "ghp_" <> rest = github_token()

      # The invisible character is gone from the name the file is listed under.
      item = fn name ->
        jira_item("PAY-1", attachments: [Map.put(file, :filename, name)])
      end

      assert Bundle.build([item.("ghp_\u200B#{rest}")], []).held_out == ["PAY-1"]
      assert Bundle.sent_items([item.("ghp_\u200B#{rest}")]) == []
      assert Bundle.build([item.("notes\u200B.txt"), item.(nil)], []).held_out == []
    end

    test "a credential in a part the cap would drop still holds the issue out" do
      transitions =
        for minute <- 1..1_500, do: jira_move(:todo, :in_progress, at(minute))

      # The oldest transition is the first the cap drops.
      leaky = %{hd(transitions) | to: "moved #{github_token()}"}
      item = jira_item("PAY-1", transitions: [leaky | tl(transitions)])

      assert (item |> Entry.build(true) |> Cap.fit()).dropped.transitions > 0

      bundle = Bundle.build([item], [])

      assert bundle.held_out == ["PAY-1"]
    end

    test "a credential-shaped context-only item is listed apart and never blocks coverage" do
      bundle =
        Bundle.build(
          [jira_item("PAY-1")],
          [jira_item("PAY-2", status: jira_status(:done), body: "token #{github_token()}")]
        )

      assert bundle.held_out == []
      assert bundle.context_held_out == ["PAY-2"]
      assert decoded(bundle)["context_held_out"] == ["PAY-2"]
      assert item_keys(bundle, "context_items") == []
      refute bundle.bytes =~ github_token()
    end

    test "an epic whose every issue is held out still serialises and hashes" do
      bundle =
        Bundle.build(
          [jira_item("PAY-2", body: github_token()), jira_item("PAY-1", body: atlassian_token())],
          []
        )

      assert bundle.held_out == ["PAY-1", "PAY-2"]

      assert decoded(bundle) == %{
               "version" => 1,
               "items" => [],
               "context_items" => [],
               "held_out" => ["PAY-1", "PAY-2"],
               "context_held_out" => [],
               "files" => [],
               "files_not_copied" => []
             }

      assert bundle.sha256 == Rewrite.sha256_hex(bundle.bytes)
    end
  end

  describe "build/2: the 64 KB cap per item" do
    # The design caps each item at 64 KB and cuts it by whole entries
    # (sections 12 and 17); splitting a large epic into chunks for the agent
    # is the import plugin's job (section 6A.5). So an item over the cap is
    # cut, never split, and the bundle stays one document with one hash.
    test "Bundle over the cap is chunked" do
      transitions = for minute <- 1..800, do: jira_move(:todo, :in_progress, at(minute))

      big =
        jira_item("PAY-1",
          body: String.duplicate("Long description. ", 500),
          transitions: transitions,
          fields: %{"customfield_1" => %{name: "Notes", type: "string", value: "kept"}}
        )

      bundle = Bundle.build([big, jira_item("PAY-2")], [])

      assert bundle.truncated == ["PAY-1"]
      assert [cut, small] = decoded(bundle)["items"]

      assert cut |> Jason.encode!() |> byte_size() <= Cap.cap_bytes()
      assert cut["truncated"] == true
      assert cut["dropped"]["transitions"] > 0
      assert cut["dropped"]["fields"] == []
      assert cut["fields"]["customfield_1"]["value"] == "kept"
      assert length(cut["transitions"]) + cut["dropped"]["transitions"] == 800

      # The oldest transitions go first.
      newest = transitions |> List.last() |> Map.fetch!(:at) |> DateTime.to_iso8601()
      assert List.last(cut["transitions"])["at"] == newest

      assert small["truncated"] == false
      assert small["dropped"] == %{"transitions" => 0, "fields" => [], "comments" => []}
      assert bundle.sha256 == Rewrite.sha256_hex(bundle.bytes)
    end

    test "fields go largest first once the transitions are gone, then comments oldest first" do
      item =
        jira_item("PAY-1",
          comments: [jira_comment("older", at(1), external_id: "c-1")],
          fields: %{
            "customfield_1" => %{
              name: "Big",
              type: "string",
              value: String.duplicate("a", 40_000)
            },
            "customfield_2" => %{
              name: "Bigger",
              type: "string",
              value: String.duplicate("b", 50_000)
            },
            "customfield_3" => %{name: "Small", type: "string", value: "fine"}
          }
        )

      entry = item |> Entry.build(true) |> Cap.fit()

      assert entry.dropped == %{transitions: 0, fields: ["customfield_2"], comments: []}
      assert Enum.map(entry.fields, & &1.ref) == ["customfield_1", "customfield_3"]
      assert Cap.encoded_size(entry) <= Cap.cap_bytes()

      # Parts that are never dropped can leave an entry over a tiny cap, once
      # everything droppable is gone.
      tight = item |> Entry.build(true) |> Cap.fit(100)

      assert tight.dropped.fields == ["customfield_2", "customfield_1", "customfield_3"]
      assert tight.dropped.comments == ["c-1"]
      assert Cap.encoded_size(tight) > 100
    end

    test "an entry exactly at the cap is unchanged and one byte over is cut" do
      transitions = for minute <- 1..3, do: jira_move(:todo, :in_progress, at(minute))
      entry = "PAY-1" |> jira_item(transitions: transitions) |> Entry.build(true)
      size = Cap.encoded_size(entry)

      assert Cap.fit(entry, size) == entry

      cut = Cap.fit(entry, size - 1)
      assert cut.dropped.transitions == 1
      assert Entry.truncated?(cut)
    end
  end
end
