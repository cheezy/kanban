defmodule KanbanWeb.ImportLive.PathsTest do
  # Feature flags are global application state.
  use KanbanWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures
  import KanbanWeb.PageReads

  alias Kanban.FeatureFlags
  alias Kanban.Imports.Fetch
  alias Kanban.Imports.Rewrite.Signals
  alias Kanban.Organizations
  alias Kanban.Repo
  alias KanbanWeb.ImportLive.PathsRestricted

  @specs [
    %{key: "STRA-1", kind: "epic", title: "Billing"},
    %{key: "STRA-2", epic_key: "STRA-1"},
    %{key: "STRA-3", epic_key: "STRA-1"},
    %{key: "STRA-10", kind: "epic", title: "Search"},
    %{key: "STRA-11", epic_key: "STRA-10", status_category: "in_progress"},
    %{key: "STRA-12", epic_key: "STRA-10"},
    %{key: "STRA-20", kind: "epic", status_category: "done", title: "Login"},
    %{key: "STRA-21", epic_key: "STRA-20", status_category: "done"},
    %{key: "STRA-30"},
    %{key: "STRA-31", status_category: "in_progress"}
  ]

  defp switch(conn, workspace) do
    conn
    |> post(~p"/workspace/switch", %{"workspace_id" => workspace.id})
    |> recycle()
  end

  setup %{conn: conn} do
    organization = organization_fixture()
    org_admin = user_fixture(%{name: "Ana Admin"})
    organization_member_fixture(organization, org_admin, :org_admin)
    member = user_fixture()
    organization_member_fixture(organization, member, :member)
    workspace = org_workspace_fixture(organization, name: "Platform")
    workspace_member_fixture(workspace, member, :member)

    for user <- [org_admin, member], do: :ok = FeatureFlags.enable_for_user(:jira_import, user)

    connection = connection_fixture(workspace, org_admin)

    run =
      run_fixture(workspace, %{
        status: :fetched,
        connection_id: connection.id,
        created_by_id: org_admin.id,
        scope: %{"projects" => ["STRA"], "epics" => []}
      })

    stage_items(run, @specs)

    %{conn: conn, org_admin: org_admin, member: member, workspace: workspace, run: run}
  end

  defp logged_in(ctx, user), do: ctx.conn |> log_in_user(user) |> switch(ctx.workspace)

  defp open_page(ctx) do
    {:ok, view, _html} = live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/paths")
    view
  end

  defp left(run), do: Repo.reload!(run).options["left_in_jira"] || %{}

  defp update_run(run, attrs), do: run |> Ecto.Changeset.change(attrs) |> Repo.update!()

  describe "the split" do
    test "Paths page shows the split and confirms Leave in Jira", ctx do
      view = open_page(ctx)

      assert has_element?(view, "#paths-always-rewritten", "is rewritten, not imported")
      assert has_element?(view, "#paths-always-rewritten", "exception is a sub-task of a started")
      assert has_element?(view, "#paths-provider-note", "model provider")
      assert has_element?(view, "#paths-files-note", "After Import, Stride copies the files")

      # One row per epic and the no-epic group, with counts and the action.
      assert has_element?(view, "#path-STRA-1 .path-name", "STRA-1 Billing")
      assert has_element?(view, "#path-STRA-1 .path-counts", "2 not started")
      assert has_element?(view, "#path-STRA-1 .path-action", "Rewrite")
      assert has_element?(view, "#path-STRA-10[data-path=import_and_rewrite]")

      assert has_element?(
               view,
               "#path-STRA-10 .path-action",
               "Import started work, rewrite the rest"
             )

      assert has_element?(view, "#path-STRA-20 .path-action", "Import")
      refute has_element?(view, "#leave-STRA-20")
      assert has_element?(view, "#path-no_epic-STRA .path-name", "STRA: issues with no epic")
      refute render(view) =~ "Leave out"

      # The confirmation names the not-started issues; no reason is refused.
      view |> element("#leave-STRA-1") |> render_click()
      assert has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-2")
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-3")
      refute has_element?(view, "#leave-in-jira-more")

      view |> form("#leave-in-jira-form", leave: %{reason: "   "}) |> render_submit()
      assert has_element?(view, "#leave-in-jira-error", "Say why")
      assert left(ctx.run) == %{}

      view
      |> form("#leave-in-jira-form", leave: %{reason: "Never started, out of date"})
      |> render_submit()

      refute has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#path-STRA-1[data-left=true] .path-action", "Left in Jira")
      assert has_element?(view, "#path-STRA-1 .path-left", "Never started, out of date")
      assert has_element?(view, "#path-STRA-1 .path-left", "Left by Ana Admin on")
      assert %{"STRA-1" => %{"reason" => "Never started, out of date"}} = left(ctx.run)

      # Put back until Import is pressed.
      view |> element("#put-back-STRA-1") |> render_click()
      assert has_element?(view, "#path-STRA-1 .path-action", "Rewrite")
      assert has_element?(view, "#leave-STRA-1")
      assert left(ctx.run) == %{}
    end

    test "a mixed epic left in Jira still imports its started work", ctx do
      view = open_page(ctx)

      view |> element("#leave-STRA-10") |> render_click()
      assert has_element?(view, "#leave-in-jira-issues li", "STRA-12")
      refute has_element?(view, "#leave-in-jira-issues li", "STRA-11")

      view |> form("#leave-in-jira-form", leave: %{reason: "Later"}) |> render_submit()

      assert has_element?(
               view,
               "#path-STRA-10 .path-action",
               "Import started work, leave the rest in Jira"
             )
    end

    test "Cancel closes the confirmation and saves nothing", ctx do
      view = open_page(ctx)

      view |> element("#leave-STRA-1") |> render_click()
      view |> element("#cancel-leave-in-jira") |> render_click()

      refute has_element?(view, "#leave-in-jira-modal")
      assert left(ctx.run) == %{}
    end

    test "an epic with hundreds of not-started issues lists the first and counts the rest",
         ctx do
      specs =
        [%{key: "BIG-1", kind: "epic", title: "Backlog"}] ++
          for n <- 2..301, do: %{key: "BIG-#{n}", epic_key: "BIG-1"}

      stage_items(ctx.run, specs)
      view = open_page(ctx)

      assert has_element?(view, "#path-BIG-1 .path-counts", "300 not started")
      view |> element("#leave-BIG-1") |> render_click()

      max = KanbanWeb.ImportLive.Paths.confirm_list_max()
      html = view |> element("#leave-in-jira-issues") |> render()
      assert length(Regex.scan(~r/<li/, html)) == max
      # 300 issues and the epic's own row stay in Jira.
      assert has_element?(view, "#leave-in-jira-more", "and #{301 - max} more")
    end

    test "a forged row id opens nothing", ctx do
      view = open_page(ctx)

      for group <- ["STRA-20", "STRA-99", "STRA-2"] do
        render_click(view, "confirm_leave", %{"group" => group})
        refute has_element?(view, "#leave-in-jira-modal")
      end

      assert render_submit(view, "leave", %{"leave" => %{"reason" => "x"}})
      assert left(ctx.run) == %{}
    end

    test "a hand-made leave event with a malformed reason is refused, not crashed", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      for params <- [%{"leave" => "x"}, %{"leave" => %{"reason" => %{"a" => "b"}}}, %{}] do
        render_submit(view, "leave", params)
        assert has_element?(view, "#leave-in-jira-error", "Say why")
      end

      assert left(ctx.run) == %{}
    end
  end

  describe "what a row says" do
    test "an epic closed without being done is not imported, unless all closed work is", ctx do
      cancelled = [resolution: "Won't Do"]
      done = jira_status(:done)

      stage_full_items(ctx.run, [
        jira_epic("BIG-1", done, [title: "Dropped"] ++ cancelled),
        jira_item("BIG-2", [status: done] ++ cancelled ++ jira_under("BIG-1"))
      ])

      view = open_page(ctx)
      assert has_element?(view, "#path-BIG-1 .path-action", "Not imported: closed in Jira")
      assert has_element?(view, "#path-STRA-20 .path-action", "Import")
      refute has_element?(view, "#leave-BIG-1")

      update_run(ctx.run, scope: Map.put(ctx.run.scope, "closed_work", "all"))
      view = open_page(ctx)
      refute has_element?(view, "#path-BIG-1 .path-action", "Not imported")
      assert has_element?(view, "#path-BIG-1 .path-action", "Import")
    end

    test "an epic's title that looks like a credential is hidden, also when leaving it", ctx do
      # Built at run time, so no literal token is in the source.
      token = "ghp_" <> String.duplicate("a", 20)
      stage_items(ctx.run, [%{key: "BIG-1", kind: "epic", title: "Rotate #{token}"}])

      view = open_page(ctx)
      hidden = "BIG-1 (title hidden: it looks like it holds a credential)"
      assert has_element?(view, "#path-BIG-1 .path-name", hidden)
      refute render(view) =~ token

      view |> element("#leave-BIG-1") |> render_click()
      assert has_element?(view, "#leave-in-jira-form")
      assert render(view) =~ hidden
      refute render(view) =~ token
    end
  end

  describe "the signals" do
    test "Paths page shows signals beside each row's counts", ctx do
      update_run(ctx.run, last_fetched_at: ~U[2026-12-01 12:00:00Z])

      stage_full_items(ctx.run, [
        jira_epic("BIG-1", jira_status(:todo), title: "Reports"),
        jira_item("BIG-2",
          title: "Export",
          updated_at: ~U[2026-01-01 12:00:00Z],
          parent_external_key: "BIG-1",
          parent_kind: :epic
        ),
        jira_item("BIG-3", estimate: 3, parent_external_key: "BIG-1", parent_kind: :epic),
        jira_epic("BIG-4", jira_status(:todo), title: "Complete"),
        jira_item("BIG-5",
          title: "Export!",
          body: String.duplicate("word ", 30) <> "\n\n## Acceptance criteria\n\n- Exports",
          estimate: 1,
          parent_external_key: "BIG-4",
          parent_kind: :epic
        )
      ])

      view = open_page(ctx)
      signal = &"#path-BIG-1 .path-signals [data-signal=#{&1}]"

      assert has_element?(view, "#paths-signals-note", "where the issues to rewrite are thin")
      assert has_element?(view, "#path-BIG-1 .path-signals", "Of the issues to rewrite:")

      assert has_element?(
               view,
               signal.("thin_description"),
               "2 have no description, or one under 100 characters"
             )

      assert has_element?(view, signal.("no_acceptance_criteria"), "2 have no acceptance")
      assert has_element?(view, signal.("stale"), "1 has not been updated in Jira for 180 days")
      assert has_element?(view, signal.("no_estimate"), "1 has no estimate")

      assert has_element?(
               view,
               signal.("repeated_title"),
               "1 has nearly the same title as an issue in another epic or group"
             )

      assert view |> element("#path-BIG-4 .path-signals ul") |> render() =~ "repeated_title"
      refute has_element?(view, "#path-BIG-4 [data-signal=no_estimate]")
    end

    test "an epic with nothing to rewrite, or nothing thin, shows none", ctx do
      stage_full_items(ctx.run, [
        jira_epic("BIG-1", jira_status(:todo), title: "Complete"),
        jira_item("BIG-2",
          body: String.duplicate("word ", 30) <> "\n\n- [ ] Exports",
          estimate: 1,
          parent_external_key: "BIG-1",
          parent_kind: :epic
        )
      ])

      view = open_page(ctx)

      assert has_element?(view, "#path-STRA-1 .path-signals")
      refute has_element?(view, "#path-STRA-20 .path-signals")
      refute has_element?(view, "#path-BIG-1 .path-signals")
    end

    test "they stay on a row left in Jira, and go once the choice is closed", ctx do
      view = open_page(ctx)

      view |> element("#leave-STRA-1") |> render_click()
      view |> form("#leave-in-jira-form", leave: %{reason: "Later"}) |> render_submit()

      assert has_element?(
               view,
               "#path-STRA-1[data-left=true] .path-signals",
               "Of the issues that stay in Jira:"
             )

      ctx.run |> update_run(status: :importing) |> Fetch.broadcast()

      assert has_element?(view, "#path-STRA-1")
      refute has_element?(view, ".path-signals")
      refute has_element?(view, "#paths-signals-note")
    end

    test "an epic with nothing else to rewrite shows its own, and many sub-tasks count", ctx do
      stage_full_items(ctx.run, [
        jira_epic("BIG-1", jira_status(:todo), title: "Alone"),
        jira_epic("BIG-2", jira_status(:todo), title: "Split up"),
        jira_item("BIG-3", [title: "Story"] ++ jira_under("BIG-2"))
        | for(n <- 4..8, do: jira_item("BIG-#{n}", jira_subtask_of("BIG-3")))
      ])

      view = open_page(ctx)
      alone = "#path-BIG-1 .path-signals"

      assert has_element?(view, alone, "so this is about the epic itself:")
      assert has_element?(view, "#{alone} [data-signal=thin_description]", "1 has no description")
      assert has_element?(view, "#path-BIG-2 .path-signals", "Of the issues to rewrite:")

      assert has_element?(
               view,
               "#path-BIG-2 [data-signal=many_sub_tasks]",
               "1 has 5 sub-tasks or more"
             )

      # Left in Jira, it is still about the epic itself.
      view |> element("#leave-BIG-1") |> render_click()
      view |> form("#leave-in-jira-form", leave: %{reason: "Later"}) |> render_submit()
      assert has_element?(view, "#path-BIG-1[data-left=true] .path-signals", "the epic itself:")
    end

    test "every signal is worded in every language" do
      for locale <- Gettext.known_locales(KanbanWeb.Gettext) do
        Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
          texts =
            for signal <- Signals.signals(), count <- [1, 2] do
              text = KanbanWeb.ImportLive.Paths.signal_text({signal, count})
              refute text =~ "%{", "#{locale}: #{text}"
              {signal, text}
            end

          if locale != "en" do
            for {signal, text} <- texts, do: refute(text in english(signal), "#{locale}: #{text}")
          end
        end)
      end
    end

    defp english(signal) do
      Gettext.with_locale(KanbanWeb.Gettext, "en", fn ->
        for count <- [1, 2], do: KanbanWeb.ImportLive.Paths.signal_text({signal, count})
      end)
    end
  end

  describe "restricted issues" do
    # Restricted: one more issue of the not-started epic STRA-1, the started
    # epic's STRA-13, and STRA-41, all there is of the epic STRA-40.
    defp opted_in(ctx) do
      stage_items(ctx.run, [
        %{key: "STRA-4", epic_key: "STRA-1", restricted: true},
        %{key: "STRA-13", epic_key: "STRA-10", status_category: "in_progress", restricted: true},
        %{key: "STRA-41", epic_key: "STRA-40", restricted: true}
      ])

      update_run(ctx.run, scope: Map.put(ctx.run.scope, "restricted", true))
    end

    defp rewrite_choice(run), do: Repo.reload!(run).options["restricted_rewrite"]

    test "are kept from the agent until it is let have them, and can be taken back", ctx do
      opted_in(ctx)
      view = open_page(ctx)

      assert has_element?(view, "#paths-restricted-held", "2 restricted issues that have not")
      refute has_element?(view, "#paths-restricted-allowed")
      refute has_element?(view, "#keep-restricted-out")
      assert has_element?(view, "#path-STRA-1 .path-restricted", "1 restricted issue is not sent")
      refute has_element?(view, "#path-STRA-10 .path-restricted")
      assert has_element?(view, "#path-STRA-40 .path-action", "Not imported: restricted")

      view |> element("#allow-restricted") |> render_click()
      assert has_element?(view, "#allow-restricted-warning", "text and files of 2 restricted")
      assert has_element?(view, "#allow-restricted-warning", "model provider")
      assert has_element?(view, "#allow-restricted-issues li", "STRA-4")
      assert has_element?(view, "#allow-restricted-issues li", "STRA-41")
      refute has_element?(view, "#allow-restricted-issues li", "STRA-13")
      refute has_element?(view, "#allow-restricted-more")

      view |> element("#cancel-allow-restricted") |> render_click()
      refute has_element?(view, "#allow-restricted-modal")
      assert rewrite_choice(ctx.run) == nil

      view |> element("#allow-restricted") |> render_click()
      view |> element("#confirm-allow-restricted") |> render_click()
      refute has_element?(view, "#allow-restricted-modal")
      assert render(view) =~ "Restricted issues will be rewritten."
      assert has_element?(view, "#paths-restricted[data-allowed=true]")
      assert has_element?(view, "#paths-restricted-allowed", "Ana Admin let 2")
      refute has_element?(view, "#paths-restricted-held")
      refute has_element?(view, "#allow-restricted")
      refute has_element?(view, ".path-restricted")
      assert has_element?(view, "#path-STRA-40 .path-action", "Rewrite")
      assert %{"keys" => ["STRA-4", "STRA-41"]} = rewrite_choice(ctx.run)

      view |> element("#keep-restricted-out") |> render_click()
      assert render(view) =~ "Restricted issues are kept away from the agent."
      assert has_element?(view, "#allow-restricted")
      assert rewrite_choice(ctx.run) == nil
    end

    test "one that joins after the choice is held, and can be let go to the agent too", ctx do
      opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()
      view |> element("#confirm-allow-restricted") |> render_click()

      stage_items(ctx.run, [%{key: "STRA-5", epic_key: "STRA-1", restricted: true}])
      ctx.run |> Repo.reload!() |> Fetch.broadcast()

      assert has_element?(view, "#paths-restricted-allowed", "Ana Admin let 2")
      assert has_element?(view, "#paths-restricted-held", "1 restricted issue that has not")
      assert has_element?(view, "#keep-restricted-out")

      view |> element("#allow-restricted") |> render_click()
      assert has_element?(view, "#allow-restricted-warning", "text and files of 1 restricted")
      assert has_element?(view, "#allow-restricted-issues li", "STRA-5")
      refute has_element?(view, "#allow-restricted-changed")
      view |> element("#confirm-allow-restricted") |> render_click()

      assert %{"keys" => ["STRA-4", "STRA-41", "STRA-5"]} = rewrite_choice(ctx.run)
      assert has_element?(view, "#paths-restricted-allowed", "Ana Admin let 3")
      refute has_element?(view, "#paths-restricted-held")
    end

    test "a confirmation whose list has changed saves nothing, and asks again", ctx do
      opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()

      # Without a broadcast, only confirming finds out.
      stage_items(ctx.run, [%{key: "STRA-5", epic_key: "STRA-1", restricted: true}])
      view |> element("#confirm-allow-restricted") |> render_click()

      assert rewrite_choice(ctx.run) == nil
      assert has_element?(view, "#allow-restricted-modal [role=alert]", "has changed")
      assert has_element?(view, "#allow-restricted-issues li", "STRA-5")

      # With one, the open confirmation says so before it is pressed.
      view |> element("#cancel-allow-restricted") |> render_click()
      view |> element("#allow-restricted") |> render_click()
      refute has_element?(view, "#allow-restricted-changed")
      stage_items(ctx.run, [%{key: "STRA-6", epic_key: "STRA-1", restricted: true}])
      ctx.run |> Repo.reload!() |> Fetch.broadcast()
      assert has_element?(view, "#allow-restricted-changed")
      # It stays until the dialog closes, whatever else is told.
      ctx.run |> Repo.reload!() |> Fetch.broadcast()
      assert has_element?(view, "#allow-restricted-changed")

      view |> element("#confirm-allow-restricted") |> render_click()
      refute has_element?(view, "#allow-restricted-modal")
      assert %{"keys" => ["STRA-4", "STRA-41", "STRA-5", "STRA-6"]} = rewrite_choice(ctx.run)
    end

    @tag :capture_log
    test "a choice the audit log cannot record is not saved, and says so", ctx do
      opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()
      refuse_opt_in_audit_rows()

      view |> element("#confirm-allow-restricted") |> render_click()
      refute has_element?(view, "#allow-restricted-modal")
      assert has_element?(view, "#flash-error", "could not be recorded in the audit log")
      assert rewrite_choice(ctx.run) == nil
    end

    test "are not mentioned in a run without any, and a forged event does nothing", ctx do
      view = open_page(ctx)
      refute has_element?(view, "#paths-restricted")

      for event <- ~w(confirm_restricted allow_restricted cancel_restricted) do
        render_hook(view, event, %{})
        refute has_element?(view, "#allow-restricted-modal"), event
        assert rewrite_choice(ctx.run) == nil
      end
    end

    test "are not sent by an event that skips the confirmation", ctx do
      opted_in(ctx)
      view = open_page(ctx)

      render_hook(view, "allow_restricted", %{})
      assert rewrite_choice(ctx.run) == nil
      assert has_element?(view, "#allow-restricted")
    end

    test "past the choice the section only says what was chosen", ctx do
      run = opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()
      run |> update_run(status: :importing) |> Fetch.broadcast()

      refute has_element?(view, "#allow-restricted-modal")
      assert has_element?(view, "#paths-restricted-held", "2 restricted issues")
      refute has_element?(view, "#allow-restricted")
      render_hook(view, "keep_restricted_out", %{})
      assert has_element?(view, "#paths-restricted")
    end

    test "confirming on a run that moved on without a broadcast saves nothing", ctx do
      opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()
      update_run(ctx.run, status: :cancelled)

      view |> element("#confirm-allow-restricted") |> render_click()
      assert render(view) =~ "This choice can no longer be changed."
      assert rewrite_choice(ctx.run) == nil
    end

    test "an org-admin demoted while the confirmation is open is refused", ctx do
      opted_in(ctx)
      view = open_page(ctx)
      view |> element("#allow-restricted") |> render_click()

      ctx.org_admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> element("#confirm-allow-restricted") |> render_click()
      assert assert_redirect(view, "/imports")["error"] =~ "Only an org-admin"
      assert rewrite_choice(ctx.run) == nil
    end

    test "allowed_text/1 names who chose it when that is known" do
      choice = %{by_id: 1, by_name: "Ana", at: ~U[2026-12-27 10:00:00Z], issue_count: 1}
      assert PathsRestricted.allowed_text(choice) =~ "Ana let 1 restricted issue go"

      for unknown <- [%{choice | by_name: nil}, %{choice | at: nil}] do
        text = PathsRestricted.allowed_text(unknown)
        assert text =~ "1 restricted issue goes to your team's agent"
        refute text =~ "Ana"
      end

      assert PathsRestricted.allowed_text(%{choice | issue_count: 0}) =~ "so none is sent"
    end
  end

  describe "rights and state" do
    test "a choice made elsewhere while the page loads is not missed", ctx do
      left = %{"STRA-1" => %{"reason" => "Later", "by_id" => ctx.org_admin.id, "at" => nil}}

      after_page_reads("import_staged_items", fn ->
        ctx.run |> update_run(options: %{"left_in_jira" => left}) |> Fetch.broadcast()
      end)

      view = open_page(ctx)
      assert_received {:page_read, "import_staged_items"}
      assert has_element?(view, "#path-STRA-1[data-left=true]")
    end

    # On a large run one read takes a second or more.
    test "several changes that wait are read at once, and so is the page's own", ctx do
      view = open_page(ctx)
      reads = &count_page_reads(view.pid, "import_staged_items", &1)

      once = reads.(fn -> Fetch.broadcast(ctx.run) end)
      assert once > 0

      burst =
        reads.(fn ->
          :sys.suspend(view.pid)
          for _change <- 1..5, do: Fetch.broadcast(ctx.run)
          :sys.resume(view.pid)
        end)

      assert burst == once

      left = %{"STRA-1" => %{"reason" => "Later", "by_id" => ctx.org_admin.id, "at" => nil}}
      ctx.run |> update_run(options: %{"left_in_jira" => left}) |> Fetch.broadcast()
      assert has_element?(view, "#put-back-STRA-1")

      assert reads.(fn -> view |> element("#put-back-STRA-1") |> render_click() end) == once
      assert has_element?(view, "#leave-STRA-1")
    end

    test "an org-admin demoted while the confirmation is open is refused", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      ctx.org_admin
      |> Organizations.get_membership()
      |> Ecto.Changeset.change(role: :member)
      |> Repo.update!()

      workspace_member_fixture(ctx.workspace, ctx.org_admin, :member)

      view |> form("#leave-in-jira-form", leave: %{reason: "Stale"}) |> render_submit()

      flash = assert_redirect(view, "/imports")
      assert flash["error"] =~ "Only an org-admin"
      assert left(ctx.run) == %{}
    end

    test "a run that moves on while the confirmation is open becomes read-only", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()

      moved = update_run(ctx.run, status: :importing)
      Fetch.broadcast(moved)

      refute has_element?(view, "#leave-in-jira-modal")
      assert has_element?(view, "#paths-read-only")
      refute has_element?(view, "#leave-STRA-1")
    end

    test "confirming on a run that moved on without a broadcast saves nothing", ctx do
      view = open_page(ctx)
      view |> element("#leave-STRA-1") |> render_click()
      update_run(ctx.run, status: :cancelled)

      view |> form("#leave-in-jira-form", leave: %{reason: "Stale"}) |> render_submit()

      assert render(view) =~ "This choice can no longer be changed."
      assert has_element?(view, "#paths-read-only")
      assert left(ctx.run) == %{}
    end

    test "a run that is not fetched shows its rows read-only", ctx do
      update_run(ctx.run, status: :importing)
      view = open_page(ctx)

      assert has_element?(view, "#paths-read-only")
      assert has_element?(view, "#path-STRA-1")
      refute has_element?(view, "#leave-STRA-1")
    end

    test "a member is redirected to Imports", ctx do
      conn = logged_in(ctx, ctx.member)

      assert {:ok, redirected} =
               conn |> live(~p"/imports/#{ctx.run.id}/paths") |> follow_redirect(conn, "/imports")

      assert Phoenix.Flash.get(redirected.assigns.flash, :error) ==
               "Imports are run by an org-admin of this Organization."
    end

    test "with the flag off the page redirects to the boards", ctx do
      :ok = FeatureFlags.disable_for_user(:jira_import, ctx.org_admin)

      assert {:error, {:redirect, %{to: "/boards"}}} =
               live(logged_in(ctx, ctx.org_admin), ~p"/imports/#{ctx.run.id}/paths")
    end

    test "a bad, unknown or other workspace's run id redirects to Imports", ctx do
      other_workspace = org_workspace_fixture(organization_fixture())
      foreign = run_fixture(other_workspace, %{status: :fetched})

      for id <- ["abc", "0", "999999999", "#{foreign.id}"] do
        assert {:error, {:redirect, %{to: "/imports"}}} =
                 live(logged_in(ctx, ctx.org_admin), "/imports/#{id}/paths")
      end
    end
  end
end
