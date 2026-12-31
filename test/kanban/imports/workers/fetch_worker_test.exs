defmodule Kanban.Imports.Workers.FetchWorkerTest do
  # Feature flags, plan enforcement and the staging limit are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import ExUnit.CaptureLog
  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_of: 1, archive_storage: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.JiraFixtures
  alias Kanban.JiraStub
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo

  @site "https://example-site.atlassian.net"
  @search "/rest/api/3/search/jql"

  # The job stores an archive of what it fetched.
  @moduletag :tmp_dir
  setup :archive_storage

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization, name: "Platform")
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    connection = connection_fixture(workspace, admin, site_url: @site)

    run =
      run_fixture(workspace, %{
        status: :fetching,
        connection_id: connection.id,
        created_by_id: admin.id,
        scope: %{"projects" => ["STRA", "STRB"], "epics" => []}
      })

    %{
      organization: organization,
      admin: admin,
      workspace: workspace,
      connection: connection,
      run: run
    }
  end

  defp token(name), do: JiraFixtures.load!(name)["nextPageToken"]

  defp staged(run) do
    StagedItem
    |> where([s], s.run_id == ^run.id)
    |> order_by([s], s.key)
    |> Repo.all()
  end

  defp perform(run, opts \\ []), do: perform_job(FetchWorker, %{run_id: run.id}, opts)

  defp searches(requests), do: for({"POST", @search, body} <- requests, do: body)

  describe "a fetch from start to finish" do
    test "stages both pages once each and moves the run to fetched", %{run: run} do
      JiraStub.stub_fetch()
      :ok = Fetch.subscribe(run.id)

      assert :ok = perform(run)

      fetched = Repo.reload!(run)
      assert fetched.status == :fetched
      assert fetched.page_token == nil
      assert fetched.error == nil

      assert fetched.progress == %{"phase" => "issues", "done" => 12, "total" => 12, "pages" => 2}

      rows = staged(run)
      assert length(rows) == 12
      assert rows |> Enum.map(& &1.external_id) |> Enum.uniq() |> length() == 12
      assert "STRA-1" in Enum.map(rows, & &1.key)
      assert "STRB-8" in Enum.map(rows, & &1.key)

      assert_receive {:import_run_updated, %{id: id, status: :fetched}} when id == run.id
    end

    test "asks for every field and the changelog, in key order, page after page", %{run: run} do
      JiraStub.stub_fetch()

      assert :ok = perform(run)

      assert [first, second] = searches(JiraStub.requests())
      refute Map.has_key?(first, "nextPageToken")
      assert first["fields"] == ["*all"]
      assert first["expand"] == "changelog"
      assert first["jql"] =~ ~r/ORDER BY key ASC\z/
      assert second["nextPageToken"] == token("search_jql_page_1")
    end

    test "every page asks for done work back to the date the run's scope holds", %{run: run} do
      scope = Map.merge(run.scope, %{"closed_work" => "recent", "closed_since" => "2026-01-15"})
      run = run |> Ecto.Changeset.change(scope: scope) |> Repo.update!()
      JiraStub.stub_fetch()

      assert :ok = perform(run)

      assert [first, second] = searches(JiraStub.requests())
      assert first["jql"] =~ ~s|resolved >= "2026-01-15"|
      assert second["jql"] == first["jql"]
    end

    test "a job run again for a fetched run does nothing", %{run: run} do
      JiraStub.stub_fetch()
      assert :ok = perform(run)
      _ = JiraStub.requests()

      assert :ok = perform(run)

      assert JiraStub.requests() == []
      assert length(staged(run)) == 12
    end

    test "stores each staged item as its normalised JSON", %{run: run} do
      JiraStub.stub_fetch()
      assert :ok = perform(run)

      [row | _rest] = staged(run)
      assert row.key == "STRA-1"
      assert row.data["external_key"] == "STRA-1"
      assert is_binary(row.status_category)
      assert row.byte_size > 0
    end

    test "stages each status change with the categories of the site's statuses", %{run: run} do
      JiraStub.stub_fetch()
      assert :ok = perform(run)

      rows = run |> staged() |> Map.new(&{&1.key, &1})

      assert status_categories(rows["STRA-2"]) == [{"todo", "in_progress"}]
      assert status_categories(rows["STRA-4"]) == [{"todo", "done"}]
      # In Review is an In Progress status in Jira, named for review.
      assert status_categories(rows["STRB-5"]) == [{"todo", "review"}]
    end

    defp status_categories(row) do
      for %{"field" => "status"} = move <- row.data["transitions"],
          do: {move["from_category"], move["to_category"]}
    end

    test "a status list that is not a list fails the fetch like the other lists", %{run: run} do
      JiraStub.stub_fetch(%{{"GET", "/rest/api/3/status"} => %{"values" => []}})

      perform(run)

      assert staged(run) == []
      refute Repo.reload!(run).status == :fetched
    end

    test "records the connection's use for the credential's idle expiry", ctx do
      JiraStub.stub_fetch()
      assert Repo.get!(Connection, ctx.connection.id).last_used_at == nil

      assert :ok = perform(ctx.run)

      assert %DateTime{} = Repo.get!(Connection, ctx.connection.id).last_used_at
    end

    test "emits one fetch span and logs neither the token nor the account", ctx do
      attach_telemetry([:kanban, :import, :fetch, :stop])
      JiraStub.stub_fetch()

      log = capture_log(fn -> assert :ok = perform(ctx.run) end)

      assert_receive {:telemetry_event, [:kanban, :import, :fetch, :stop], measurements, metadata}
      assert measurements.items == 12
      # Fields, priorities, statuses, the count and two pages.
      assert measurements.api_calls == 6
      assert measurements.rate_limited == 0
      assert metadata.outcome == :fetched
      assert metadata.source == :jira_cloud
      assert metadata.run_id == ctx.run.id

      connection = Repo.get!(Connection, ctx.connection.id)
      refute log =~ connection.api_token
      refute log =~ connection.email
      refute inspect(metadata) =~ connection.api_token
    end
  end

  describe "a retried job" do
    test "resumes from the stored page token without duplicates", %{run: run} do
      page_token = token("search_jql_page_1")

      JiraStub.stub_fetch(%{{:search, page_token} => {503, %{}}})

      assert {:error, {:http_status, 503}} = perform(run)

      stopped = Repo.reload!(run)
      assert stopped.status == :fetching
      assert stopped.page_token == page_token
      assert length(staged(run)) == 4
      _ = JiraStub.requests()

      JiraStub.stub_fetch()
      assert :ok = perform(run, attempt: 2)

      requests = JiraStub.requests()
      assert [resumed] = searches(requests)
      assert resumed["nextPageToken"] == page_token
      # The total was counted on the first attempt.
      refute Enum.any?(requests, fn {_m, path, _p} -> path =~ "approximate-count" end)

      fetched = Repo.reload!(run)
      assert fetched.status == :fetched
      assert fetched.progress["done"] == 12
      assert fetched.progress["pages"] == 2
      assert length(staged(run)) == 12
    end

    test "finishes a run whose last page committed before the job stopped", %{run: run} do
      run =
        run
        |> Ecto.Changeset.change(progress: %{"done" => 12, "total" => 12, "pages" => 2})
        |> Repo.update!()

      JiraStub.stub_fetch()

      assert :ok = perform(run)

      assert Repo.reload!(run).status == :fetched
      assert archive_of(run)
      # Only the archive was left to do, and it needs nothing from Jira.
      assert JiraStub.requests() == []
    end

    test "fails the run as jira_unavailable on its last attempt", %{run: run} do
      JiraStub.stub_fetch(%{{:search, nil} => {503, %{}}})

      assert :ok = perform(run, attempt: 10)

      failed = Repo.reload!(run)
      assert failed.status == :failed
      assert failed.error == "jira_unavailable"
    end
  end

  describe "a job that raises" do
    defp raise_on_first_page do
      JiraStub.stub_fetch(%{{:search, nil} => fn _payload -> raise "Jira stub crashed" end})
    end

    test "on its last attempt fails the run instead of leaving it fetching", %{run: run} do
      raise_on_first_page()

      assert_raise RuntimeError, fn -> perform(run, attempt: 10) end

      assert %{status: :failed, error: "jira_unavailable"} = Repo.reload!(run)
    end

    test "before its last attempt leaves the run fetching for the retry", %{run: run} do
      raise_on_first_page()

      assert_raise RuntimeError, fn -> perform(run, attempt: 3) end

      assert %{status: :fetching, error: nil} = Repo.reload!(run)
    end
  end

  describe "a job that exits or throws" do
    for {kind, crash} <- [exit: &:erlang.exit/1, throw: &:erlang.throw/1] do
      test "on its last attempt fails the run too (#{kind})", %{run: run} do
        JiraStub.stub_fetch(%{{:search, nil} => fn _payload -> unquote(crash).(:gone) end})

        # The crash still reaches Oban as it was.
        assert_raise Oban.CrashError, "** (#{unquote(kind)}) :gone", fn ->
          perform(run, attempt: 10)
        end

        assert %{status: :failed, error: "jira_unavailable"} = Repo.reload!(run)
      end
    end
  end

  describe "rate limits" do
    test "a 429 snoozes the job for Retry-After seconds", %{run: run} do
      attach_telemetry([:kanban, :import, :fetch, :stop])

      JiraStub.stub_fetch(%{{:search, nil} => :rate_limited})

      assert {:snooze, 1} = perform(run)

      assert Repo.reload!(run).status == :fetching
      assert staged(run) == []

      assert_receive {:telemetry_event, _event, %{rate_limited: 1}, %{outcome: :snoozed}}
    end

    test "fails the run as rate_limited after 20 snoozes", %{run: run} do
      JiraStub.stub_fetch(%{{:search, nil} => :rate_limited})

      assert :ok = perform(run, meta: %{"snoozed" => 20})

      failed = Repo.reload!(run)
      assert failed.status == :failed
      assert failed.error == "rate_limited"
    end
  end

  describe "a fetch that cannot go on" do
    setup do
      previous = Application.get_env(:kanban, Kanban.Imports)
      on_exit(fn -> restore_env(previous) end)
    end

    test "the staging limit fails the run and stages nothing", %{run: run} do
      Application.put_env(:kanban, Kanban.Imports, staging_limit_bytes: 1)
      JiraStub.stub_fetch()

      assert :ok = perform(run)

      failed = Repo.reload!(run)
      assert failed.status == :failed
      assert failed.error == "staging_limit"
      assert staged(run) == []
    end

    test "a refused token on a later page fails the run and purges what it staged", %{run: run} do
      page_token = token("search_jql_page_1")

      JiraStub.stub_fetch(%{{:search, page_token} => {401, %{}}})

      assert :ok = perform(run)

      failed = Repo.reload!(run)
      assert failed.status == :failed
      assert failed.error == "unauthorized"
      assert staged(run) == []
    end

    test "a query Jira refuses fails the run as invalid_query", %{run: run} do
      JiraStub.stub_fetch(%{{:search, nil} => {400, %{}}})

      assert :ok = perform(run)
      assert %{status: :failed, error: "invalid_query"} = Repo.reload!(run)
    end

    test "a connection deleted before the job fails the run", ctx do
      Repo.delete!(ctx.connection)
      JiraStub.stub_fetch()

      assert :ok = perform(ctx.run)

      assert %{status: :failed, error: "connection_missing"} = Repo.reload!(ctx.run)
      assert JiraStub.requests() == []
    end

    test "a connection deleted mid-fetch fails the run before the next page", ctx do
      [first, second] = [token("search_jql_page_1"), token("search_jql_page_2")]

      pages = %{
        nil => JiraFixtures.load!("search_jql_page_1"),
        first => JiraFixtures.load!("search_jql_page_2"),
        second => JiraFixtures.load!("search_jql_last_page")
      }

      delete_then_answer = fn _payload ->
        Repo.delete!(ctx.connection)
        pages[first]
      end

      JiraStub.stub_pages(pages, %{{:search, first} => delete_then_answer})

      assert :ok = perform(ctx.run)

      assert %{status: :failed, error: "connection_missing"} = Repo.reload!(ctx.run)
      assert staged(ctx.run) == []
      refute JiraStub.requests() |> searches() |> Enum.any?(&(&1["nextPageToken"] == second))
    end

    test "a deleted token fails the run as token_missing", ctx do
      ctx.connection |> Ecto.Changeset.change(api_token: nil) |> Repo.update!()
      JiraStub.stub_fetch()

      assert :ok = perform(ctx.run)
      assert %{status: :failed, error: "token_missing"} = Repo.reload!(ctx.run)
    end

    test "a creator who is no longer an org-admin fails the run", ctx do
      # Still a member of the workspace, so the role check is what refuses.
      workspace_member_fixture(ctx.workspace, ctx.admin, :member)

      OrganizationMember
      |> where([m], m.user_id == ^ctx.admin.id)
      |> Repo.update_all(set: [role: :member])

      JiraStub.stub_fetch()

      assert :ok = perform(ctx.run)

      assert %{status: :failed, error: "not_allowed"} = Repo.reload!(ctx.run)
      assert JiraStub.requests() == []
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "fetch"
      assert refused.metadata["run_id"] == ctx.run.id
      # The creator, who may have pressed nothing: the surface says it was a job.
      assert refused.metadata["user_id"] == ctx.admin.id
      assert refused.metadata["surface"] == "oban"
    end

    test "a creator who no longer reaches the workspace fails the run, with an audit row", ctx do
      OrganizationMember |> where([m], m.user_id == ^ctx.admin.id) |> Repo.delete_all()
      JiraStub.stub_fetch()

      assert :ok = perform(ctx.run)

      assert %{status: :failed, error: "not_allowed"} = Repo.reload!(ctx.run)
      assert JiraStub.requests() == []
      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)

      assert %{"action" => "fetch", "surface" => "oban"} = refused.metadata
      assert refused.metadata["run_id"] == ctx.run.id
      assert refused.metadata["user_id"] == ctx.admin.id
    end

    test "a run with no creator fails rather than staying fetching", ctx do
      run = ctx.run |> Ecto.Changeset.change(created_by_id: nil) |> Repo.update!()
      JiraStub.stub_fetch()

      assert :ok = perform(run)
      assert %{status: :failed, error: "not_allowed"} = Repo.reload!(run)
    end
  end

  describe "cancel" do
    test "a run cancelled before the job starts makes no request", %{run: run} do
      run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()
      JiraStub.stub_fetch()

      assert :ok = perform(run)

      assert JiraStub.requests() == []
      assert Repo.reload!(run).status == :cancelled
    end

    test "a cancel during the last page leaves the run cancelled with nothing staged", ctx do
      page_token = token("search_jql_page_1")
      admin_scope = Scope.for_user(ctx.admin)

      cancel_then_answer = fn _payload ->
        {:ok, _cancelled} = Fetch.cancel_run(admin_scope, Repo.reload!(ctx.run))
        JiraFixtures.load!("search_jql_last_page")
      end

      JiraStub.stub_fetch(%{{:search, page_token} => cancel_then_answer})

      assert :ok = perform(ctx.run)

      assert Repo.reload!(ctx.run).status == :cancelled
      assert staged(ctx.run) == []
    end
  end

  describe "issues Jira cut short" do
    test "reads every comment and the whole changelog of an issue cut short", %{run: run} do
      pages = %{nil => JiraFixtures.load!("search_jql_media_and_cut_short")}
      JiraStub.stub_pages(pages)

      assert :ok = perform(run)

      cut_short = run |> staged() |> Enum.find(&(&1.key == "STRA-29"))
      assert length(cut_short.data["comments"]) == 60

      requests = JiraStub.requests()

      assert [%{"startAt" => "0"}] =
               for({"GET", "/rest/api/3/issue/10041/comment", params} <- requests, do: params)

      changelog_starts =
        for {"GET", "/rest/api/3/issue/10041/changelog", %{"startAt" => start}} <- requests,
            do: start

      assert changelog_starts == ["0", "100"]

      # STRA-17 holds all of its comments and history, so nothing more is read.
      refute Enum.any?(requests, fn {_m, path, _p} -> path =~ "/issue/10029/" end)
    end

    test "a changelog read on its own gives its status changes categories too", %{run: run} do
      history = %{
        "id" => "1",
        "created" => "2026-12-01T10:00:00.000+0000",
        "items" => [%{"fieldId" => "status", "from" => "10000", "to" => "3"}]
      }

      changelog = %{"startAt" => 0, "isLast" => true, "values" => [history]}
      pages = %{nil => JiraFixtures.load!("search_jql_media_and_cut_short")}
      JiraStub.stub_pages(pages, %{{"GET", "/rest/api/3/issue/10041/changelog"} => changelog})

      assert :ok = perform(run)

      cut_short = run |> staged() |> Enum.find(&(&1.key == "STRA-29"))
      assert status_categories(cut_short) == [{"todo", "in_progress"}]
    end

    for {name, total, plain, restricted, restricted?} <- [
          {"every comment read, none restricted", 60, 60, [], false},
          {"200 comments missing", 700, 500, [], true},
          {"fewer comments than Jira's total", 60, 59, [], true},
          {"a restricted comment on a later page", 60, 59,
           [%{"id" => "1", "visibility" => %{"type" => "role"}, "body" => "a.png"}], true}
        ] do
      @tag total: total, plain: plain, restricted: restricted, restricted?: restricted?
      test "marks a file by the comments it read: #{name}", %{run: run} = ctx do
        recorded = JiraFixtures.load!("search_jql_media_and_cut_short")
        file = %{"id" => "77", "filename" => "a.png", "size" => 3, "mimeType" => "image/png"}

        issues =
          for %{"key" => "STRA-29"} = issue <- recorded["issues"] do
            issue
            |> put_in(["fields", "attachment"], [file])
            |> put_in(["fields", "comment", "total"], ctx.total)
          end

        plain = for n <- 1..ctx.plain, do: %{"id" => "#{100 + n}", "body" => "Fixed"}
        answer = fn _payload -> %{"total" => 1, "comments" => plain ++ ctx.restricted} end

        JiraStub.stub_pages(%{nil => %{recorded | "issues" => issues}}, %{
          {"GET", "/rest/api/3/issue/10041/comment"} => answer
        })

        assert :ok = perform(run)

        assert [%{data: %{"attachments" => [attachment]}}] = staged(run)
        assert attachment["restricted?"] == ctx.restricted?
      end
    end

    test "keeps the id of another issue's file a later restricted comment links to", %{run: run} do
      recorded = JiraFixtures.load!("search_jql_media_and_cut_short")
      issues = Enum.filter(recorded["issues"], &(&1["key"] == "STRA-29"))
      url = "https://example-site.atlassian.net/secure/attachment/555/secret.png"
      comment = %{"id" => "1", "visibility" => %{"type" => "role"}, "body" => url}

      JiraStub.stub_pages(%{nil => %{recorded | "issues" => issues}}, %{
        {"GET", "/rest/api/3/issue/10041/comment"} => fn _payload ->
          %{"total" => 1, "comments" => [comment]}
        end
      })

      assert :ok = perform(run)
      assert [%{data: %{"hidden_file_ids" => ["555"]} = data}] = staged(run)
      refute Jason.encode!(data) =~ "secret.png"
    end

    test "keeps only the newest 500 comments, and heeds an older restricted one", %{run: run} do
      url = "https://example-site.atlassian.net/secure/attachment/555/secret.png"
      oldest = %{"id" => "1", "visibility" => %{"type" => "role"}, "body" => url}
      newer = for n <- 2..501, do: %{"id" => "#{n}", "body" => "Fixed"}
      stub_comments([oldest | newer])

      assert :ok = perform(run)

      assert [%{data: %{"comments" => comments, "hidden_file_ids" => ["555"]}}] = staged(run)
      assert Enum.map(comments, & &1["external_id"]) == Enum.map(2..501, &"#{&1}")
      assert comment_starts() == ["0", "100", "200", "300", "400", "500"]
    end

    test "reads no further back than the newest 5,000 comments", %{run: run} do
      stub_comments([], 5_200)
      assert :ok = perform(run)
      assert comment_starts() == ["200"]
    end
  end

  # One issue whose comments, `total` in all, are read a page at a time.
  defp stub_comments(comments, total \\ nil) do
    total = total || length(comments)
    recorded = JiraFixtures.load!("search_jql_media_and_cut_short")

    issues =
      for %{"key" => "STRA-29"} = issue <- recorded["issues"],
          do: put_in(issue, ["fields", "comment", "total"], total)

    answer = fn %{"startAt" => start} ->
      page = Enum.slice(comments, String.to_integer(start), 100)
      %{"total" => total, "comments" => page}
    end

    JiraStub.stub_pages(%{nil => %{recorded | "issues" => issues}}, %{
      {"GET", "/rest/api/3/issue/10041/comment"} => answer
    })
  end

  defp comment_starts do
    for {"GET", "/rest/api/3/issue/10041/comment", %{"startAt" => start}} <- JiraStub.requests(),
        do: start
  end

  describe "job arguments" do
    test "carry only the run id", ctx do
      draft =
        run_fixture(ctx.workspace, %{
          connection_id: ctx.connection.id,
          created_by_id: ctx.admin.id,
          scope: %{"projects" => ["STRA"], "epics" => []}
        })

      admin_scope = Scope.for_user(ctx.admin)
      assert {:ok, %Run{status: :fetching}} = Fetch.start_fetch(admin_scope, draft)

      assert [job] = all_enqueued(worker: FetchWorker)
      assert job.args == %{"run_id" => draft.id}
      assert job.queue == "imports"
    end

    test "a job without a run id does nothing" do
      assert :ok = perform_job(FetchWorker, %{})
    end
  end

  defp restore_env(nil), do: Application.delete_env(:kanban, Kanban.Imports)
  defp restore_env(previous), do: Application.put_env(:kanban, Kanban.Imports, previous)
end
