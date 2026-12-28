defmodule Kanban.Imports.ReportExportTest do
  @moduledoc """
  The downloaded report of an import (`Kanban.Imports.Report.Entries` and
  `Kanban.Imports.Report.Export`), before and after the run's staging is purged.
  """
  # Feature flags are global state.
  use Kanban.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Kanban.AccountsFixtures
  import Kanban.AuditStreamFixtures, only: [destination_fixture: 2]
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.AuditStream.Cursor
  alias Kanban.AuditStream.PendingBatch
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Report
  alias Kanban.Imports.Retention
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.StagedItem
  alias Kanban.Organizations

  @site "https://example-site.atlassian.net"
  @header ~w(kind issue_key title file_name outcome reason_code reason board jira_url)
  @formula ~s|=HYPERLINK("https://evil.example","Open")|

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization)

    scope =
      admin
      |> Scope.for_user()
      |> Scope.put_organization_membership(Organizations.get_membership(admin))
      |> Scope.put_workspace(workspace)

    %{
      organization: organization,
      admin: admin,
      workspace: workspace,
      scope: scope,
      board: board_fixture(admin, %{name: "PAY (from Jira)"}),
      connection: connection_fixture(workspace, admin, %{site_url: @site})
    }
  end

  # -- helpers -------------------------------------------------------------------

  defp token, do: "ghp_" <> String.duplicate("c", 24)

  defp file(id, name, overrides \\ []) do
    Map.merge(
      %{
        external_id: id,
        filename: name,
        url: "#{@site}/rest/api/3/attachment/content/#{id}",
        size: 3,
        mime_type: "text/plain",
        author: nil,
        created_at: ~U[2026-10-01 09:00:00Z],
        restricted?: false,
        comment_external_id: nil
      },
      Map.new(overrides)
    )
  end

  defp started(key, overrides \\ []),
    do: jira_item(key, [status: jira_status(:in_progress)] ++ overrides)

  defp drop(key, reason), do: %{"key" => key, "id" => nil, "reason" => reason}

  defp imported_run(ctx, attrs \\ %{}) do
    run_fixture(
      ctx.workspace,
      Map.merge(
        %{
          status: :imported,
          imported_at: DateTime.utc_now(:second),
          created_by_id: ctx.admin.id,
          connection_id: ctx.connection.id,
          progress: %{
            "boards" => [
              %{
                "key" => "PAY",
                "status" => "written",
                "board_id" => ctx.board.id,
                "error" => nil
              },
              %{
                "key" => "OPS",
                "status" => "failed",
                "board_id" => nil,
                "error" => "invalid_row"
              }
            ]
          }
        },
        attrs
      )
    )
  end

  # A run with an issue in each outcome that has a reason, and a file of each
  # kind that must not be named.
  defp full_run(ctx) do
    run = imported_run(ctx)
    stage_full_items(run, started_items() ++ epics() ++ restricted_items())
    link_tasks(ctx, run)
    rewrites(ctx, run)
    run
  end

  defp started_items do
    [
      started("OPS-1"),
      started("PAY-1", title: @formula, attachments: [file("1", "@x.txt")]),
      started("PAY-2", attachments: [file("2", "secret-plan.txt", restricted?: true)]),
      started("PAY-3", title: "Rotate #{token()}", attachments: [file("3", "#{token()}.txt")]),
      jira_item("PAY-4",
        status: jira_status(:done),
        resolution: "Won't Do",
        resolved_at: ~U[2026-10-03 09:00:00Z]
      )
    ]
  end

  defp epics do
    held = [title: "Held text", attachments: [file("21", "held.txt")]]

    [
      jira_item("PAY-21", held ++ jira_under("PAY-20"))
      | for(key <- ~w(PAY-10 PAY-20 PAY-30), do: jira_epic(key, jira_status(:todo))) ++
          for(key <- ~w(PAY-11 PAY-12 PAY-13), do: jira_item(key, jira_under("PAY-10")))
    ]
  end

  defp restricted_items do
    files = [file("40", "layoffs.txt")]
    [jira_item("PAY-40", title: "Layoffs", restricted?: true, attachments: files)]
  end

  defp link_tasks(ctx, run) do
    column = column_fixture(ctx.board)

    for key <- ~w(PAY-1 PAY-2 PAY-3) do
      attrs = %{run_id: run.id, key: key, external_id: "id-" <> key}
      task_link_fixture(ctx.board, task_fixture(column), attrs)
    end
  end

  defp rewrites(ctx, run) do
    signed =
      rewrite_fixture(run, ctx.board, %{
        status: :signed_off,
        group_key: "PAY-10",
        coverage: %{
          "review" => %{"dropped" => [drop("PAY-11", "+1")]},
          "report" => %{"dropped" => [drop("PAY-12", "Merged, into PAY-11")]}
        }
      })

    task = ctx.board |> column_fixture() |> task_fixture()
    source_link_fixture(signed, task, %{external_id: "id-PAY-10", external_key: "PAY-10"})

    bundle = Jason.encode!(%{"items" => [], "held_out" => ["PAY-21"]})

    rewrite_fixture(run, ctx.board, %{
      status: :pending,
      group_key: "PAY-20",
      bundle_json: bundle,
      bundle_sha256: Rewrite.sha256_hex(bundle)
    })

    rewrite_fixture(run, ctx.board, %{
      status: :left_in_jira,
      group_key: "PAY-30",
      held_out_keys: [],
      left_in_jira_reason: "Vendor owns it",
      left_in_jira_by_id: ctx.admin.id,
      left_in_jira_at: DateTime.utc_now(:second)
    })
  end

  defp access(run), do: %{run: run, user: nil, workspace: nil}
  defp csv(run), do: run |> access() |> Report.download(:csv)
  defp json(run), do: run |> access() |> Report.download(:json) |> Jason.decode!()

  # The CSV as a list of maps, read the way a spreadsheet reads it.
  defp rows(run) do
    [header | rows] = run |> csv() |> parse()
    assert header == @header
    Enum.map(rows, &(header |> Enum.zip(&1) |> Map.new()))
  end

  # No cell of these reports has a line break.
  defp parse(csv), do: csv |> String.split("\r\n") |> Enum.map(&parse_line/1)

  defp parse_line(line) do
    for [cell] <- Regex.scan(~r/(?<=^|,)(?:"(?:[^"]|"")*"|[^,"]*)(?=,|$)/, line),
        do: unquoted(cell)
  end

  defp unquoted(~s(") <> rest),
    do: rest |> String.slice(0..-2//1) |> String.replace(~s(""), ~s("))

  defp unquoted(plain), do: plain

  defp row(rows, kind, key), do: Enum.find(rows, &(&1["kind"] == kind and &1["issue_key"] == key))

  # The daily cleanup, 14 days and more after the import.
  defp purge(run) do
    count = run.imported_at |> DateTime.add(15, :day) |> Retention.purge_staging(14)
    refute from(s in StagedItem, where: s.run_id == ^run.id) |> Repo.exists?()
    count
  end

  # -- the files -----------------------------------------------------------------

  test "JSON export", ctx do
    run = full_run(ctx)
    report = json(run)

    assert %{
             "schema" => "stride.jira_import_report.v1",
             "status" => "imported",
             "counted" => true,
             "restricted_issues_included" => false,
             "totals" => %{"issues" => 13, "files" => 5}
           } = report

    assert report["run_id"] == run.id
    assert {:ok, _at, 0} = DateTime.from_iso8601(report["generated_at"])

    # Every issue and file is there, and the counts are of what is there.
    assert length(report["issues"]) == 13
    assert length(report["files"]) == 5

    for {counts, entries} <- [{"issue_counts", "issues"}, {"file_counts", "files"}] do
      found = Enum.frequencies_by(report[entries], & &1["outcome"])
      assert Map.reject(report[counts], fn {_outcome, count} -> count == 0 end) == found
    end

    # The JSON holds the text as it is: nothing runs it.
    assert %{
             "title" => @formula,
             "outcome" => "imported",
             "reason_code" => nil,
             "board" => "PAY",
             "jira_url" => @site <> "/browse/PAY-1"
           } = Enum.find(report["issues"], &(&1["issue_key"] == "PAY-1"))

    assert [
             %{"key" => "PAY", "status" => "written", "board_name" => "PAY (from Jira)"},
             %{"key" => "OPS", "status" => "failed", "error" => "invalid_row"}
           ] = report["boards"]

    assert [%{"epic_key" => "PAY-30", "issue_keys" => ["PAY-30"], "reason" => "Vendor owns it"}] =
             report["left_in_jira"]

    assert report["dropped"] == [
             %{"issue_key" => "PAY-11", "reason" => "+1", "by" => "person"},
             %{"issue_key" => "PAY-12", "reason" => "Merged, into PAY-11", "by" => "agent"}
           ]

    assert report["unmatched_people"] == []
  end

  test "each issue's row says why it is where it is", ctx do
    rows = ctx |> full_run() |> rows()

    expected = %{
      "PAY-1" => {"imported", "", ""},
      "PAY-4" => {"not_written", "closed_without_being_done", ""},
      "PAY-10" => {"rewritten", "", ""},
      "PAY-11" => {"dropped", "dropped_by_person", "'+1"},
      "PAY-12" => {"dropped", "dropped_by_agent", "Merged, into PAY-11"},
      "PAY-13" => {"not_written", "not_covered_by_rewrite", ""},
      "PAY-20" => {"awaiting_review", "", ""},
      "PAY-21" => {"held_out", "credential_shaped_text", ""},
      "PAY-30" => {"left_in_jira", "left_by_person", "Vendor owns it"},
      "PAY-40" => {"restricted_not_sent", "restricted_in_jira", ""},
      "OPS-1" => {"failed", "invalid_row", ""}
    }

    for {key, outcome} <- expected do
      row = row(rows, "issue", key)
      assert {key, {row["outcome"], row["reason_code"], row["reason"]}} == {key, outcome}
      assert row["board"] == key |> String.split("-") |> hd()
    end
  end

  test "CSV export escapes formulas", ctx do
    run = full_run(ctx)
    rows = rows(run)

    assert row(rows, "issue", "PAY-1")["title"] == "'" <> @formula
    assert row(rows, "issue", "PAY-11")["reason"] == "'+1"
    assert row(rows, "file", "PAY-1")["file_name"] == "'@x.txt"

    # No cell of the file starts a formula.
    for row <- rows, {_column, cell} <- row, do: refute(cell =~ ~r/^\s*[=+\-@]/)
  end

  test "every issue and file is one CSV row, before and after the purge", ctx do
    run = full_run(ctx)
    before = rows(run)

    assert length(before) == 13 + 5
    keys = for %{"kind" => "issue", "issue_key" => key} <- before, do: key
    assert length(Enum.uniq(keys)) == 13

    assert purge(run) == 13
    kept = rows(run)

    # The files that were still to be copied never will be now.
    changed = for {was, now} <- Enum.zip(before, kept), was != now, do: {was, now}

    assert Enum.sort(for {was, now} <- changed, do: {was["issue_key"], now["outcome"]}) ==
             [{"PAY-1", "failed"}, {"PAY-3", "failed"}]

    for {was, now} <- changed do
      outcome = Map.take(now, ~w(outcome reason_code))
      assert Map.merge(was, outcome) == now
    end

    report = json(run)
    assert %{"counted" => true, "unmatched_people" => nil} = report
    assert length(report["issues"]) == 13
  end

  test "restricted, held-out and credential-shaped text is never exported", ctx do
    run = full_run(ctx)

    check = fn ->
      for body <- [csv(run), run |> json() |> inspect(limit: :infinity)],
          text <- ["ghp_", "Layoffs", "layoffs.txt", "Held text", "held.txt", "secret-plan"],
          do: refute(body =~ text, "#{text} is in the file")

      rows = rows(run)

      # The entries are there, with nothing but where the issue ended.
      for key <- ~w(PAY-3 PAY-21 PAY-40), do: assert(row(rows, "issue", key)["title"] == "")

      for key <- ~w(PAY-2 PAY-3 PAY-21 PAY-40),
          do: assert(row(rows, "file", key)["file_name"] == "")

      for key <- ~w(PAY-2 PAY-21 PAY-40), do: assert(row(rows, "file", key)["jira_url"] == "")

      assert %{"outcome" => "restricted", "reason_code" => "restricted_comment"} =
               row(rows, "file", "PAY-2")
    end

    check.()
    purge(run)
    check.()
  end

  # What became of the rewrite that held PAY-21 out, and where PAY-21 is then.
  @held_out_since %{
    "signed off" => {[status: :signed_off, coverage: %{"report" => %{}}], "not_written"},
    "dropped at sign-off" =>
      {[
         status: :signed_off,
         coverage: %{
           "review" => %{
             "dropped" => [%{"key" => "PAY-21", "id" => nil, "reason" => "Held text, again"}]
           }
         }
       ], "dropped"}
  }

  for {what, {changes, outcome}} <- @held_out_since do
    test "an issue once held out is never named, its rewrite #{what}", ctx do
      run = full_run(ctx)

      from(r in Rewrite, where: r.run_id == ^run.id and r.group_key == "PAY-20")
      |> Repo.update_all(set: unquote(Macro.escape(changes)))

      assert_never_named(run, unquote(outcome))
      purge(run)
      assert_never_named(run, unquote(outcome))
    end
  end

  # The staging is not purged while a bundle is being built from it.
  test "an issue once held out is never named, its rewrite being built again", ctx do
    run = full_run(ctx)

    from(r in Rewrite, where: r.run_id == ^run.id and r.group_key == "PAY-20")
    |> Repo.update_all(set: [status: :preparing])

    row = row(rows(run), "issue", "PAY-21")
    assert_never_named(run, row["outcome"])
  end

  test "an issue once held out is never named after Leave in Jira", ctx do
    run = full_run(ctx)
    rewrite = Repo.get_by!(Rewrite, run_id: run.id, group_key: "PAY-20")

    {:ok, _left} =
      Imports.leave_rewrite_in_jira(ctx.scope, run, rewrite.id, "Vendor owns it")

    assert_never_named(run, "left_in_jira")
    # The epic itself is not hidden, but the reason it was left can name PAY-21.
    assert %{"title" => "Issue PAY-20", "reason_code" => "left_by_person", "reason" => ""} =
             row(rows(run), "issue", "PAY-20")

    purge(run)
    assert_never_named(run, "left_in_jira")
  end

  test "an issue of a rewrite left in Jira before its held-out keys were kept is not named",
       ctx do
    run = full_run(ctx)

    from(r in Rewrite, where: r.run_id == ^run.id and r.group_key == "PAY-20")
    |> Repo.update_all(
      set: [
        status: :left_in_jira,
        bundle_json: nil,
        bundle_sha256: nil,
        left_in_jira_reason: "Vendor owns it",
        left_in_jira_by_id: ctx.admin.id,
        left_in_jira_at: DateTime.utc_now(:second)
      ]
    )

    assert_never_named(run, "left_in_jira")
  end

  test "an issue shown only for context and held out is not named either", ctx do
    run = full_run(ctx)
    bundle = Jason.encode!(%{"held_out" => ["PAY-21"], "context_held_out" => ["PAY-1"]})

    from(r in Rewrite, where: r.run_id == ^run.id and r.group_key == "PAY-20")
    |> Repo.update_all(set: [bundle_json: bundle, bundle_sha256: Rewrite.sha256_hex(bundle)])

    assert %{"outcome" => "imported", "title" => ""} = run |> rows() |> row("issue", "PAY-1")
  end

  # The board goes after its rewrites were read, at the last look at staging.
  test "an issue once held out is never named when its board goes meanwhile", ctx do
    run = full_run(ctx)
    last = staging_reads(fn -> csv(run) end)

    body =
      on_staging_read(
        fn read -> if read == last, do: Repo.delete!(ctx.board) end,
        fn -> csv(run) end
      )

    refute from(r in Rewrite, where: r.run_id == ^run.id) |> Repo.exists?()
    assert body =~ "PAY-21"
    for text <- ["Held text", "held.txt"], do: refute(body =~ text)
  end

  defp assert_never_named(run, outcome) do
    rows = rows(run)

    assert %{"outcome" => ^outcome, "title" => "", "reason" => ""} = row(rows, "issue", "PAY-21")
    assert %{"file_name" => "", "jira_url" => ""} = row(rows, "file", "PAY-21")

    body = run |> json() |> inspect(limit: :infinity)
    assert body =~ "PAY-21"
    for text <- ["Held text", "held.txt"], do: refute(body =~ text)
  end

  test "a reason is left out when it holds a credential or its epic is restricted", ctx do
    run = imported_run(ctx)

    restricted_epics =
      for key <- ~w(PAY-50 PAY-60),
          do: key |> jira_epic(jira_status(:todo)) |> Map.put(:restricted?, true)

    stage_full_items(
      run,
      restricted_epics ++
        [
          jira_epic("PAY-10", jira_status(:todo)),
          jira_item("PAY-11", jira_under("PAY-10")),
          jira_item("PAY-12", jira_under("PAY-10")),
          jira_item("PAY-51", jira_under("PAY-50")),
          jira_item("PAY-61", jira_under("PAY-60"))
        ]
    )

    rewrite_fixture(run, ctx.board, %{
      status: :signed_off,
      group_key: "PAY-10",
      coverage: %{
        "review" => %{"dropped" => [drop("PAY-11", "Uses #{token()}"), drop("PAY-12", "Old")]}
      }
    })

    rewrite_fixture(run, ctx.board, %{
      status: :signed_off,
      group_key: "PAY-60",
      coverage: %{"review" => %{"dropped" => [drop("PAY-61", "Layoffs date")]}}
    })

    rewrite_fixture(run, ctx.board, %{
      status: :left_in_jira,
      group_key: "PAY-50",
      held_out_keys: [],
      left_in_jira_reason: "Layoffs plan",
      left_in_jira_by_id: ctx.admin.id,
      left_in_jira_at: DateTime.utc_now(:second)
    })

    rows = rows(run)
    assert %{"reason_code" => "dropped_by_person", "reason" => ""} = row(rows, "issue", "PAY-11")
    assert row(rows, "issue", "PAY-12")["reason"] == "Old"
    assert %{"reason_code" => "left_by_person", "reason" => ""} = row(rows, "issue", "PAY-51")

    report = json(run)

    assert Map.new(report["dropped"], &{&1["issue_key"], &1["reason"]}) ==
             %{"PAY-11" => nil, "PAY-12" => "Old", "PAY-61" => nil}

    assert [%{"epic_key" => "PAY-50", "reason" => nil, "left_by" => name}] =
             report["left_in_jira"]

    assert is_binary(name)
    for text <- ["ghp_", "Layoffs"], do: refute(inspect(report, limit: :infinity) =~ text)
  end

  test "a restricted issue's refused file keeps its outcome after the purge", ctx do
    run = imported_run(ctx)
    refused = file("50", "layoffs.exe")

    stage_full_items(run, [
      jira_epic("PAY-20", jira_status(:todo)),
      jira_item("PAY-21", [restricted?: true, attachments: [refused]] ++ jira_under("PAY-20"))
    ])

    entry = %{
      "key" => "PAY-21",
      "url" => refused.url,
      "filename" => refused.filename,
      "reason" => "type_not_allowed"
    }

    bundle = Jason.encode!(%{"items" => [%{"key" => "PAY-21"}], "files_not_copied" => [entry]})

    rewrite_fixture(run, ctx.board, %{
      status: :pending,
      group_key: "PAY-20",
      bundle_json: bundle,
      bundle_sha256: Rewrite.sha256_hex(bundle)
    })

    before = run |> rows() |> row("file", "PAY-21")
    assert %{"file_name" => "", "reason_code" => "type_not_allowed"} = before

    purge(run)
    assert run |> rows() |> row("file", "PAY-21") == before
  end

  # The purge commits between two of the reads one report is built from.
  test "a report built while the staging goes is whole", ctx do
    run = full_run(ctx)
    reads = staging_reads(fn -> csv(run) end)
    assert reads >= 3

    # After the last read, which finds the staging still there, nothing is lost.
    for nth <- 1..(reads - 1) do
      # A board holds one task for each Jira issue.
      run = full_run(%{ctx | board: board_fixture(ctx.admin)})
      body = purging_after(run, nth, fn -> csv(run) end)

      refute from(s in StagedItem, where: s.run_id == ^run.id) |> Repo.exists?()
      assert {nth, body} == {nth, csv(run)}
    end
  end

  # How many times `fun` reads staged issues.
  defp staging_reads(fun) do
    on_staging_read(fn _nth -> :ok end, fun)
    Process.get(:staging_reads)
  end

  defp purging_after(run, nth, fun),
    do: on_staging_read(fn read -> if read == nth, do: purge(run) end, fun)

  defp on_staging_read(action, fun) do
    test = self()
    Process.put(:staging_reads, 0)

    :telemetry.attach(
      "purge-during-report",
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test and staging_read?(metadata) and !Process.get(:in_staging_read) do
          nth = Process.get(:staging_reads) + 1
          Process.put(:staging_reads, nth)
          Process.put(:in_staging_read, true)
          action.(nth)
          Process.put(:in_staging_read, false)
        end
      end,
      nil
    )

    fun.()
  after
    :telemetry.detach("purge-during-report")
  end

  defp staging_read?(%{query: query}),
    do: String.starts_with?(query, "SELECT") and query =~ ~s(FROM "import_staged_items")

  test "an issue closed without being done has no such reason when all closed work came", ctx do
    run = full_run(ctx)
    scope = %{"projects" => ["PAY"], "epics" => [], "closed_work" => "all"}
    run = run |> Ecto.Changeset.change(scope: scope) |> Repo.update!()

    assert %{"outcome" => "not_written", "reason_code" => ""} =
             run |> rows() |> row("issue", "PAY-4")
  end

  test "an issue closed without being done says so after the purge too", ctx do
    run = full_run(ctx)
    purge(run)

    assert row(rows(run), "issue", "PAY-4")["reason_code"] == "closed_without_being_done"
  end

  test "outcomes stay live after the purge", ctx do
    run = full_run(ctx)
    purge(run)
    assert row(rows(run), "issue", "PAY-20")["outcome"] == "awaiting_review"

    from(r in Rewrite, where: r.run_id == ^run.id and r.group_key == "PAY-20")
    |> Repo.update_all(set: [status: :signed_off, coverage: %{"report" => %{}}])

    assert %{"outcome" => "not_written", "reason_code" => "not_covered_by_rewrite"} =
             row(rows(run), "issue", "PAY-20")

    Repo.delete!(ctx.board)
    assert row(rows(run), "issue", "PAY-1")["outcome"] == "board_deleted"
  end

  # The rewrite goes with the board, and with it what says PAY-21 was held out.
  # A reason can name any issue it was written beside, so one hidden issue hides
  # the reasons of its whole group.
  test "a reason is left out when an issue of the same epic is not named", ctx do
    run = imported_run(ctx)

    stage_full_items(run, [
      jira_epic("PAY-10", jira_status(:todo)),
      jira_item("PAY-11", [title: "Layoffs", restricted?: true] ++ jira_under("PAY-10")),
      jira_item("PAY-12", jira_under("PAY-10")),
      jira_item("PAY-13", jira_under("PAY-10")),
      jira_epic("PAY-20", jira_status(:todo)),
      jira_item("PAY-22", jira_under("PAY-20"))
    ])

    for {epic, dropped} <- [
          {"PAY-10",
           %{
             "review" => %{"dropped" => [drop("PAY-12", "Same as Layoffs")]},
             "report" => %{"dropped" => [drop("PAY-13", "Part of Layoffs")]}
           }},
          {"PAY-20", %{"review" => %{"dropped" => [drop("PAY-22", "Old")]}}}
        ] do
      attrs = %{status: :signed_off, group_key: epic, coverage: dropped}
      rewrite_fixture(run, ctx.board, attrs)
    end

    check = fn ->
      rows = rows(run)

      # Who dropped it still stands, and another epic keeps its reasons.
      assert %{"reason_code" => "dropped_by_person", "reason" => ""} =
               row(rows, "issue", "PAY-12")

      assert %{"reason_code" => "dropped_by_agent", "reason" => ""} = row(rows, "issue", "PAY-13")
      assert row(rows, "issue", "PAY-22")["reason"] == "Old"

      report = json(run)
      refute inspect(report, limit: :infinity) =~ "Layoffs"

      assert Map.new(report["dropped"], &{&1["issue_key"], &1["reason"]}) ==
               %{"PAY-12" => nil, "PAY-13" => nil, "PAY-22" => "Old"}
    end

    check.()
    purge(run)
    check.()
  end

  test "the reason for leaving issues with no epic is left out when one is not named", ctx do
    left = fn reason ->
      %{
        "epic_key" => nil,
        "reason" => reason,
        "by_id" => ctx.admin.id,
        "at" => "2026-12-01T09:00:00Z"
      }
    end

    # Left before the import, so neither project's issues ever had a rewrite.
    run =
      imported_run(ctx, %{
        scope: %{"restricted" => true},
        options: %{
          "restricted_rewrite" => %{"by_id" => ctx.admin.id, "keys" => ["PAY-7"]},
          "left_in_jira" => %{
            "no_epic:PAY" => left.("Layoffs stay with HR"),
            "no_epic:OPS" => left.("Ops keeps it")
          }
        }
      })

    stage_full_items(run, [
      jira_item("OPS-7", []),
      jira_item("PAY-7", title: "Layoffs", restricted?: true),
      jira_item("PAY-8", [])
    ])

    check = fn ->
      rows = rows(run)

      assert %{"reason_code" => "left_by_person", "reason" => ""} = row(rows, "issue", "PAY-8")
      assert row(rows, "issue", "OPS-7")["reason"] == "Ops keeps it"

      report = json(run)
      refute inspect(report, limit: :infinity) =~ "Layoffs"

      assert Map.new(report["left_in_jira"], &{&1["issue_keys"], &1["reason"]}) ==
               %{["OPS-7"] => "Ops keeps it", ["PAY-7", "PAY-8"] => nil}
    end

    check.()
    purge(run)
    check.()
  end

  # PAY-21's rewrite went with the PAY board, and OPS-5 was in it for context.
  test "no issue of a rewrite is named after its board is deleted, on another board too", ctx do
    run = imported_run(ctx)
    file = [attachments: [file("5", "held.txt")]]

    stage_full_items(run, [
      jira_epic("PAY-20", jira_status(:todo)),
      jira_item("PAY-21", jira_under("PAY-20")),
      started("OPS-5", [title: "Held text"] ++ file ++ jira_under("PAY-20")),
      jira_item("OPS-6", title: "No epic")
    ])

    bundle = Jason.encode!(%{"items" => [], "context_held_out" => ["OPS-5"]})
    hash = Rewrite.sha256_hex(bundle)
    attrs = %{status: :pending, group_key: "PAY-20", bundle_json: bundle, bundle_sha256: hash}
    rewrite_fixture(run, ctx.board, attrs)

    check = fn ->
      rows = rows(run)
      assert %{"outcome" => "failed", "title" => ""} = row(rows, "issue", "OPS-5")
      assert %{"file_name" => "", "jira_url" => ""} = row(rows, "file", "OPS-5")
      # Its own board is not the deleted one, so no rewrite of it is missing.
      assert row(rows, "issue", "OPS-6")["title"] == "No epic"

      body = run |> json() |> inspect(limit: :infinity)
      for text <- ["Held text", "held.txt"], do: refute(body =~ text)
    end

    check.()
    Repo.delete!(ctx.board)
    check.()
    purge(run)
    check.()
  end

  # Import writes it a rewrite that never has a bundle, so nothing was held out.
  test "work left in Jira before the import keeps its titles and its reason", ctx do
    choice = %{"epic_key" => "PAY-30", "reason" => "Vendor owns it", "by_id" => ctx.admin.id}
    run = imported_run(ctx, %{options: %{"left_in_jira" => %{"PAY-30" => choice}}})

    stage_full_items(run, [
      jira_epic("PAY-30", jira_status(:todo)),
      jira_item("PAY-31", [title: "Vendor work"] ++ jira_under("PAY-30")),
      started("PAY-32", [title: "Vendor start"] ++ jira_under("PAY-30"))
    ])

    rewrite =
      %Rewrite{run_id: run.id, board_id: ctx.board.id}
      |> Rewrite.left_in_jira_changeset(%{
        group_key: "PAY-30",
        epic_external_key: "PAY-30",
        left_in_jira_reason: "Vendor owns it",
        left_in_jira_at: DateTime.utc_now(:second)
      })
      |> Repo.insert!()

    assert %{status: :left_in_jira, held_out_keys: nil} = rewrite

    check = fn ->
      rows = rows(run)

      assert %{
               "outcome" => "left_in_jira",
               "title" => "Vendor work",
               "reason" => "Vendor owns it"
             } = row(rows, "issue", "PAY-31")

      assert row(rows, "issue", "PAY-32")["title"] == "Vendor start"
      assert [%{"reason" => "Vendor owns it"}] = json(run)["left_in_jira"]
    end

    check.()
    purge(run)
    check.()
    Repo.delete!(ctx.board)
    check.()
  end

  test "an issue once held out is never named after its board is deleted", ctx do
    run = full_run(ctx)
    Repo.delete!(ctx.board)

    assert_never_named(run, "board_deleted")
    # One imported directly was never held out.
    assert row(rows(run), "issue", "PAY-1")["title"] == "'" <> @formula
    purge(run)
    assert_never_named(run, "board_deleted")
  end

  # A bundle shows its epic's started work for context, and can hold that out.
  test "no issue of a split epic is named after its board is deleted", ctx do
    run = imported_run(ctx)
    started = jira_under("PAY-20") ++ [title: "Held too", status: jira_status(:in_progress)]

    stage_full_items(run, [
      jira_epic("PAY-20", jira_status(:todo)),
      jira_item("PAY-21", jira_under("PAY-20")),
      jira_item("PAY-22", started)
    ])

    rewrite_fixture(run, ctx.board, %{status: :preparing, group_key: "PAY-20"})
    assert (run |> rows() |> row("issue", "PAY-22"))["title"] == "Held too"

    Repo.delete!(ctx.board)

    assert %{"outcome" => "board_deleted", "title" => ""} =
             run |> rows() |> row("issue", "PAY-22")
  end

  test "an empty run exports the header only", ctx do
    run = imported_run(ctx)

    assert csv(run) == Enum.join(@header, ",")

    assert %{"counted" => false, "issues" => [], "files" => [], "totals" => %{"issues" => 0}} =
             report = json(run)

    # The boards are known without the issues.
    assert length(report["boards"]) == 2
  end

  test "an issue has no address once its Jira connection was deleted", ctx do
    run = full_run(ctx)
    Repo.delete!(ctx.connection)

    assert run |> Repo.reload!() |> rows() |> row("issue", "PAY-1") |> Map.fetch!("jira_url") ==
             ""
  end

  # -- a list of any length ---------------------------------------------------------

  describe "1,000 dropped keys" do
    setup ctx do
      keys = for n <- 1_001..2_000, do: "PAY-#{n}"
      run = imported_run(ctx)
      stage_full_items(run, [jira_epic("PAY-10", jira_status(:todo))])

      stage_items(
        run,
        for(key <- keys, do: %{key: key, epic_key: "PAY-10", parent_key: "PAY-10"})
      )

      %{run: run, keys: keys, dropped: Enum.map(keys, &drop(&1, "Obsolete"))}
    end

    test "1,000-key list complete", %{run: run, keys: keys, dropped: dropped} = ctx do
      rewrite_fixture(run, ctx.board, %{
        status: :signed_off,
        group_key: "PAY-10",
        coverage: %{"review" => %{"dropped" => dropped}}
      })

      check = fn ->
        assert Enum.map(Report.build(run).dropped, & &1.key) == keys
        assert Enum.map(json(run)["dropped"], & &1["issue_key"]) == keys

        assert for(%{"outcome" => "dropped"} = row <- rows(run), do: row["issue_key"]) == keys
      end

      check.()
      assert purge(run) == 1_001
      check.()
    end

    test "Audit stream omits dropped_issues", %{run: run, keys: keys, dropped: dropped} = ctx do
      rewrite = drafted_rewrite_fixture(run, ctx.board)

      rewrite
      |> Ecto.Changeset.change(
        coverage: Map.put(rewrite.coverage, "review", %{"dropped" => dropped})
      )
      |> Repo.update!()

      {:ok, page} = Imports.rewrite_page(ctx.scope, run.id, rewrite.id)
      assert {:ok, sent_back} = Imports.send_back(ctx.scope, page.rewrite, "Cover the rest too")

      # The rewrite and the audit row keep every key.
      assert length(Repo.reload!(sent_back).coverage["review"]["dropped"]) == 1_000
      assert [event] = AuditLog.list_events([action: "import_rewrite_sent_back"], order: :asc)
      assert event.metadata["dropped_issues"] == keys

      # As the stream would send that row to the customer's own security tool. The
      # row's transaction is this test's, still open, so the horizon is above it.
      destination = destination_fixture(ctx.organization, :https)
      cursor = Repo.get!(Cursor, destination.id)
      organization = Map.take(ctx.organization, [:id, :name])
      %{rows: [[txid]]} = Repo.query!("SELECT pg_current_xact_id()::text::bigint")

      assert {:ok, batch, _attrs} =
               PendingBatch.prepare(destination, cursor, organization, horizon: txid + 1)

      assert [%{"metadata" => metadata}] =
               Enum.filter(batch.payloads, &(&1["action"] == "import_rewrite_sent_back"))

      assert metadata["dropped_count"] == 1_000
      assert metadata["rewrite_id"] == rewrite.id
      refute Map.has_key?(metadata, "dropped_issues")
      refute Jason.encode!(batch.payloads) =~ "PAY-1001"
    end
  end
end
