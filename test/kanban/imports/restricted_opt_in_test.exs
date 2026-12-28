defmodule Kanban.Imports.RestrictedOptInTest do
  @moduledoc """
  The two opt-ins for issues with a Jira security level, from the saved scope
  through the fetch, the split, Import and the bundle.

  Jira answers with the recorded page of STRB: STRB-1 is a not-started epic
  with the story STRB-2, STRB-4 a started epic with the started story STRB-5,
  the not-started STRB-6 and the done STRB-7, and STRB-8 a started bug. Here
  STRB-3 is a not-started sub-task of STRB-5. STRB-3, STRB-5, STRB-6 and
  STRB-7 are restricted.
  """

  # Feature flags are global state.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Ecto.Query
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.RunArchiveFixtures, only: [archive_storage: 1]
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.AuditLog
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.Queries
  alias Kanban.Imports.RestrictedOptIn
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.Run
  alias Kanban.Imports.StagedItem
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.FetchWorker
  alias Kanban.Imports.Workers.ImportWorker
  alias Kanban.JiraFixtures
  alias Kanban.JiraStub
  alias Kanban.Organizations

  @restricted ~w(STRB-3 STRB-5 STRB-6 STRB-7)
  @titles [
    "Add the settings row",
    "Mark a notification read",
    "Design the inbox empty state",
    "Count unread notifications"
  ]
  @event [:kanban, :audit, :import_restricted_opted_in]
  @count_path {"POST", "/rest/api/3/search/approximate-count"}

  @plain %{projects: ["STRB"], epics: [], closed_work: "all"}
  @opted_in Map.put(@plain, :restricted, true)
  @stored %{"projects" => ["STRB"], "epics" => [], "closed_work" => "all"}
  @stored_opted_in Map.put(@stored, "restricted", true)
  @restricted_jql ~s|(project in ("STRB")) AND level is not EMPTY|

  # The fetch job stores an archive of what it fetched.
  @moduletag :tmp_dir
  setup :archive_storage

  setup do
    organization = organization_fixture()
    admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, admin, :org_admin)
    second = user_fixture()
    organization_member_fixture(organization, second, :org_admin)
    workspace = org_workspace_fixture(organization)
    for user <- [admin, second], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection =
      connection_fixture(workspace, admin, site_url: "https://example-site.atlassian.net")

    run = run_fixture(workspace, %{connection_id: connection.id, created_by_id: admin.id})

    %{
      admin: admin,
      workspace: workspace,
      run: run,
      scope: page_scope(admin, workspace),
      second_scope: page_scope(second, workspace)
    }
  end

  defp page_scope(user, workspace) do
    user
    |> Scope.for_user()
    |> Scope.put_organization_membership(Organizations.get_membership(user))
    |> Scope.put_workspace(workspace)
  end

  defp demote(ctx) do
    ctx.admin
    |> Organizations.get_membership()
    |> Ecto.Changeset.change(role: :member)
    |> Repo.update!()

    workspace_member_fixture(ctx.workspace, ctx.admin, :member)
  end

  # Jira's page with the restricted issues in it, whatever the query asks, and
  # each issue passed through `change`.
  defp stub_jira(overrides \\ %{}, change \\ & &1) do
    page = JiraFixtures.load!("search_jql_last_page")
    issues = Enum.map(page["issues"], &(&1 |> under_story() |> restrict() |> change.()))
    counts = %{@count_path => &%{"count" => if(&1["jql"] == @restricted_jql, do: 4, else: 8)}}

    JiraStub.stub_pages(%{nil => %{page | "issues" => issues}}, Map.merge(counts, overrides))
  end

  defp under_story(%{"key" => "STRB-3"} = issue) do
    issue
    |> put_in(["fields", "parent", "id"], "10049")
    |> put_in(["fields", "parent", "key"], "STRB-5")
  end

  defp under_story(issue), do: issue

  defp restrict(%{"key" => key} = issue) when key in @restricted,
    do: put_in(issue, ["fields", "security"], %{"id" => "10000", "name" => "Level 1"})

  defp restrict(issue), do: issue

  # Jira shows the restricted STRB-7 inside two fields of every open issue.
  defp embed(%{"key" => key} = issue) when key not in @restricted do
    seven = %{
      "id" => "10053",
      "key" => "STRB-7",
      "fields" => %{"summary" => "Count unread notifications"}
    }

    update_in(issue, ["fields"], fn fields ->
      Map.merge(fields, %{
        "customfield_10018" => %{"hasEpicLinkFieldDependency" => false, "data" => seven},
        "customfield_10099" => [%{"key" => "STRB-7", "name" => "Count unread notifications"}]
      })
    end)
  end

  defp embed(issue), do: issue

  defp save(ctx, attrs, opts \\ []), do: Imports.save_scope(ctx.scope, ctx.run, attrs, opts)

  # Saves `attrs` as an importer who presses the button of the confirmation.
  defp confirm(ctx, attrs \\ @opted_in) do
    {:error, {:confirm_restricted, confirmation}} = save(ctx, attrs)
    {:ok, run} = save(ctx, attrs, confirmed: confirmation)
    run
  end

  defp fetch(ctx, run) do
    {:ok, fetching} = Imports.start_fetch(ctx.scope, run)
    :ok = perform_job(FetchWorker, %{run_id: fetching.id})
    %Run{status: :fetched} = Repo.reload!(fetching)
  end

  defp import_boards(ctx, run) do
    {:ok, importing} = Imports.start_import(ctx.scope, run)
    :ok = perform_job(ImportWorker, %{run_id: run.id, container_key: "STRB"})
    Repo.reload!(importing)
  end

  defp opted_in_and_fetched(ctx) do
    stub_jira()
    fetch(ctx, confirm(ctx))
  end

  # The same people and connection, with another draft.
  defp another_run(ctx) do
    attrs = %{connection_id: ctx.run.connection_id, created_by_id: ctx.admin.id}
    %{ctx | run: run_fixture(ctx.workspace, attrs)}
  end

  defp staged(run), do: stored_keys(StagedItem, run)
  defp imported(run), do: stored_keys(TaskLink, run)

  defp stored_keys(schema, run) do
    query = from r in schema, where: r.run_id == ^run.id, select: r.key, order_by: r.key
    Repo.all(query)
  end

  defp opt_ins,
    do: AuditLog.list_events([action: "import_restricted_opted_in"], order: :asc)

  defp held(run), do: summary(run).held

  defp summary(run) do
    rows = Kanban.Imports.Paths.split_rows(run, Kanban.Imports.Staging.split_items(run))
    RestrictedOptIn.summary(run, rows)
  end

  # The frozen bundle of each rewrite, by its group.
  defp bundles(run) do
    from(r in Rewrite, where: r.run_id == ^run.id)
    |> Repo.all()
    |> Map.new(&{&1.group_key, &1.bundle_json})
  end

  defp keys(bundle, list),
    do: bundle |> Jason.decode!() |> Map.fetch!(list) |> Enum.map(& &1["key"])

  describe "the import opt-in" do
    test "Skipped by default", ctx do
      stub_jira()
      assert {:ok, %Run{scope: @stored} = run} = save(ctx, @plain)
      run = fetch(ctx, run)

      jql =
        for {"POST", "/rest/api/3/search/jql", %{"jql" => jql}} <- JiraStub.requests(), do: jql

      assert jql == [~s|(project in ("STRB")) AND level is EMPTY ORDER BY key ASC|]

      # Jira gave them all the same; none is kept.
      assert staged(run) == ~w(STRB-1 STRB-2 STRB-4 STRB-8)
      assert opt_ins() == []
    end

    test "Import opt-in imports", ctx do
      run = opted_in_and_fetched(ctx)

      jql =
        for {"POST", "/rest/api/3/search/jql", %{"jql" => jql}} <- JiraStub.requests(), do: jql

      assert jql == [~s|(project in ("STRB")) ORDER BY key ASC|]
      assert staged(run) == for(n <- 1..8, do: "STRB-#{n}")

      run = import_boards(ctx, run)

      # The started story, its sub-task and the done task; STRB-6 has not
      # started, so it waits for the other opt-in.
      assert ~w(STRB-3 STRB-5 STRB-7) -- imported(run) == []
      refute "STRB-6" in imported(run)
      assert held(run) == ["STRB-6"]

      # The unrestricted epic beside it is rewritten as ever.
      assert keys(bundles(run)["STRB-1"], "items") == ~w(STRB-1 STRB-2)
    end

    test "asks before it saves, and only for a choice it has not been given", ctx do
      stub_jira()

      assert {:error, {:confirm_restricted, confirmation}} = save(ctx, @opted_in)
      assert confirmation == %{scope: @stored_opted_in, issue_count: 4}
      assert Repo.reload!(ctx.run).scope == %{}
      assert opt_ins() == []

      # An answer for one choice does not let another in.
      wider = %{@opted_in | projects: ["STRA", "STRB"]}
      assert {:error, {:confirm_restricted, _other}} = save(ctx, wider, confirmed: confirmation)
      assert Repo.reload!(ctx.run).scope == %{}

      assert {:ok, %Run{scope: @stored_opted_in}} = save(ctx, @opted_in, confirmed: confirmation)

      # The same choice again asks nothing, not even Jira; a changed one does.
      JiraStub.requests()
      assert {:ok, %Run{scope: @stored_opted_in}} = save(ctx, @opted_in)
      assert JiraStub.requests() == []
      assert {:error, {:confirm_restricted, _wider}} = save(ctx, wider)

      # Turning it off is saved at once.
      assert {:ok, %Run{scope: @stored}} = save(ctx, @plain)
      assert length(opt_ins()) == 1
    end

    test "asks again when another window has turned it off", ctx do
      stub_jira()
      opted_in = confirm(ctx)
      {:ok, _off} = save(ctx, @plain)

      assert {:error, {:confirm_restricted, _confirmation}} =
               Imports.save_scope(ctx.scope, opted_in, @opted_in)

      assert Repo.reload!(ctx.run).scope == @stored
    end

    test "saves nothing when Jira cannot count them", ctx do
      stub_jira(%{@count_path => {500, %{"errorMessages" => ["down"]}}})

      assert {:error, {:source, _reason}} = save(ctx, @opted_in)
      assert Repo.reload!(ctx.run).scope == %{}
      assert opt_ins() == []
    end

    test "is refused for a run past its draft", ctx do
      stub_jira()
      {:error, {:confirm_restricted, confirmation}} = save(ctx, @opted_in)
      ctx.run |> Ecto.Changeset.change(status: :fetching) |> Repo.update!()

      assert save(ctx, @opted_in, confirmed: confirmation) == {:error, :not_draft}
      assert opt_ins() == []
    end
  end

  describe "the rewrite opt-in" do
    test "Rewrite opt-in includes in bundle", ctx do
      run = opted_in_and_fetched(ctx)
      kept_out = import_boards(ctx, run)

      bundles = bundles(kept_out)
      refute Map.has_key?(bundles, "STRB-4")
      # STRB-2 still lists STRB-3 as its sub-task in Jira, by key alone.
      for {_group, bundle} <- bundles, title <- @titles, do: refute(bundle =~ title)
      assert {:ok, report} = Imports.run_report(ctx.scope, kept_out.id)
      assert report.restricted_not_sent == ["STRB-6"]
      assert report.restricted?

      run = ctx |> another_run() |> opted_in_and_fetched()
      assert {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])
      sent = import_boards(ctx, allowed)

      bundle = bundles(sent)["STRB-4"]
      assert keys(bundle, "items") == ["STRB-6"]
      # The started and the done one are never sent, not even as background.
      assert keys(bundle, "context_items") -- @restricted == keys(bundle, "context_items")
      for title <- @titles -- ["Design the inbox empty state"], do: refute(bundle =~ title)
      assert {:ok, %{restricted_not_sent: []}} = Imports.run_report(ctx.scope, sent.id)
    end

    test "a field that holds a restricted issue gives the agent its key, never its title", ctx do
      # Without either opt-in, and with both.
      stub_jira(%{}, &embed/1)
      {:ok, plain} = save(ctx, @plain)
      plain = import_boards(ctx, fetch(ctx, plain))

      both = another_run(ctx)
      fetched = fetch(both, confirm(both))
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, fetched, ["STRB-6"])
      both = import_boards(ctx, allowed)

      for bundle <- [bundles(plain)["STRB-1"], bundles(both)["STRB-1"], bundles(both)["STRB-4"]] do
        assert bundle =~ "customfield_10018"
        assert bundle =~ "customfield_10099"
        assert bundle =~ "STRB-7"
        refute bundle =~ "Count unread notifications"
      end
    end

    test "covers the issues it was made for, and one that joins them later is held", ctx do
      run = opted_in_and_fetched(ctx)
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])

      # As when a changed mapping makes the story STRB-5 not started.
      from(i in StagedItem, where: i.run_id == ^run.id and i.key == "STRB-5")
      |> Repo.update_all(set: [status_category: "todo"])

      assert %{held: ["STRB-3", "STRB-5"], allowed: %{issue_count: 1}} = summary(allowed)

      # Only the exact list that is held now confirms them.
      for keys <- [[], ["STRB-5"], ["STRB-3", "STRB-5", "STRB-6"]] do
        assert Imports.allow_restricted_rewrite(ctx.scope, allowed, keys) ==
                 {:error, :unconfirmed}
      end

      assert length(opt_ins()) == 2

      {:ok, both} = Imports.allow_restricted_rewrite(ctx.scope, allowed, ["STRB-5", "STRB-3"])
      assert %{held: [], allowed: %{issue_count: 3}} = summary(both)
      assert both |> RestrictedOptIn.rewrite_keys() |> Enum.sort() == ~w(STRB-3 STRB-5 STRB-6)
      assert %{metadata: %{"issue_count" => 2}} = List.last(opt_ins())

      importing = import_boards(ctx, allowed |> Repo.reload!())
      assert "STRB-5" in keys(bundles(importing)["STRB-4"], "items")
    end

    test "counts and offers only issues that are not left in Jira", ctx do
      run = opted_in_and_fetched(ctx)
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])
      {:ok, left} = Imports.leave_in_jira(ctx.scope, allowed, "STRB-4", "Later")

      assert %{held: [], allowed: %{issue_count: 0}} = summary(left)
      # Its staged issues are gone 14 days later; what was allowed is not.
      assert %{issue_count: 1} = RestrictedOptIn.summary(left, []).allowed
    end

    test "sends a group whose earlier Leave in Jira no longer shows on its row", ctx do
      left = %{"STRB-4" => %{"reason" => "Later", "by_id" => nil}}
      other = %{"STRB-1" => %{"reason" => "Not now", "by_id" => nil}}

      run =
        ctx
        |> opted_in_and_fetched()
        |> Ecto.Changeset.change(options: %{"left_in_jira" => Map.merge(left, other)})
        |> Repo.update!()

      assert held(run) == ["STRB-6"]
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])
      assert allowed.options["left_in_jira"] == other
      assert %{held: [], allowed: %{issue_count: 1}} = summary(allowed)
    end

    test "can be taken back until Import, and says who chose it", ctx do
      run = opted_in_and_fetched(ctx)
      assert summary(run) == %{held: ["STRB-6"], allowed: nil}
      Imports.subscribe_run(ctx.scope, run.id)

      assert {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])
      assert_receive {:import_run_updated, %{status: :fetched}}

      by_id = ctx.admin.id

      assert %{
               held: [],
               allowed: %{by_id: ^by_id, by_name: "Ana Admin", at: %DateTime{}, issue_count: 1}
             } = summary(allowed)

      assert {:ok, back} = Imports.keep_restricted_out(ctx.scope, allowed)
      assert_receive {:import_run_updated, %{status: :fetched}}
      assert summary(back) == %{held: ["STRB-6"], allowed: nil}
      assert {:ok, _again} = Imports.keep_restricted_out(ctx.scope, back)

      importing = back |> Ecto.Changeset.change(status: :importing) |> Repo.update!()

      assert Imports.allow_restricted_rewrite(ctx.scope, importing, ["STRB-6"]) ==
               {:error, :not_fetched}

      assert Imports.keep_restricted_out(ctx.scope, importing) == {:error, :not_fetched}
    end

    test "is not there without the import opt-in, and neither sets the other", ctx do
      stub_jira()
      {:ok, run} = save(ctx, @plain)
      run = fetch(ctx, run)

      assert Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"]) ==
               {:error, :nothing_restricted}

      # A stored rewrite choice alone lets nothing through.
      choice = %{"by_id" => ctx.admin.id, "keys" => ["STRB-6"]}
      lone = %{run | options: %{"restricted_rewrite" => choice}}
      refute RestrictedOptIn.rewrite?(lone)
      assert RestrictedOptIn.rewrite_keys(lone) == MapSet.new()
      assert %{allowed: nil} = summary(lone)

      opted_in = ctx |> another_run() |> opted_in_and_fetched()
      refute Map.has_key?(opted_in.options, "restricted_rewrite")
      refute RestrictedOptIn.rewrite?(opted_in)
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, opted_in, ["STRB-6"])
      assert allowed.scope == opted_in.scope
      assert RestrictedOptIn.rewrite?(allowed)
    end

    test "Import is not started from a preview shown before the choice", ctx do
      run = opted_in_and_fetched(ctx)
      {:ok, %{plan: plan}} = Imports.preview(ctx.scope, run.id)
      assert [%{restricted_held: ["STRB-6"]}] = plan.boards
      shown = %{plan: plan, mapping_version: run.mapping_version}
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])

      assert Imports.start_import(ctx.scope, allowed, shown: shown) == {:error, :plan_changed}
      {:ok, back} = Imports.keep_restricted_out(ctx.scope, allowed)
      assert {:ok, %Run{status: :importing}} = Imports.start_import(ctx.scope, back, shown: shown)
    end

    test "a group read again after Import follows the stored choice", ctx do
      run = opted_in_and_fetched(ctx)
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])
      sent = import_boards(ctx, allowed)
      rewrite = Repo.get_by!(Rewrite, run_id: sent.id, group_key: "STRB-4")

      assert {:ok, group} = Freeze.load(sent, rewrite)
      assert group.restricted?
      assert [%{external_key: "STRB-6"}] = Freeze.sent_items(group)
      assert Freeze.sent_items(%{group | restricted?: false}) == []

      without = %{sent | options: Map.delete(sent.options, "restricted_rewrite")}
      refute match?({:ok, %{rewrite: [_ | _]}}, Freeze.load(without, rewrite))
    end
  end

  describe "both opt-ins" do
    test "Audit row written", ctx do
      attach_telemetry(@event)
      run = opted_in_and_fetched(ctx)
      {:ok, allowed} = Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"])

      assert [import_row, rewrite_row] = opt_ins()

      for {row, count, rewrite_allowed} <- [{import_row, 4, false}, {rewrite_row, 1, true}] do
        assert row.metadata["user_id"] == ctx.admin.id
        assert row.metadata["organization_id"] == ctx.workspace.organization_id
        assert row.metadata["workspace_id"] == ctx.workspace.id
        assert row.metadata["run_id"] == run.id
        assert row.metadata["issue_count"] == count
        assert row.metadata["rewrite_allowed"] == rewrite_allowed
        # Counts and ids: no key of an issue the reader of the log cannot see.
        refute inspect(row.metadata) =~ "STRB"

        assert_receive {:telemetry_event, @event, _measurements,
                        %{issue_count: ^count, rewrite_allowed: ^rewrite_allowed}}
      end

      # Neither repeating the choice nor taking it back writes a row.
      {:ok, again} = Imports.allow_restricted_rewrite(ctx.scope, allowed, [])
      assert again.options == allowed.options
      {:ok, _back} = Imports.keep_restricted_out(ctx.scope, again)
      assert length(opt_ins()) == 2
    end

    @tag :capture_log
    test "a choice whose audit row cannot be stored is not made", ctx do
      run = opted_in_and_fetched(ctx)
      draft = another_run(ctx)
      {:error, {:confirm_restricted, confirmation}} = save(draft, @opted_in)
      refuse_opt_in_audit_rows()
      attach_telemetry(@event)

      assert save(draft, @opted_in, confirmed: confirmation) == {:error, :not_recorded}
      assert Repo.reload!(draft.run).scope == %{}

      assert Imports.allow_restricted_rewrite(ctx.scope, run, ["STRB-6"]) ==
               {:error, :not_recorded}

      refute Map.has_key?(Repo.reload!(run).options, "restricted_rewrite")
      refute_received {:telemetry_event, @event, _measurements, _metadata}
    end

    test "Change the Rights: demoted between opt-in and Fetch", ctx do
      stub_jira()
      run = confirm(ctx)
      demote(ctx)

      assert Imports.start_fetch(ctx.scope, run) == {:error, :forbidden}
      assert %Run{status: :draft} = Repo.reload!(run)
      refute_enqueued(worker: FetchWorker)

      assert [refused] = AuditLog.list_events([action: "import_action_refused"], order: :asc)
      assert refused.metadata["action"] == "fetch"

      # The choice is the run's, so another org-admin can go on with it.
      assert {:ok, %Run{status: :fetching}} = Imports.start_fetch(ctx.second_scope, run)
    end

    test "someone demoted before confirming either is refused", ctx do
      stub_jira()
      {:error, {:confirm_restricted, confirmation}} = save(ctx, @opted_in)
      demote(ctx)

      assert save(ctx, @opted_in, confirmed: confirmation) == {:error, :forbidden}
      assert Repo.reload!(ctx.run).scope == %{}

      fetched =
        run_fixture(ctx.workspace, %{status: :fetched, scope: @stored_opted_in, options: %{}})

      stage_full_items(fetched, [jira_item("STRB-6", restricted?: true)])

      assert Imports.allow_restricted_rewrite(ctx.scope, fetched, ["STRB-6"]) ==
               {:error, :forbidden}

      assert Imports.keep_restricted_out(ctx.scope, fetched) == {:error, :forbidden}
      assert Repo.reload!(fetched).options == %{}
      assert opt_ins() == []
    end

    test "creating a run cannot make either choice", ctx do
      attrs = %{
        connection_id: ctx.run.connection_id,
        scope: @stored_opted_in,
        options: %{"restricted_rewrite" => %{"by_id" => 1}, "link_only" => true}
      }

      assert {:ok, run} = Imports.create_run(ctx.scope, attrs)
      assert run.scope == @stored
      refute Map.has_key?(run.options, "restricted_rewrite")
      assert run.options["link_only"]

      atoms = %{attrs | scope: %{restricted: true}, options: %{restricted_rewrite: %{}}}
      assert {:ok, %Run{scope: scope, options: options}} = Imports.create_run(ctx.scope, atoms)
      assert {scope, options} == {%{}, %{}}
    end
  end

  describe "Queries.update_draft_run/2" do
    test "gives the function the stored run, and changes only a draft", ctx do
      ctx.run |> Ecto.Changeset.change(scope: @stored) |> Repo.update!()
      change = fn run -> {:ok, [scope: Map.put(run.scope, "closed_work", "none")]} end

      assert {:ok, %Run{scope: scope}} = Queries.update_draft_run(ctx.run, change)
      assert scope == %{@stored | "closed_work" => "none"}
      assert Queries.update_draft_run(ctx.run, fn _run -> {:error, :no} end) == {:error, :no}

      ctx.run |> Ecto.Changeset.change(status: :cancelled) |> Repo.update!()
      assert Queries.update_draft_run(ctx.run, change) == {:error, :not_draft}
    end
  end
end
