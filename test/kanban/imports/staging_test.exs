defmodule Kanban.Imports.StagingTest do
  # The staging limit is global application env.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports.Item
  alias Kanban.Imports.Mapping.Overview
  alias Kanban.Imports.Planner
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Staging
  alias Kanban.Repo

  setup do
    previous = Application.get_env(:kanban, Kanban.Imports)

    on_exit(fn ->
      case previous do
        nil -> Application.delete_env(:kanban, Kanban.Imports)
        value -> Application.put_env(:kanban, Kanban.Imports, value)
      end
    end)

    workspace = org_workspace_fixture(organization_fixture())
    %{workspace: workspace, run: run_fixture(workspace, %{status: :fetching})}
  end

  defp item(external_id, overrides \\ %{}) do
    Map.merge(
      %{
        external_id: external_id,
        key: "PROJ-#{external_id}",
        issue_type: "Story",
        status_category: "indeterminate",
        epic_key: "PROJ-1",
        parent_key: nil,
        data: %{"summary" => "Issue #{external_id}", "labels" => ["a", "b"], "points" => 3}
      },
      overrides
    )
  end

  defp staged(%Run{id: run_id}) do
    StagedItem
    |> where([s], s.run_id == ^run_id)
    |> order_by([s], s.external_id)
    |> Repo.all()
  end

  defp set_limit(bytes),
    do: Application.put_env(:kanban, Kanban.Imports, staging_limit_bytes: bytes)

  defp page_bytes(items), do: items |> Enum.map(&Staging.encoded_size(&1.data)) |> Enum.sum()

  describe "upsert_page/2" do
    test "upsert_page/2 inserts a page", %{run: run} do
      page = [item("10001"), item("10002", %{parent_key: "PROJ-7", epic_key: nil})]

      assert {:ok, total} = Staging.upsert_page(run, page)
      assert total == page_bytes(page)

      assert [first, second] = staged(run)
      assert first.external_id == "10001"
      assert first.key == "PROJ-10001"
      assert first.issue_type == "Story"
      assert first.status_category == "indeterminate"
      assert first.epic_key == "PROJ-1"
      assert first.parent_key == nil
      assert first.byte_size == Staging.encoded_size(item("10001").data)
      assert second.parent_key == "PROJ-7"
      assert second.epic_key == nil

      # jsonb round-trips with string keys and the same values
      assert first.data == %{"summary" => "Issue 10001", "labels" => ["a", "b"], "points" => 3}
    end

    test "upsert_page/2 twice is idempotent", %{run: run} do
      page = [item("10001"), item("10002")]

      assert {:ok, total} = Staging.upsert_page(run, page)
      assert {:ok, ^total} = Staging.upsert_page(run, page)

      assert [_, _] = staged(run)
      assert Staging.staged_bytes(run) == total
    end

    test "a retried page replaces its rows and recounts their size", %{run: run} do
      assert {:ok, _} = Staging.upsert_page(run, [item("10001")])

      bigger = item("10001", %{key: "PROJ-99", data: %{"summary" => String.duplicate("x", 500)}})
      assert {:ok, total} = Staging.upsert_page(run, [bigger])

      assert [row] = staged(run)
      assert row.key == "PROJ-99"
      assert row.data == %{"summary" => String.duplicate("x", 500)}
      assert total == Staging.encoded_size(bigger.data)
    end

    test "an issue twice in one page is written once, the later copy winning", %{run: run} do
      page = [item("10001", %{key: "OLD-1"}), item("10001", %{key: "NEW-1"})]

      assert {:ok, total} = Staging.upsert_page(run, page)
      assert [row] = staged(run)
      assert row.key == "NEW-1"
      assert total == row.byte_size
    end

    test "keeps each run's items apart", %{workspace: workspace, run: run} do
      other = run_fixture(workspace, %{status: :fetching})

      assert {:ok, size} = Staging.upsert_page(run, [item("10001")])
      assert {:ok, ^size} = Staging.upsert_page(other, [item("10001")])

      assert [_] = staged(run)
      assert [_] = staged(other)
      assert Staging.staged_bytes(run) == size
      assert Staging.staged_bytes(other) == size
    end

    test "an empty page writes nothing and reports the run's total", %{run: run} do
      assert {:ok, 0} = Staging.upsert_page(run, [])
      assert staged(run) == []
    end

    test "a page exactly at the limit is accepted", %{run: run} do
      page = [item("10001"), item("10002")]
      set_limit(page_bytes(page))

      assert {:ok, total} = Staging.upsert_page(run, page)
      assert total == Staging.limit_bytes()
      assert [_, _] = staged(run)
    end

    test "The byte limit refuses the crossing page", %{run: run} do
      first = [item("10001")]
      second = [item("10002"), item("10003")]
      set_limit(page_bytes(first) + page_bytes(second) - 1)

      assert {:ok, first_total} = Staging.upsert_page(run, first)
      assert {:error, :staging_limit} = Staging.upsert_page(run, second)

      # the crossing page is rolled back whole; the earlier page stays
      assert [%StagedItem{external_id: "10001"}] = staged(run)
      assert Staging.staged_bytes(run) == first_total
    end

    test "a retried page is not counted twice against the limit", %{run: run} do
      page = [item("10001"), item("10002")]
      set_limit(page_bytes(page))

      assert {:ok, _} = Staging.upsert_page(run, page)
      assert {:ok, _} = Staging.upsert_page(run, page)
    end

    test "returns :not_found when the run is gone", %{run: run} do
      Repo.delete!(run)
      assert {:error, :not_found} = Staging.upsert_page(run, [item("10001")])
    end

    test "stages nothing for a run that is no longer fetching", %{run: run} do
      run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()

      assert {:error, :not_fetching} = Staging.upsert_page(run, [item("10001")])
      assert staged(run) == []
    end
  end

  describe "upsert_page/3 with a cursor" do
    test "writes the next page's token and the progress with the page", %{run: run} do
      progress = %{"done" => 1, "pages" => 1}

      assert {:ok, _bytes} =
               Staging.upsert_page(run, [item("10001")], %{
                 page_token: "tok-2",
                 progress: progress
               })

      stored = Repo.reload!(run)
      assert stored.page_token == "tok-2"
      assert stored.progress == progress
    end

    test "writes no cursor when the page is over the limit", %{run: run} do
      Application.put_env(:kanban, Kanban.Imports, staging_limit_bytes: 1)

      assert {:error, :staging_limit} =
               Staging.upsert_page(run, [item("10001")], %{page_token: "tok-2", progress: %{}})

      assert Repo.reload!(run).page_token == nil
    end

    test "writes no cursor for a run that is no longer fetching", %{run: run} do
      run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()

      assert {:error, :not_fetching} =
               Staging.upsert_page(run, [], %{page_token: "tok-2", progress: %{"done" => 9}})

      assert %{page_token: nil, progress: %{}} = Repo.reload!(run)
    end
  end

  describe "expired_runs/1 and purge_ended/0, as the daily cleanup purges by them" do
    test "purges settled runs and runs imported by the cutoff", %{workspace: workspace} do
      cutoff = ~U[2026-12-01 00:00:00Z]

      purged =
        for attrs <- [
              %{status: :failed},
              %{status: :cancelled},
              %{status: :undone},
              %{status: :imported, imported_at: cutoff},
              %{status: :imported, imported_at: DateTime.add(cutoff, -1, :day)}
            ],
            do: staged_run(workspace, attrs)

      kept =
        for attrs <- [
              %{status: :fetching},
              %{status: :fetched},
              %{status: :imported, imported_at: DateTime.add(cutoff, 1, :second)}
            ],
            do: staged_run(workspace, attrs)

      assert length(Staging.expired_runs(cutoff)) == 2
      assert cutoff |> DateTime.add(14, :day) |> Retention.purge_staging(14) == 5

      for run <- purged, do: assert(staged(run) == [])
      for run <- kept, do: assert([_row] = staged(run))
    end

    test "keeps an old run's items only while a rewrite's bundle is being built",
         %{workspace: workspace} do
      cutoff = ~U[2026-12-01 00:00:00Z]
      board = ai_optimized_board_fixture(user_fixture())
      now = DateTime.utc_now(:second)

      [building, stuck, pending, undone] =
        for {run_status, status, moved_at} <- [
              {:imported, :preparing, now},
              {:imported, :preparing, DateTime.add(now, -3, :day)},
              {:imported, :pending, now},
              {:undone, :preparing, now}
            ] do
          run = staged_run(workspace, %{status: run_status, imported_at: cutoff})
          rewrite = rewrite_fixture(run, board, %{status: status})

          Rewrite
          |> where([r], r.id == ^rewrite.id)
          |> Repo.update_all(set: [updated_at: moved_at])

          run
        end

      refute Staging.expired?(building, cutoff)
      for run <- [stuck, pending], do: assert(Staging.expired?(run, cutoff))
      assert cutoff |> DateTime.add(14, :day) |> Retention.purge_staging(14) == 3

      assert [_row] = staged(building)
      for run <- [stuck, pending, undone], do: assert(staged(run) == [])
    end
  end

  # A run in any status with one staged row, written straight to the table.
  defp staged_run(workspace, attrs) do
    run = run_fixture(workspace, attrs)
    now = DateTime.utc_now(:second)

    Repo.insert_all(StagedItem, [
      %{
        run_id: run.id,
        external_id: "1",
        data: %{},
        byte_size: 2,
        inserted_at: now,
        updated_at: now
      }
    ])

    run
  end

  describe "purge/1" do
    test "purge/1 empties the run", %{workspace: workspace, run: run} do
      other = run_fixture(workspace, %{status: :fetching})
      assert {:ok, _} = Staging.upsert_page(run, [item("10001"), item("10002")])
      assert {:ok, _} = Staging.upsert_page(other, [item("10001")])

      assert {:ok, 2} = Staging.purge(run)
      assert staged(run) == []
      assert Staging.staged_bytes(run) == 0
      assert [_] = staged(other)
    end

    test "purging an empty run deletes nothing", %{run: run} do
      assert {:ok, 0} = Staging.purge(run)
    end
  end

  describe "deleting a run" do
    test "deletes its staged items", %{run: run} do
      assert {:ok, _} = Staging.upsert_page(run, [item("10001")])
      Repo.delete!(run)
      assert staged(run) == []
    end
  end

  describe "limit_bytes/0" do
    test "defaults to 500 MB" do
      Application.delete_env(:kanban, Kanban.Imports)
      assert Staging.limit_bytes() == 500_000_000
    end

    test "reads the configured limit" do
      set_limit(1_234)
      assert Staging.limit_bytes() == 1_234
    end
  end

  describe "item_row/1" do
    test "puts the item's columns beside its JSON" do
      item = %Item{
        external_id: "10",
        external_key: "PROJ-10",
        source_type: "Bug",
        status: %{id: "3", name: "In Progress", category: :in_progress},
        parent_external_id: "1",
        parent_external_key: "PROJ-1",
        parent_kind: :epic,
        created_at: ~U[2026-10-01 09:00:00Z]
      }

      row = Staging.item_row(item)

      assert Map.delete(row, :data) == %{
               external_id: "10",
               key: "PROJ-10",
               issue_type: "Bug",
               status_category: "in_progress",
               epic_key: "PROJ-1",
               parent_key: "PROJ-1"
             }

      assert row.data["created_at"] == "2026-10-01T09:00:00Z"
      assert row.data["status"]["category"] == "in_progress"
    end

    test "a sub-task has a parent but no epic, and a missing status no category" do
      row =
        Staging.item_row(%Item{
          external_id: "11",
          external_key: "PROJ-11",
          parent_external_key: "PROJ-10",
          parent_kind: :issue
        })

      assert {row.epic_key, row.parent_key, row.status_category} == {nil, "PROJ-10", nil}
    end
  end

  describe "plan_items/1" do
    test "loads every keyed item of the run with its whole data", %{
      workspace: workspace,
      run: run
    } do
      {:ok, _} = Staging.upsert_page(run, [item("1"), item("2"), item("3", %{key: nil})])
      other = run_fixture(workspace, %{status: :fetching})
      {:ok, _} = Staging.upsert_page(other, [item("9")])

      items = Staging.plan_items(run)

      assert Enum.map(items, & &1.key) == ["PROJ-1", "PROJ-2"]
      assert Enum.all?(items, &(&1.run_id == run.id))
      assert hd(items).data == item("1").data
    end
  end

  describe "mapping_items/1" do
    test "leaves out the large parts of an issue, and lists the same mapping", %{run: run} do
      stage_full_items(run, [
        jira_item("PROJ-1",
          body: "Long",
          status: jira_status(:in_progress),
          labels: ["api"],
          comments: [jira_comment("Hello", ~U[2026-10-01 09:00:00Z])],
          links: [jira_blocks("PROJ-2")],
          transitions: [jira_move(:todo, :in_progress, ~U[2026-10-01 09:00:00Z])]
        ),
        jira_epic("PROJ-2", jira_status(:done))
      ])

      items = Staging.mapping_items(run)
      full = Staging.plan_items(run)

      assert Enum.map(items, & &1.key) == ["PROJ-1", "PROJ-2"]

      for {item, whole} <- Enum.zip(items, full) do
        left_out = Map.keys(whole.data) -- Map.keys(item.data)

        assert Enum.sort(left_out) ==
                 ~w(attachments body comments hidden_file_ids hidden_file_marks links transitions)

        assert %{item | data: nil, __meta__: nil} == %{whole | data: nil, __meta__: nil}
      end

      assert overview(run, items) == overview(run, full)
      assert overview(run, items).items == 2
    end

    defp overview(run, staged),
      do: run |> Planner.imported_items(staged) |> Overview.build(nil)
  end

  describe "map_not_started/2" do
    test "gives the function what the signals read of each not-started issue", ctx do
      stage_full_items(ctx.run, [
        jira_item("PROJ-1",
          body: "Long",
          estimate: 3,
          time_estimate_seconds: 3600,
          updated_at: ~U[2026-10-02 09:00:00Z],
          comments: [jira_comment("Hello", ~U[2026-10-01 09:00:00Z])]
        ),
        jira_item("PROJ-2"),
        jira_item("PROJ-3", status: nil)
      ])

      read = Staging.map_not_started(ctx.run, & &1)

      assert Map.keys(read) == ["PROJ-1", "PROJ-2", "PROJ-3"]

      assert read["PROJ-1"] == %{
               "body" => "Long",
               "updated_at" => "2026-10-02T09:00:00Z",
               "estimate" => 3,
               "time_estimate_seconds" => 3600
             }

      assert read["PROJ-2"] ==
               %{
                 "body" => nil,
                 "updated_at" => nil,
                 "estimate" => nil,
                 "time_estimate_seconds" => nil
               }
    end

    test "leaves out started and done issues, ones with no key and other runs'", ctx do
      stage_items(ctx.run, [
        %{key: "PROJ-1"},
        %{key: "PROJ-2", status_category: "in_progress"},
        %{key: "PROJ-3", status_category: "review"},
        %{key: "PROJ-4", status_category: "done"}
      ])

      {:ok, _} = Staging.upsert_page(ctx.run, [item("5", %{key: nil, status_category: "todo"})])
      other = run_fixture(ctx.workspace, %{status: :fetching})
      stage_items(other, [%{key: "PROJ-9"}])

      assert Staging.map_not_started(ctx.run, fn _data -> :read end) == %{"PROJ-1" => :read}
    end

    test "is empty for a run with nothing staged", %{run: run} do
      assert Staging.map_not_started(run, & &1) == %{}
    end
  end

  describe "items_data/2" do
    test "maps the named keys of the run to their whole data", ctx do
      {:ok, _} = Staging.upsert_page(ctx.run, [item("1"), item("2")])
      other = run_fixture(ctx.workspace, %{status: :fetching})
      {:ok, _} = Staging.upsert_page(other, [item("9")])

      assert Staging.items_data(ctx.run, ["PROJ-1", "PROJ-9", "PROJ-404"]) ==
               %{"PROJ-1" => item("1").data}

      assert Staging.items_data(ctx.run, []) == %{}
    end
  end

  describe "hidden_files/1" do
    test "joins the ids and marks of the run's issues, and reads none from older rows", ctx do
      stage_full_items(ctx.run, [
        jira_item("PAY-1", hidden_file_ids: ["7", "8"], hidden_file_marks: [":a"]),
        jira_item("PAY-2", hidden_file_ids: ["8"]),
        jira_item("PAY-3", hidden_file_marks: [":b"]),
        jira_item("PAY-4")
      ])

      {:ok, _} = Staging.upsert_page(ctx.run, [item("9")])
      other = run_fixture(ctx.workspace, %{status: :fetching})
      stage_full_items(other, [jira_item("PAY-1", hidden_file_ids: ["99"])])

      assert Staging.hidden_files(ctx.run) == MapSet.new(["7", "8", ":a", ":b"])
    end
  end

  describe "people_items/1" do
    test "decodes only the people each keyed item names", %{workspace: workspace, run: run} do
      at = ~U[2026-10-02 09:00:00Z]
      ana = %{account_id: "acc-ana", name: "Ana Lima", email: "ana@jira.example"}

      stage_full_items(run, [
        jira_item("PAY-1",
          assignee: ana,
          reporter: jira_person("Rui"),
          comments: [jira_comment("Hi", at)],
          transitions: [jira_move(:todo, :in_progress, at)]
        ),
        jira_item("PAY-2")
      ])

      other = run_fixture(workspace, %{status: :fetching})
      stage_full_items(other, [jira_item("PAY-9", assignee: ana)])

      assert [first, second] = Staging.people_items(run)
      assert %Item{external_key: "PAY-1", assignee: ^ana, title: nil, body: nil} = first
      assert first.reporter.name == "Rui"
      assert [%{author: %{name: "Jane Doe"}}] = first.comments
      assert [%{actor: %{name: "Sam Actor"}}] = first.transitions
      assert %Item{external_key: "PAY-2", assignee: nil, comments: [], transitions: []} = second
    end

    # The list of people would say who wrote what the archive only marks.
    test "names nobody for what a restricted comment can hide", %{run: run} do
      at = ~U[2026-10-02 09:00:00Z]
      move = jira_move(:todo, :in_progress, at)

      change = fn field, name -> %{move | field: field, actor: jira_person(name)} end

      hidden =
        for field <- ["Comment", " comment ", "Attachment", "WorklogId", "timespent"],
            do: change.(field, "Hidden")

      stage_full_items(run, [
        jira_item("PAY-1",
          comments: [
            jira_comment("Hi", at),
            jira_comment(nil, at, restricted?: true, author: jira_person("Hidden"))
          ],
          transitions: hidden ++ [move, change.("Comments count", "Ana Lima")]
        )
      ])

      assert [item] = Staging.people_items(run)
      assert Enum.map(item.comments, & &1.author.name) == ["Jane Doe"]
      assert Enum.map(item.transitions, & &1.actor.name) == ["Sam Actor", "Ana Lima"]
    end
  end

  describe "files_item/2" do
    test "decodes only the attachments of the run's issue", %{workspace: workspace, run: run} do
      file = %{external_id: "7", filename: "a.txt", size: 3, mime_type: "text/plain"}
      file = Map.merge(file, %{url: "https://acme.atlassian.net/7", restricted?: false})

      stage_full_items(run, [jira_item("PAY-1", attachments: [file], body: "Text")])

      assert %Item{external_key: "PAY-1", title: nil, body: nil, attachments: [found]} =
               Staging.files_item(run, "id-PAY-1")

      assert Map.take(found, Map.keys(file)) == file

      other = run_fixture(workspace, %{status: :fetching})
      assert Staging.files_item(other, "id-PAY-1") == nil
      assert Staging.files_item(run, "id-PAY-2") == nil
    end
  end

  describe "encoded_size/1" do
    test "is the length of the JSON encoding" do
      data = %{"summary" => "héllo"}
      assert Staging.encoded_size(data) == byte_size(Jason.encode!(data))
    end
  end
end
