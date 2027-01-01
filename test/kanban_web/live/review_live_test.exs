defmodule KanbanWeb.ReviewLiveTest do
  @moduledoc """
  Integration tests for `KanbanWeb.ReviewLive` — the workspace-level
  Review Queue view at `/review`.
  """
  use KanbanWeb.ConnCase

  import Phoenix.LiveViewTest
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Tasks

  # Sets the task's `updated_at` to `seconds_ago` in the past. Used by the
  # subtitle-age tests — `updated_at` is the field `Reviews.queue_stats/1`
  # consults for `oldest_age_minutes`.
  defp backdate_waiting_since!(task, seconds_ago) do
    import Ecto.Query

    backdated =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(seconds_ago, :second)
      |> NaiveDateTime.truncate(:second)

    requested = DateTime.from_naive!(backdated, "Etc/UTC")

    # The queue ages a task from review_requested_at (Reviews.waiting_since/1);
    # updated_at moves with it so the fallback agrees.
    {1, _} =
      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Kanban.Repo.update_all(set: [updated_at: backdated, review_requested_at: requested])

    %{task | updated_at: backdated, review_requested_at: requested}
  end

  defp pending_task!(column, attrs) do
    base = %{
      needs_review: true,
      completed_at: DateTime.utc_now() |> DateTime.truncate(:second),
      completed_by_agent: "Claude",
      acceptance_criteria: "First criterion\nSecond criterion",
      actual_files_changed: "lib/a.ex, lib/b.ex"
    }

    {:ok, task} =
      column
      |> task_fixture()
      |> Tasks.update_task(Map.merge(base, attrs))

    task
  end

  # Builds `changed_files` diff entries for the given paths so the diff panel
  # renders clickable file rows. A task with `actual_files_changed` but an
  # empty `changed_files` now renders the diff-missing banner (W1659) instead
  # of a blind file list, so panel-interaction tests must carry real diff data.
  defp with_diffs(paths) do
    Enum.map(paths, fn path -> %{"path" => path, "diff" => "+ added line\n"} end)
  end

  defp setup_review_column(user) do
    board = board_fixture(user)
    review_column = column_fixture(board, %{name: "Review", position: 1})
    _doing = column_fixture(board, %{name: "Doing", position: 2})
    _done = column_fixture(board, %{name: "Done", position: 3})
    %{board: board, column: review_column}
  end

  # Opens the request-changes form, then decides the task elsewhere so the
  # next submit is refused and the form re-renders the typed notes.
  defp open_form_then_decide_elsewhere!(conn, user, identifier) do
    %{column: column} = setup_review_column(user)
    task = pending_task!(column, %{identifier: identifier})

    {:ok, view, _html} = live(conn, ~p"/review")

    view
    |> element("[data-review-detail-header-request-changes]")
    |> render_click()

    task |> Ecto.Changeset.change(review_status: :approved) |> Kanban.Repo.update!()

    view
  end

  # The agent sends the task for review again behind an open page: a later
  # submission time and a new title, with nothing told to the page.
  defp resubmit!(task) do
    import Ecto.Query

    at = DateTime.add(task.review_requested_at || DateTime.utc_now(:second), 1, :second)

    {1, _} =
      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Kanban.Repo.update_all(set: [review_requested_at: at, title: "The second submission"])

    :ok
  end

  defp click_request_changes(view),
    do: view |> element("[data-review-detail-header-request-changes]") |> render_click()

  defp submit_notes(view, notes) do
    view
    |> form("[data-review-request-changes-form]", review: %{notes: notes})
    |> render_submit()
  end

  describe "unauthenticated access" do
    test "redirects to the log-in page when the user is not signed in", %{conn: conn} do
      assert {:error, {:redirect, %{to: redirect_to}}} = live(conn, ~p"/review")
      assert redirect_to =~ "/users/log-in"
    end
  end

  describe "mount and route" do
    setup [:register_and_log_in_user]

    test "authenticated user with a pending task sees queue list and detail panel",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W777", title: "Wire the thing"})

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-header"
      assert html =~ "Review queue"
      assert html =~ "Workspace"
      assert html =~ "data-review-queue-rail"
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert html =~ "Wire the thing"
      assert html =~ "data-review-detail-header"
      assert html =~ "W777"

      # W1395: the page header wraps so the nowrap "Avg time to review" stat
      # drops below the title instead of overflowing the row at 375px.
      assert html =~ "display: flex; flex-wrap: wrap; align-items: flex-start"
    end

    test "empty queue renders the inbox-zero empty state and no detail panel",
         %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-queue-empty"
      assert html =~ "Inbox zero"
      assert html =~ "data-review-detail-empty"
      refute html =~ "data-review-detail-header"
    end

    test "uses :review as the active side-nav and shows 'Review queue' breadcrumb",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/review")
      html = render(view)
      assert html =~ "Review queue"
      assert html =~ "Workspace"
    end

    test "subtitle reflects queue count and distinct agents", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{completed_by_agent: "Claude"})
      pending_task!(column, %{completed_by_agent: "Codex"})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-header-subtitle"
      assert html =~ "2 tasks from 2 agents waiting on you"
    end
  end

  describe "?task= selects a task on mount (W2801)" do
    setup [:register_and_log_in_user]

    # The iOS app's Approve on tablet or web opens /review?task=ID for a
    # change too large to approve on a phone.
    test "starts on the named task instead of the oldest", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      first = pending_task!(column, %{identifier: "W101"})
      second = pending_task!(column, %{identifier: "W102"})
      _ = backdate_waiting_since!(first, -60)

      {:ok, view, _html} = live(conn, ~p"/review?task=#{second.id}")

      assert view |> element("[data-review-detail-header]") |> render() =~ "W102"
    end

    test "starts on the oldest when the named task is not in the queue",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      first = pending_task!(column, %{identifier: "W101"})
      _second = pending_task!(column, %{identifier: "W102"})
      _ = backdate_waiting_since!(first, -60)

      for task <- ["999999999", "not-a-task", ""] do
        {:ok, view, _html} = live(conn, ~p"/review?task=#{task}")

        assert view |> element("[data-review-detail-header]") |> render() =~ "W101"
      end
    end

    test "ignores a task param that is not a string", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      first = pending_task!(column, %{identifier: "W101"})
      _second = pending_task!(column, %{identifier: "W102"})
      _ = backdate_waiting_since!(first, -60)

      {:ok, view, _html} = live(conn, "/review?task[id]=1")

      assert view |> element("[data-review-detail-header]") |> render() =~ "W101"
    end
  end

  describe "select_item event" do
    setup [:register_and_log_in_user]

    test "clicking a queue row updates the detail panel to that task",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _first = pending_task!(column, %{identifier: "W101"})
      second = pending_task!(column, %{identifier: "W102"})

      {:ok, view, _html} = live(conn, ~p"/review")

      html =
        view
        |> element("[data-review-queue-item-id=\"#{second.id}\"]")
        |> render_click()

      assert html =~ "W102"
      assert html =~ "data-review-detail-header"
    end
  end

  # W2991: an Organization that refuses code diffs stores none, so the review
  # view explains the absence instead of reporting a lost upload.
  describe "an Organization that refuses code diffs" do
    setup [:register_and_log_in_user]

    setup %{user: user} do
      org = Kanban.OrganizationsFixtures.organization_fixture()
      Kanban.OrganizationsFixtures.organization_member_fixture(org, user, :org_admin)
      %{board: board, column: column} = setup_review_column(user)
      move_board_to_organization(board, org)
      %{column: column}
    end

    test "The review view explains diffs are turned off", %{
      conn: conn,
      user: user,
      column: column
    } do
      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      _task = pending_task!(column, %{actual_files_changed: "lib/legacy.ex"})

      {:ok, view, _html} = live(conn, ~p"/review")

      assert has_element?(
               view,
               "[data-review-diffs-refused]",
               "Your Organization has turned off code diffs"
             )

      refute has_element?(view, "[data-review-diff-missing]")
      refute has_element?(view, "[data-review-diff-refetch]")
    end

    test "shows the diff panel while the policy is off", %{conn: conn, column: column} do
      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex",
          changed_files: with_diffs(["lib/foo.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      refute has_element?(view, "[data-review-diffs-refused]")
      assert has_element?(view, ~s([data-review-diff-panel-file-path="lib/foo.ex"]))
    end

    test "a view opened before the policy is turned on never shows the deleted diff", %{
      conn: conn,
      user: user,
      column: column
    } do
      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex",
          changed_files: [%{"path" => "lib/foo.ex", "diff" => "+ secret_marker\n"}]
        })

      {:ok, view, _html} = live(conn, ~p"/review")
      assert has_element?(view, ~s([data-review-diff-panel-file-path="lib/foo.ex"]))

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      html = render_click(view, "select_changed_file", %{"path" => "lib/foo.ex"})

      refute html =~ "secret_marker"
      assert has_element?(view, "[data-review-diffs-refused]")
    end

    test "a view opened before the policy is turned on and off never shows the deleted diff", %{
      conn: conn,
      user: user,
      column: column
    } do
      task =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex",
          changed_files: [%{"path" => "lib/foo.ex", "diff" => "+ secret_marker\n"}]
        })

      _ = backdate_waiting_since!(task, -60)

      {:ok, view, _html} = live(conn, ~p"/review")
      assert has_element?(view, ~s([data-review-diff-panel-file-path="lib/foo.ex"]))

      for value <- ["true", "false"] do
        {:ok, _} =
          Kanban.Organizations.SecurityPolicies.update_policy(user, %{
            "refuse_code_diffs" => value
          })
      end

      html = render_click(view, "select_changed_file", %{"path" => "lib/foo.ex"})

      refute html =~ "secret_marker"
      assert has_element?(view, "[data-review-diff-removed-by-policy]")
    end

    test "re-fetching after the policy is turned on explains it instead of a lost upload", %{
      conn: conn,
      user: user,
      column: column
    } do
      _task = pending_task!(column, %{actual_files_changed: "lib/foo.ex"})

      {:ok, view, _html} = live(conn, ~p"/review")
      assert has_element?(view, "[data-review-diff-missing]")

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      html = render_click(view, "refetch_diff", %{})

      assert html =~ "Diff reloaded."
      refute html =~ "has not been re-uploaded yet"
      assert has_element?(view, "[data-review-diffs-refused]")
      refute has_element?(view, "[data-review-diff-missing]")
    end

    test "a diff the policy deleted is not called lost once the policy is off again", %{
      conn: conn,
      user: user,
      column: column
    } do
      task =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex",
          changed_files: with_diffs(["lib/foo.ex"])
        })

      # Entered Review before the policy deleted its diff.
      _ = backdate_waiting_since!(task, -60)

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{
          "refuse_code_diffs" => "false"
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      assert has_element?(
               view,
               "[data-review-diff-removed-by-policy]",
               "Stride deleted this diff when your Organization turned off code diffs"
             )

      refute has_element?(view, "[data-review-diff-missing]")
      refute has_element?(view, "[data-review-diffs-refused]")
    end

    test "a diff lost after the policy deleted others is still reported lost", %{
      conn: conn,
      user: user,
      column: column
    } do
      other =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex",
          changed_files: with_diffs(["lib/foo.ex"])
        })

      _ = backdate_waiting_since!(other, -120)

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{"refuse_code_diffs" => "true"})

      {:ok, _} =
        Kanban.Organizations.SecurityPolicies.update_policy(user, %{
          "refuse_code_diffs" => "false"
        })

      lost = pending_task!(column, %{identifier: "W909", actual_files_changed: "lib/bar.ex"})
      # Entered Review after the policy deleted the other task's diff.
      _ = backdate_waiting_since!(lost, 60)

      {:ok, view, _html} = live(conn, ~p"/review?task=#{lost.id}")

      assert has_element?(view, "[data-review-diff-missing]")
      refute has_element?(view, "[data-review-diff-removed-by-policy]")
    end
  end

  describe "review diff panel — end-to-end click → render → close flow" do
    setup [:register_and_log_in_user]

    setup do
      ref = make_ref()
      test_pid = self()

      :telemetry.attach_many(
        "diff-panel-e2e-#{inspect(ref)}",
        [
          [:kanban, :review_diff_panel, :opened],
          [:kanban, :review_diff_panel, :closed]
        ],
        fn name, measurements, metadata, _ ->
          send(test_pid, {:telemetry, ref, name, measurements, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach("diff-panel-e2e-#{inspect(ref)}") end)
      %{ref: ref}
    end

    test "full flow: text diff renders, binary placeholder renders, telemetry fires open + close",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      changed_files = [
        %{
          "path" => "lib/foo.ex",
          "diff" => "--- a/lib/foo.ex\n+++ b/lib/foo.ex\n@@ -1,1 +1,1 @@\n-old\n+new\n"
        },
        %{
          "path" => "assets/logo.png",
          "diff" => "[binary file — no diff captured]"
        }
      ]

      task =
        pending_task!(column, %{
          actual_files_changed: "lib/foo.ex, assets/logo.png",
          changed_files: changed_files
        })

      task_id = task.id

      # Dark-mode coverage: every assertion in this block targets data-*
      # markers, not coloring. The +/-, hunk, binary-placeholder, and
      # truncation-notice styles in assets/css/app.css use theme-bound
      # CSS variables (--st-ok-soft, --st-blocked-soft, --ink-*, --line,
      # --stride-orange) — no hardcoded hex/named colors. Switching the
      # data-theme attribute therefore re-themes the panel automatically;
      # the same data-* assertions hold under both themes. Component-level
      # tests in test/kanban_web/components/review_diff_panel_test.exs:53
      # already pin "no hardcoded grey" for the file-row chrome.
      {:ok, view, html} = live(conn, ~p"/review")

      # On mount, no file is selected → no diff content section is rendered.
      refute html =~ "data-review-diff-panel-diff"

      # Click the text-diff file: panel renders in :patch mode with +/- classes.
      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/foo.ex"] button))
        |> render_click()

      assert html =~ ~s(data-review-diff-panel-diff-mode="full")
      assert html =~ ~s(data-diff-line="add")
      assert html =~ ~s(data-diff-line="del")

      # Dark-mode safety: the rendered diff content references only
      # theme tokens, never hardcoded greys or whites that would fail
      # under data-theme="dark".
      refute html =~ "bg-gray-"
      refute html =~ "text-gray-"
      refute html =~ "bg-white"

      # Telemetry fired :opened.
      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _,
                       %{task_id: ^task_id}}

      # Click the binary file: panel renders the binary placeholder, NOT the
      # patch render. No second :opened fires for the same task.
      html =
        view
        |> element(~s([data-review-diff-panel-file-path="assets/logo.png"] button))
        |> render_click()

      assert html =~ ~s(data-review-diff-panel-diff-mode="binary")
      assert html =~ "Binary file changed"
      refute html =~ ~s(data-diff-line="add")

      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}

      # Navigate away (deselect): :closed fires for the task.
      render_click(view, "deselect_item", %{})

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :closed], _,
                       %{task_id: ^task_id}}
    end

    test "diff lost in transit (files changed but no changed_files): shows the explicit 'Diff not uploaded' banner instead of a silent empty panel",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      # The diff was lost in transit: the work changed files
      # (actual_files_changed present) but the changed_files upload never
      # arrived (DB default []). This is the ChangedFilesAudit.diff_missing?
      # case — the reviewer must see an explicit banner, not a blank review.
      _task = pending_task!(column, %{actual_files_changed: "lib/legacy.ex"})

      {:ok, _view, html} = live(conn, ~p"/review")

      # Explicit diff-missing banner is rendered with its heading and copy.
      assert html =~ "data-review-diff-missing"
      assert html =~ "Diff not uploaded"

      # A re-fetch action is offered.
      assert html =~ "data-review-diff-refetch"
      assert html =~ ~s(phx-click="refetch_diff")

      # The silent per-file "no diff available" panel is NOT rendered in its
      # place — the whole point is to replace it with the loud banner.
      refute html =~ ~s(data-review-diff-panel-file-path="lib/legacy.ex")

      # Page did not crash — header still present.
      assert html =~ "data-review-detail-header"
    end

    test "a legacy file list separated by newlines or semicolons lists each file (D454)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/has_diff.ex\nlib/b.ex; ./lib/c.ex lib/has_diff.ex",
          changed_files: [%{"path" => "lib/has_diff.ex", "diff" => "@@ -0,0 +1 @@\n+x\n"}]
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      paths =
        ~r/data-review-diff-panel-file-path="([^"]+)"/
        |> Regex.scan(html, capture: :all_but_first)
        |> Enum.map(fn [path] -> path end)
        |> Enum.uniq()

      assert paths == ["lib/has_diff.ex", "lib/b.ex", "lib/c.ex"]
    end

    test "mixed-payload edge case: task with diff data for some files, missing for others",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      changed_files = [
        %{"path" => "lib/has_diff.ex", "diff" => "+ added\n- removed\n"}
        # Note: lib/no_diff.ex is in actual_files_changed but absent from
        # changed_files. The LiveView falls back to a path-only payload.
      ]

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/has_diff.ex, lib/no_diff.ex",
          changed_files: changed_files
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      # File with diff data renders the patch.
      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/has_diff.ex"] button))
        |> render_click()

      assert html =~ ~s(data-review-diff-panel-diff-mode="full")
      assert html =~ ~s(data-diff-line="add")

      # File without diff data falls through to :empty mode.
      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/no_diff.ex"] button))
        |> render_click()

      assert html =~ ~s(data-review-diff-panel-diff-mode="empty")
      assert html =~ "No diff available for this file."
    end

    test "truncated diff with diff_url renders the 'view full diff in repo' link",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      # Pull the truncation marker from the component itself rather than
      # duplicating the literal — both sides share `docs/diff-contract.md`
      # as the source of truth.
      changed_files = [
        %{
          "path" => "lib/big.ex",
          "diff" => "+ a\n+ b\n#{KanbanWeb.ReviewDiffPanel.truncation_marker()}",
          "diff_url" => "https://github.com/example/repo/pull/1/files#diff-abc"
        }
      ]

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/big.ex",
          changed_files: changed_files
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/big.ex"] button))
        |> render_click()

      assert html =~ ~s(data-review-diff-panel-diff-mode="truncated")
      assert html =~ "data-review-diff-panel-diff-link"
      assert html =~ "https://github.com/example/repo/pull/1/files#diff-abc"
    end
  end

  describe "diff-missing banner + re-fetch (W1659)" do
    setup [:register_and_log_in_user]

    test "renders the banner and a re-fetch action when the diff is missing",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{actual_files_changed: "lib/a.ex", changed_files: []})

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-diff-missing"
      assert html =~ "Diff not uploaded"
      assert html =~ "data-review-diff-refetch"
      assert html =~ ~s(phx-click="refetch_diff")
    end

    test "does not render the banner when changed_files carries diff data",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      pending_task!(column, %{
        actual_files_changed: "lib/a.ex",
        changed_files: [%{"path" => "lib/a.ex", "diff" => "+ added\n"}]
      })

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-diff-missing"
      # The normal diff panel renders instead.
      assert html =~ ~s(data-review-diff-panel-file-path="lib/a.ex")
    end

    test "renders the banner when changed_files is nil (not just empty list)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{actual_files_changed: "lib/a.ex", changed_files: nil})

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-diff-missing"
      assert html =~ "Diff not uploaded"
    end

    test "does not render the banner for a genuine no-op change (nothing changed)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      # actual_files_changed blank => diff_missing? is false, so the empty
      # diff panel (not the banner) is the correct state.
      pending_task!(column, %{actual_files_changed: "", changed_files: []})

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-diff-missing"
      assert html =~ "data-review-diff-panel-empty"
    end

    test "re-fetch reloads the task and clears the banner once the diff has arrived",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{actual_files_changed: "lib/a.ex", changed_files: []})

      {:ok, view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-diff-missing"

      # The diff arrives after the reviewer opened the page (late upload).
      {:ok, _updated} =
        Tasks.update_task(task, %{
          changed_files: [%{"path" => "lib/a.ex", "diff" => "+ added\n"}]
        })

      html = render_click(view, "refetch_diff", %{})

      # Banner is gone; the normal diff panel now renders the arrived file.
      refute html =~ "data-review-diff-missing"
      assert html =~ ~s(data-review-diff-panel-file-path="lib/a.ex")
      assert html =~ "Diff reloaded."
    end

    test "re-fetch keeps the banner and reports when the diff is still missing",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{actual_files_changed: "lib/a.ex", changed_files: []})

      {:ok, view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-diff-missing"

      html = render_click(view, "refetch_diff", %{})

      # Still missing: banner stays and the reviewer is told it has not arrived.
      assert html =~ "data-review-diff-missing"
      assert html =~ "has not been re-uploaded yet"
    end

    test "re-fetch reports when the task is no longer pending review",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{actual_files_changed: "lib/a.ex", changed_files: []})

      {:ok, view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-diff-missing"

      # The task left the review queue after the page mounted (e.g. approved
      # elsewhere), so the scoped re-fetch no longer finds it.
      {:ok, _} =
        Tasks.update_task(task, %{
          review_status: :approved,
          reviewed_by_id: user.id,
          reviewed_at: DateTime.utc_now() |> DateTime.truncate(:second)
        })

      html = render_click(view, "refetch_diff", %{})

      assert html =~ "This task is no longer available for review."
    end

    test "re-fetch is a no-op when nothing is selected",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/review")

      # Empty queue → selected is nil. Fire the raw event to exercise the guard.
      html = render_hook(view, "refetch_diff", %{})

      assert html =~ "data-review-queue-empty"
      refute html =~ "data-review-diff-missing"
    end
  end

  describe "review report telemetry" do
    setup [:register_and_log_in_user]

    test "counts one structured_used per task viewed, not per re-render",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex, lib/b.ex",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"]),
          reviewer_result: %{"summary" => "Looks fine", "issues" => []}
        })

      task_id = task.id
      test_pid = self()
      handler_id = "review-report-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler_id,
        [:kanban, :review, :structured_used],
        fn _event, _measurements, %{task_id: id}, _ ->
          if id == task_id, do: send(test_pid, :structured_used)
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      # The connected mount selects the task: one view.
      {:ok, view, _html} = live(conn, ~p"/review")
      assert_receive :structured_used

      # Opening files in the diff panel re-renders the report; no new view.
      render_hook(view, "select_changed_file", %{"path" => "lib/a.ex"})
      render_hook(view, "select_changed_file", %{"path" => "lib/b.ex"})
      refute_receive :structured_used, 100

      # Leaving the task and coming back is a new view.
      render_click(view, "deselect_item", %{})
      render_hook(view, "select_item", %{"id" => to_string(task_id)})
      assert_receive :structured_used
      refute_receive :structured_used, 100
    end
  end

  describe "review_diff_panel telemetry" do
    setup [:register_and_log_in_user]

    setup do
      ref = make_ref()
      test_pid = self()

      handler = fn name, measurements, metadata, _ ->
        send(test_pid, {:telemetry, ref, name, measurements, metadata})
      end

      events = [
        [:kanban, :review_diff_panel, :opened],
        [:kanban, :review_diff_panel, :closed]
      ]

      :telemetry.attach_many("diff-panel-#{inspect(ref)}", events, handler, nil)
      on_exit(fn -> :telemetry.detach("diff-panel-#{inspect(ref)}") end)

      %{ref: ref}
    end

    test "emits :opened the first time a file is selected on a needs_review task",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex, lib/b.ex",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"])
        })

      task_id = task.id

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened],
                       %{count: 1, system_time: _}, %{task_id: ^task_id}}
    end

    test "does not re-emit :opened when the same file is clicked twice",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex",
          changed_files: with_diffs(["lib/a.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}
    end

    test "does not re-emit :opened when a different file is clicked on the same task",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex, lib/b.ex",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}

      view
      |> element(~s([data-review-diff-panel-file-path="lib/b.ex"] button))
      |> render_click()

      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}
    end

    test "emits :closed when the user deselects the task",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex",
          changed_files: with_diffs(["lib/a.ex"])
        })

      task_id = task.id

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      render_click(view, "deselect_item", %{})

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :closed], _,
                       %{task_id: ^task_id}}
    end

    test "emits :closed for the previous task and :opened for the new one when switching tasks",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      first =
        pending_task!(column, %{
          identifier: "WT1",
          actual_files_changed: "lib/a.ex",
          changed_files: with_diffs(["lib/a.ex"])
        })

      second =
        pending_task!(column, %{
          identifier: "WT2",
          actual_files_changed: "lib/c.ex",
          changed_files: with_diffs(["lib/c.ex"])
        })

      # Queue is ordered by when tasks entered Review; second-resolution truncation
      # can collide between two fixtures created in the same tick, so pin the
      # order explicitly.
      first = backdate_waiting_since!(first, -60)

      {:ok, view, _html} = live(conn, ~p"/review")

      # First task is auto-selected on mount (oldest in queue).
      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _,
                       %{task_id: id}}

      old_task_id = id

      other = if old_task_id == first.id, do: second, else: first

      view
      |> element("[data-review-queue-item-id=\"#{other.id}\"]")
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :closed], _,
                       %{task_id: ^old_task_id}}

      # No :opened yet — opening fires on file click, not task switch
      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}
    end

    test "emits :closed on LiveView teardown when the panel was open",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)

      task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex",
          changed_files: with_diffs(["lib/a.ex"])
        })

      task_id = task.id

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      assert_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}

      Process.flag(:trap_exit, true)
      GenServer.stop(view.pid)

      assert_receive {:telemetry, ^ref, [:kanban, :review_diff_panel, :closed], _,
                      %{task_id: ^task_id}},
                     500
    end

    test "emits no events when the user never opens the diff panel",
         %{conn: conn, user: user, ref: ref} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{actual_files_changed: "lib/a.ex"})

      {:ok, view, _html} = live(conn, ~p"/review")

      render_click(view, "deselect_item", %{})

      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :opened], _, _}
      refute_received {:telemetry, ^ref, [:kanban, :review_diff_panel, :closed], _, _}
    end
  end

  describe "select_changed_file event" do
    setup [:register_and_log_in_user]

    test "clicking a file row sets selected_changed_file and marks that row active",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex, lib/b.ex",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"])
        })

      {:ok, view, html} = live(conn, ~p"/review")

      # No file is selected on mount.
      refute html =~ ~s(data-review-diff-panel-file-active="true")

      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
        |> render_click()

      assert html =~
               ~s(data-review-diff-panel-file-path="lib/a.ex" data-review-diff-panel-file-active="true")

      refute html =~
               ~s(data-review-diff-panel-file-path="lib/b.ex" data-review-diff-panel-file-active="true")
    end

    test "clicking a different file moves the active state",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/a.ex, lib/b.ex",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      html =
        view
        |> element(~s([data-review-diff-panel-file-path="lib/b.ex"] button))
        |> render_click()

      assert html =~
               ~s(data-review-diff-panel-file-path="lib/b.ex" data-review-diff-panel-file-active="true")

      refute html =~
               ~s(data-review-diff-panel-file-path="lib/a.ex" data-review-diff-panel-file-active="true")
    end

    test "selecting a different task clears the changed-file selection",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      first =
        pending_task!(column, %{
          identifier: "WX1",
          actual_files_changed: "lib/a.ex",
          changed_files: with_diffs(["lib/a.ex"])
        })

      # Backdate so `first` is reliably the oldest and gets selected on mount;
      # otherwise both rows share the same truncated `updated_at` and the
      # head-of-queue selection becomes non-deterministic.
      backdate_waiting_since!(first, -60)

      second =
        pending_task!(column, %{
          identifier: "WX2",
          actual_files_changed: "lib/c.ex",
          changed_files: with_diffs(["lib/c.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element(~s([data-review-diff-panel-file-path="lib/a.ex"] button))
      |> render_click()

      html =
        view
        |> element("[data-review-queue-item-id=\"#{second.id}\"]")
        |> render_click()

      refute html =~ ~s(data-review-diff-panel-file-active="true")
    end
  end

  describe "deselect_item event" do
    setup [:register_and_log_in_user]

    test "pushing deselect_item clears the selection and shows the empty-state copy",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W303"})

      {:ok, view, _html} = live(conn, ~p"/review")

      # Select a task to populate the detail panel.
      view
      |> element("[data-review-queue-item-id=\"#{task.id}\"]")
      |> render_click()

      # Push the deselect event (the back button uses phx-click="deselect_item").
      html = render_click(view, "deselect_item", %{})

      # Empty-state copy is shown, detail header is gone.
      assert html =~ "Select a task from the queue to start a review."
      refute html =~ "data-review-detail-header"
    end
  end

  describe "approve event" do
    setup [:register_and_log_in_user]

    test "approving the selected task removes it from the queue", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W201"})

      {:ok, view, _html} = live(conn, ~p"/review")
      assert render(view) =~ "data-review-queue-item-id=\"#{task.id}\""

      html =
        view
        |> element("[data-review-detail-header-approve]")
        |> render_click()

      refute html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert html =~ "data-review-queue-empty"
    end

    test "approving from the queue removes the diff from the task", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      task =
        pending_task!(column, %{
          identifier: "W204",
          changed_files: with_diffs(["lib/a.ex", "lib/b.ex"])
        })

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-approve]")
      |> render_click()

      reloaded = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert reloaded.review_status == :approved
      assert reloaded.changed_files == []
    end
  end

  # W3455: a page still showing an earlier submission must not decide the one
  # the agent sent since.
  describe "a decision on a page opened before the task was sent for review again" do
    setup [:register_and_log_in_user]

    setup %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W320", changed_files: with_diffs(["lib/a.ex"])})
      {:ok, view, _html} = live(conn, ~p"/review")

      %{task: task, view: view}
    end

    defp stored(task), do: Kanban.Repo.get!(Kanban.Tasks.Task, task.id)

    test "approve records nothing and shows the new version", %{task: task, view: view} do
      resubmit!(task)

      html = view |> element("[data-review-detail-header-approve]") |> render_click()

      assert html =~ "This task was sent for review again, so your decision was not recorded."
      assert html =~ "The second submission"
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert stored(task).review_status == nil

      # Having seen the new version, the reviewer can approve it.
      view |> element("[data-review-detail-header-approve]") |> render_click()
      assert stored(task).review_status == :approved
    end

    test "a note is not recorded, and stays in the open form", %{task: task, view: view} do
      click_request_changes(view)
      resubmit!(task)

      html = submit_notes(view, "Cover the empty list.")

      assert html =~ "This task was sent for review again, so your decision was not recorded."
      assert html =~ "The second submission"
      assert view |> element("#review-notes") |> render() =~ ">Cover the empty list.</textarea>"
      assert html =~ "21 / 10000 characters"
      assert stored(task).review_status == nil
      assert stored(task).review_notes == nil

      submit_notes(view, "Cover the empty list.")
      assert stored(task).review_status == :changes_requested
      assert stored(task).review_notes == "Cover the empty list."
    end

    test "closes the file that was open from the old version", %{task: task, view: view} do
      html = render_click(view, "select_changed_file", %{"path" => "lib/a.ex"})
      assert html =~ "added line"
      resubmit!(task)

      html = view |> element("[data-review-detail-header-approve]") |> render_click()

      refute html =~ "added line"
    end

    test "a refusal for a task that is gone by the time it is read again says so",
         %{task: task, view: view} do
      resubmit!(task)
      handler_id = "gone-after-refusal-#{System.unique_integer([:positive])}"

      # The refused decision rolls its transaction back. The task is archived
      # right then, before the page reads the new version.
      :telemetry.attach(
        handler_id,
        [:kanban, :repo, :query],
        fn _event, _measurements, %{query: query}, _config ->
          if query =~ "rollback" do
            :telemetry.detach(handler_id)
            {:ok, _} = task |> stored() |> Tasks.archive_task()
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler_id) end)

      html = view |> element("[data-review-detail-header-approve]") |> render_click()

      assert html =~ "This task is no longer available for review."
      refute html =~ "sent for review again"
    end

    test "the message is translated", %{conn: conn, task: task} do
      {:ok, view, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "de"})
        |> live(~p"/review")

      resubmit!(task)
      html = view |> element("[data-review-detail-header-approve]") |> render_click()

      assert html =~ "Diese Aufgabe wurde erneut zur Überprüfung gesendet"
      refute html =~ "sent for review again"
    end
  end

  describe "request_changes event" do
    setup [:register_and_log_in_user]

    test "clicking Request changes opens the notes form", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{identifier: "W301"})

      {:ok, view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-request-changes-form"

      html =
        view
        |> element("[data-review-detail-header-request-changes]")
        |> render_click()

      assert html =~ "data-review-request-changes-form"
      # The form opens with no notes in it. LiveViewTest skips whitespace-only
      # text nodes, so this cannot see the rendering newline either way; the
      # browser drops it, which the manual check on /review confirms.
      assert view |> element("#review-notes") |> render() =~ "></textarea>"
      assert html =~ "0 / 10000 characters"
    end

    test "submitting Request changes with notes removes the task from the queue",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W302"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      html =
        view
        |> form("[data-review-request-changes-form]", review: %{notes: "Please fix the thing."})
        |> render_submit()

      refute html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert html =~ "data-review-queue-empty"
    end

    test "requesting changes from the queue removes the diff from the task",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W309", changed_files: with_diffs(["lib/a.ex"])})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      view
      |> form("[data-review-request-changes-form]", review: %{notes: "Please fix the thing."})
      |> render_submit()

      reloaded = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert reloaded.review_status == :changes_requested
      assert reloaded.changed_files == []
    end

    test "submitting Request changes with blank notes shows an error and keeps the task",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W303"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      html =
        view
        |> render_submit("submit_request_changes", %{"review" => %{"notes" => "   "}})

      assert html =~ "Notes are required"
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
    end

    test "shows the notes-too-long error", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W310"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      html =
        view
        |> form("[data-review-request-changes-form]",
          review: %{notes: String.duplicate("a", 10_001)}
        )
        |> render_submit()

      assert html =~ "Notes can be at most 10000 characters."
      # The task stays in the queue, the form stays open, and the notes are
      # neither stored nor truncated.
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert html =~ "data-review-request-changes-form"
      assert Kanban.Repo.get!(Kanban.Tasks.Task, task.id).review_notes == nil

      # The typed notes are rendered back into the form, whole, so the
      # reviewer can shorten them rather than retype them.
      textarea = view |> element("#review-notes") |> render()
      assert textarea =~ ">" <> String.duplicate("a", 10_001) <> "</textarea>"
    end

    test "keeps the typed notes when the request is refused for another reason",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W313"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      # Decided elsewhere after the page loaded, so the request is refused.
      task |> Ecto.Changeset.change(review_status: :approved) |> Kanban.Repo.update!()

      view
      |> form("[data-review-request-changes-form]", review: %{notes: "Cover the empty list."})
      |> render_submit()

      assert view |> element("#review-notes") |> render() =~ ">Cover the empty list.</textarea>"
    end

    # The HTML parser drops one newline right after <textarea>, so the
    # rendered element must carry a rendering newline ahead of the notes for
    # a leading newline of the reviewer's own to survive the re-render.
    test "keeps a leading newline in the notes on re-render", %{conn: conn, user: user} do
      view = open_form_then_decide_elsewhere!(conn, user, "W314")

      html =
        view
        |> form("[data-review-request-changes-form]",
          review: %{notes: "\nCover the empty list."}
        )
        |> render_submit()

      assert view |> element("#review-notes") |> render() =~
               ">\nCover the empty list.</textarea>"

      # The counter counts the reviewer's notes, not the rendering newline.
      assert html =~ "22 / 10000 characters"
    end

    test "keeps two leading newlines", %{conn: conn, user: user} do
      view = open_form_then_decide_elsewhere!(conn, user, "W315")

      view
      |> form("[data-review-request-changes-form]", review: %{notes: "\n\nCover it."})
      |> render_submit()

      assert view |> element("#review-notes") |> render() =~ ">\n\nCover it.</textarea>"
    end

    test "re-renders refused notes unchanged", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{identifier: "W316"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      notes = "\n" <> String.duplicate("a", 10_001) <> " <b>&</b>"

      html =
        view
        |> form("[data-review-request-changes-form]", review: %{notes: notes})
        |> render_submit()

      assert html =~ "Notes can be at most 10000 characters."
      assert html =~ "10011 / 10000 characters — too long"

      # Byte-for-byte, and still HTML-escaped.
      textarea = view |> element("#review-notes") |> render()

      assert textarea =~
               ">\n" <> String.duplicate("a", 10_001) <> " &lt;b&gt;&amp;&lt;/b&gt;</textarea>"

      refute textarea =~ "<b>"
    end

    test "submits the notes without the rendering newline", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W317"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      notes = "\nPlease fix the thing."

      view
      |> form("[data-review-request-changes-form]", review: %{notes: notes})
      |> render_change()

      # The textarea's value is the notes exactly: the rendering newline is
      # consumed by the parser and never becomes part of the value. (The form
      # is not submitted from its defaults here: LiveViewTest strips a leading
      # newline from a textarea's parsed text, which a browser does not.)
      textarea = view |> element("#review-notes") |> render()
      assert textarea =~ ">\nPlease fix the thing.</textarea>"
      refute textarea =~ ">\n\nPlease"

      view
      |> form("[data-review-request-changes-form]", review: %{notes: notes})
      |> render_submit()

      assert Kanban.Repo.get!(Kanban.Tasks.Task, task.id).review_notes == notes
    end

    test "shows the notes-too-long error translated", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{identifier: "W311"})

      {:ok, view, _html} =
        conn
        |> Plug.Test.init_test_session(%{"locale" => "fr"})
        |> live(~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      html =
        view
        |> form("[data-review-request-changes-form]",
          review: %{notes: String.duplicate("a", 10_001)}
        )
        |> render_submit()

      refute html =~ "Notes can be at most"
      assert html =~ "Les notes ne peuvent pas dépasser 10000 caractères."
    end

    test "the notes counter counts codepoints and flags notes over the cap",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{identifier: "W312"})

      {:ok, view, _html} = live(conn, ~p"/review")

      html =
        view
        |> element("[data-review-detail-header-request-changes]")
        |> render_click()

      assert html =~ "0 / 10000 characters"

      html =
        view
        |> form("[data-review-request-changes-form]", review: %{notes: "e\u0301 ok"})
        |> render_change()

      assert html =~ "5 / 10000 characters"
      assert view |> element("[data-review-notes-count][data-over-limit=false]") |> has_element?()
      # The running count is not a live region; only crossing the cap is announced.
      refute view |> element("[data-review-notes-count][aria-live]") |> has_element?()

      refute view
             |> element("[data-review-notes-alert]", "Notes can be at most")
             |> has_element?()

      html =
        view
        |> form("[data-review-request-changes-form]",
          review: %{notes: String.duplicate("a", 10_001)}
        )
        |> render_change()

      assert html =~ "10001 / 10000 characters — too long"
      assert view |> element("[data-review-notes-count][data-over-limit=true]") |> has_element?()

      assert view
             |> element(
               "[data-review-notes-alert][aria-live=polite]",
               "Notes can be at most 10000"
             )
             |> has_element?()

      # Reopening the form resets the counter.
      view |> element("button[phx-click=cancel_request_changes]") |> render_click()

      html =
        view
        |> element("[data-review-detail-header-request-changes]")
        |> render_click()

      assert html =~ "0 / 10000 characters"
    end

    test "cancel_request_changes closes the notes form without changing the queue",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W304"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      assert render(view) =~ "data-review-request-changes-form"

      html = render_click(view, "cancel_request_changes", %{})

      refute html =~ "data-review-request-changes-form"
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
    end

    test "selecting a different task while the form is open closes the form",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      first = pending_task!(column, %{identifier: "W305"})
      second = pending_task!(column, %{identifier: "W306"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      assert render(view) =~ "data-review-request-changes-form"

      html =
        view
        |> element("[data-review-queue-item-id=\"#{second.id}\"]")
        |> render_click()

      refute html =~ "data-review-request-changes-form"
      # The detail panel updates to the second task (verify by ident)
      assert html =~ first.identifier
      assert html =~ second.identifier
    end
  end

  describe "View diff button removal" do
    setup [:register_and_log_in_user]

    test "the View diff button is no longer rendered in the detail header",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{identifier: "W401"})

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-detail-header-view-diff"
      refute html =~ "View diff"
    end
  end

  describe "subtitle copy" do
    setup [:register_and_log_in_user]

    test "shows the zero-state subtitle when the queue is empty", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-header-subtitle"
      assert html =~ "0 tasks waiting on you."
    end

    test "uses singular phrasing for exactly 1 task / 1 agent",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{completed_by_agent: "Claude"})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "1 task from 1 agent waiting on you"
    end

    test "appends 'oldest Nm ago' when the oldest task is under an hour old",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{})
      backdate_waiting_since!(task, -30 * 60)

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/oldest\s+\d+m ago/
    end

    test "appends 'oldest Nh ago' when the oldest task is hours old",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{})
      backdate_waiting_since!(task, -3 * 3600)

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/oldest\s+3h ago/
    end

    test "appends 'oldest Nd ago' when the oldest task is days old",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{})
      backdate_waiting_since!(task, -2 * 86_400)

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/oldest\s+2d ago/
    end

    test "the header, the card and the detail header show one age for the task",
         %{conn: conn, user: user} do
      import Ecto.Query

      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{completed_at: ~U[2026-01-01 00:00:00Z]})
      requested = :second |> DateTime.utc_now() |> DateTime.add(-3 * 3600, :second)

      from(t in Kanban.Tasks.Task, where: t.id == ^task.id)
      |> Kanban.Repo.update_all(set: [review_requested_at: requested])

      {:ok, view, html} = live(conn, ~p"/review")

      assert html =~ ~r/oldest\s+3h ago/
      assert has_element?(view, "[data-review-queue-item-timestamp]", "3h ago")
      assert has_element?(view, "[data-review-detail-header-time]", "3h ago")
    end
  end

  describe "detail panel derived values" do
    setup [:register_and_log_in_user]

    test "summary paragraph renders task.what when present", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{what: "Built a new login form.", description: "Other text."})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-detail-summary"
      assert html =~ "Built a new login form."
      refute html =~ "Other text."
    end

    test "summary paragraph falls back to task.description when :what is nil",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{what: nil, description: "Fallback description body."})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "Fallback description body."
    end

    test "summary paragraph renders nothing visible when both :what and :description are nil",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{what: nil, description: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      # The summary container is still emitted, but with no inner text.
      assert html =~ "data-review-detail-summary"
    end

    test "stats strip shows em-dash placeholders when acceptance_criteria and files are blank",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      pending_task!(column, %{
        acceptance_criteria: nil,
        actual_files_changed: nil
      })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-stats-cell=\"acceptance\""
      assert html =~ "data-review-stats-cell=\"diff\""
      # Both cells fall back to the em-dash placeholder.
      assert html =~ "—"
    end

    test "diff panel renders the empty state when actual_files_changed is empty",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      pending_task!(column, %{actual_files_changed: ""})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-diff-panel-empty"
    end
  end

  describe "no-op event handlers" do
    setup [:register_and_log_in_user]

    test "approve is a no-op when the queue is empty", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/review")

      # Empty queue → no Approve button rendered. Fire the raw event to
      # exercise the `selected == nil` guard.
      html = render_hook(view, "approve", %{})

      assert html =~ "data-review-queue-empty"
      refute html =~ "data-review-detail-header"
    end

    test "submit_request_changes is a no-op when the queue is empty",
         %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/review")

      html =
        render_hook(view, "submit_request_changes", %{
          "review" => %{"notes" => "this would be valid"}
        })

      assert html =~ "data-review-queue-empty"
      refute html =~ "Requested changes"
    end

    test "selecting an id that is not in the queue clears the selection",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W901"})

      {:ok, view, _html} = live(conn, ~p"/review")

      html = render_hook(view, "select_item", %{"id" => "9999999"})

      refute html =~ "data-review-detail-header"
      # The queue rail still lists the task.
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
    end

    test "select_changed_file is a no-op when nothing is selected", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/review")

      # Empty queue → no selected task, so a stale/forged file click must
      # neither crash nor emit a panel-opened session.
      html = render_hook(view, "select_changed_file", %{"path" => "lib/a.ex"})

      assert html =~ "data-review-queue-empty"
    end

    test "submit_request_changes without a review payload asks for notes",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{identifier: "W903"})

      {:ok, view, _html} = live(conn, ~p"/review")

      # A malformed submit payload (no "review" map) is treated as blank notes.
      html = render_hook(view, "submit_request_changes", %{})

      assert html =~ "Notes are required when requesting changes."
    end
  end

  describe "nil changed_files with no legacy file list" do
    setup [:register_and_log_in_user]

    test "renders an empty panel and tolerates a forged file selection",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{actual_files_changed: "", changed_files: nil})

      {:ok, view, html} = live(conn, ~p"/review")

      # No legacy list and no structured diff → a genuine no-op change, so the
      # diff-missing banner must NOT render and the file list is empty.
      refute html =~ "data-review-diff-missing"
      assert html =~ "data-review-changed-files"

      # A forged/stale file click for a task with no file data falls back to a
      # path-only payload (diff: nil) instead of crashing the LiveView.
      html = render_hook(view, "select_changed_file", %{"path" => "lib/ghost.ex"})

      assert html =~ "data-review-detail-header"
    end
  end

  describe "approve and request_changes error paths" do
    setup [:register_and_log_in_user]

    test "approve surfaces an error flash when Reviews returns {:error, _}",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W801"})

      {:ok, view, _html} = live(conn, ~p"/review")

      # Switch the task to :approved in the DB AFTER mount — the LiveView
      # still has it in :pending, so clicking Approve calls Reviews, which
      # short-circuits via get_pending_review/2 → {:error, :not_found}.
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        Kanban.Tasks.update_task(task, %{
          review_status: :approved,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      html =
        view
        |> element("[data-review-detail-header-approve]")
        |> render_click()

      assert html =~ "Unable to approve task."
    end

    test "submit_request_changes surfaces an error flash when Reviews returns {:error, _}",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W802"})

      {:ok, view, _html} = live(conn, ~p"/review")

      view
      |> element("[data-review-detail-header-request-changes]")
      |> render_click()

      # Same trick: make the task no longer pending so Reviews returns
      # {:error, :not_found} when we submit notes.
      now = DateTime.utc_now() |> DateTime.truncate(:second)

      {:ok, _} =
        Kanban.Tasks.update_task(task, %{
          review_status: :approved,
          reviewed_at: now,
          reviewed_by_id: user.id
        })

      html =
        view
        |> form("[data-review-request-changes-form]", review: %{notes: "Please fix it"})
        |> render_submit()

      assert html =~ "Unable to request changes on task."
    end
  end

  describe "request_changes authorization (D138)" do
    setup [:register_and_log_in_user]

    test "a read-only board member sees no decision buttons and a forged decision is refused",
         %{conn: conn, user: reader} do
      owner = Kanban.AccountsFixtures.user_fixture()
      board = board_fixture(owner)
      review_column = column_fixture(board, %{name: "Review", position: 1})
      _doing = column_fixture(board, %{name: "Doing", position: 2})
      _done = column_fixture(board, %{name: "Done", position: 3})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, reader, :read_only, owner)
      task = pending_task!(review_column, %{identifier: "W305"})

      {:ok, view, html} = live(conn, ~p"/review")

      # The review is visible, but not the buttons that would be refused.
      assert html =~ "data-review-queue-item-id=\"#{task.id}\""
      assert html =~ "data-review-detail-header-read-only"
      refute has_element?(view, "[data-review-detail-header-approve]")
      refute has_element?(view, "[data-review-detail-header-request-changes]")

      # Events sent without the buttons: the form stays shut, and the
      # decisions are refused by Kanban.Reviews.
      render_click(view, "request_changes", %{})
      refute has_element?(view, "[data-review-request-changes-form]")

      assert render_click(view, "submit_request_changes", %{"review" => %{"notes" => "let me in"}}) =~
               "Unable to request changes on task."

      assert render_click(view, "approve", %{}) =~ "Unable to approve task."
      assert has_element?(view, "[data-review-queue-item-id=\"#{task.id}\"]")

      # Nothing was persisted — the transaction rolled back.
      reloaded = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert reloaded.review_status == nil
      assert reloaded.review_notes == nil
      assert reloaded.reviewed_by_id == nil
      assert reloaded.reviewed_at == nil
      assert reloaded.column_id == review_column.id
    end

    test "a member with modify access sees both buttons and no read-only note",
         %{conn: conn, user: modifier} do
      owner = Kanban.AccountsFixtures.user_fixture()
      board = board_fixture(owner)
      review_column = column_fixture(board, %{name: "Review", position: 1})
      {:ok, _} = Kanban.Boards.add_user_to_board(board, modifier, :modify, owner)
      _task = pending_task!(review_column, %{identifier: "W306"})

      {:ok, view, html} = live(conn, ~p"/review")

      assert has_element?(view, "[data-review-detail-header-approve]")
      assert has_element?(view, "[data-review-detail-header-request-changes]")
      refute html =~ "data-review-detail-header-read-only"
    end
  end

  describe "archived tasks" do
    setup [:register_and_log_in_user]

    defp archive!(task),
      do:
        task
        |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
        |> Kanban.Repo.update!()

    test "an archived task still in Review is not listed", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      kept = pending_task!(column, %{identifier: "W901"})
      archived = column |> pending_task!(%{identifier: "W902"}) |> archive!()

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-queue-item-id=\"#{kept.id}\""
      refute html =~ "data-review-queue-item-id=\"#{archived.id}\""
    end

    test "approving or requesting changes on a task archived after the page loaded is refused",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{identifier: "W903"})

      {:ok, view, _html} = live(conn, ~p"/review")
      archive!(task)

      assert view |> element("[data-review-detail-header-approve]") |> render_click() =~
               "Unable to approve task."

      view |> element("[data-review-detail-header-request-changes]") |> render_click()

      assert view
             |> form("[data-review-request-changes-form]", review: %{notes: "Fix it"})
             |> render_submit() =~ "Unable to request changes on task."

      reloaded = Kanban.Repo.get!(Kanban.Tasks.Task, task.id)
      assert reloaded.review_status == nil
      assert reloaded.column_id == column.id
    end
  end

  describe "stats strip — Acceptance cell value derivation" do
    setup [:register_and_log_in_user]

    test "renders bare line count when the reviewer subagent was skipped",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "Crit 1\nCrit 2\nCrit 3",
          reviewer_result: %{"dispatched" => false, "reason" => "small_task_0_1_key_files"}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-stats-cell="acceptance")
      # No reviewer_result → fallback to total count alone, neutral tone.
      assert html =~ ~r/>\s*3\s*</
      # No "N · X issues" suffix in the Acceptance cell.
      refute html =~ "1 issue"
      refute html =~ "2 issues"
      refute html =~ "3/3"
    end

    test "renders 'N/N' clean value when reviewer dispatched + 0 issues",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD",
          reviewer_result: %{
            "dispatched" => true,
            "acceptance_criteria_checked" => 4,
            "issues_found" => 0
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/>\s*4\/4\s*</
    end

    test "renders 'N/N · X issues' when reviewer dispatched + issues found",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD",
          reviewer_result: %{
            "dispatched" => true,
            "acceptance_criteria_checked" => 4,
            "issues_found" => 2
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "4/4 · 2 issues"
    end

    test "clamps the Acceptance header to the task total and flags the drift (W1102)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD\nE",
          reviewer_result: %{
            "dispatched" => true,
            "acceptance_criteria_checked" => 6,
            "issues_found" => 0
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # Header never renders the impossible 6/5 — it clamps to the task total.
      assert html =~ ~r/>\s*5\/5\s*</
      refute html =~ "6/5"
      # …and surfaces an honest data-inconsistency indicator.
      assert html =~ ~s(data-review-stats-indicator="acceptance")
    end

    test "a count-consistent review shows no inconsistency indicator (W1102)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD",
          reviewer_result: %{
            "dispatched" => true,
            "acceptance_criteria_checked" => 4,
            "issues_found" => 0
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/>\s*4\/4\s*</
      refute html =~ ~s(data-review-stats-indicator="acceptance")
    end

    test "legacy issues_found > 0 renders a neutral Acceptance tone, not red (D56)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD",
          reviewer_result: %{
            "dispatched" => true,
            "acceptance_criteria_checked" => 4,
            "issues_found" => 2
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # The informational value still renders…
      assert html =~ "4/4 · 2 issues"
      # …but the Acceptance cell tone must be neutral, never the blocked-red
      # verdict, so it cannot contradict the neutral status pill (D56). Scope
      # strictly to the Acceptance cell (marker → next cell marker) so the
      # assertion is immune to tones elsewhere on the page.
      acceptance_cell =
        html
        |> String.split(~s(data-review-stats-cell="acceptance"))
        |> Enum.at(1, "")
        |> String.split(~s(data-review-stats-cell="tests"))
        |> List.first()

      refute acceptance_cell =~ "var(--st-blocked)"
    end

    test "header issue count reflects displayable issues[] length, not a stale issues_found scalar (D59)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "A\nB\nC\nD\nE",
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "acceptance_criteria_checked" => 5,
            "issues" => [],
            "issues_found" => 2
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # issues[] is empty, so the header shows "5/5" — never "5/5 · 2 issues"
      # from the stale scalar issues_found (D59).
      assert html =~ "5/5"
      refute html =~ "· 2 issues"
    end

    test "renders em-dash when no acceptance criteria are recorded",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{acceptance_criteria: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      # Cell renders the em-dash default when value is nil.
      assert html =~ "—"
    end
  end

  describe "stats strip — Testing strategy + Patterns + Pitfalls cells" do
    setup [:register_and_log_in_user]

    test "Testing strategy reads 'N cases · all present' from the all-present heading",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      report = """
      ## Review Summary

      Approved.

      ### Required test cases (all present)

      - Case one
      - Case two
      - Case three
      """

      _task = pending_task!(column, %{review_report: report})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "3 cases · all present"
    end

    test "Patterns cell reads 'followed' when the Patterns followed section is present",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: "### Patterns followed\n\nUsed the documented pattern."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-stats-cell="diff")
      assert html =~ "followed"
    end

    test "Pitfalls cell renders 'none violated' when the section says so",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: "### Pitfalls\n\nNone violated. All checks honoured."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-stats-cell="hooks")
      assert html =~ "none violated"
    end

    test "Pitfalls cell renders 'violated' when violations are called out",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: "### Pitfalls\n\nTwo pitfalls violated — see findings."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "violated"
      refute html =~ "none violated"
    end
  end

  describe "review report panel" do
    setup [:register_and_log_in_user]

    test "renders the report markdown as styled HTML when present",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: "## Review Summary\n\nApproved with 0 findings."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-report"
      assert html =~ "Review Summary"
      assert html =~ "Approved with 0 findings."
    end

    test "strips the embedded json payload from the report body (D64)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report:
            "## Review Summary\n\nApproved, prose only.\n\n" <>
              "```json\n{\"zz_json_token_zz\": true}\n```\n"
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "Approved, prose only."
      refute html =~ "zz_json_token_zz"
    end

    test "thin reviewer_result with only a summary renders no panel (D59)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: nil,
          reviewer_result: %{
            "dispatched" => true,
            "summary" => "Reviewer prose summary when no structured report exists.",
            "acceptance_criteria_checked" => 0,
            "issues_found" => 0
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # A thin reviewer_result (no status/issues/acceptance/section) is no
      # longer "structured"; with no review_report the panel renders nothing.
      # The reviewer summary lives in the detail header above the strip (D59).
      refute html =~ "data-review-report-panel"
      refute html =~ "Reviewer prose summary when no structured report exists."
    end

    test "thin reviewer_result WITH a review_report renders the fallback markdown, not a suppressed report (D59)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          review_report: "## Review\n\nTwo issues found and described here.",
          reviewer_result: %{
            "dispatched" => true,
            "summary" => "Two issues noted.",
            "acceptance_criteria_checked" => 0,
            "issues_found" => 2
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-report-panel="fallback")
      assert html =~ "Two issues found and described here."
      refute html =~ "No issues"
    end

    test "renders no review report panel when neither report nor reviewer_result exists",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{review_report: nil, reviewer_result: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-report-panel"
    end
  end

  describe "behaviour/test matrix area (W1921)" do
    setup [:register_and_log_in_user]

    test "renders the matrix section with one row per reviewer-supplied row",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "behaviour_test_matrix" => %{
              "status" => "passed",
              "rows" => [
                %{
                  "category" => "Happy path",
                  "behaviour" => "renders the matrix section",
                  "test_name" => "renders the matrix section test",
                  "type" => "unit",
                  "status" => "passing"
                },
                %{
                  "category" => "Null / empty",
                  "behaviour" => "hides the section when empty",
                  "status" => "planned"
                }
              ]
            }
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-behaviour-matrix-section"
      assert html =~ "Behaviour/Test Matrix"
      # Not the bare "data-review-behaviour-matrix" prefix — the section
      # attribute above contains it, so that assertion could never fail.
      assert html =~ ~s(data-review-behaviour-matrix=")
      assert length(Regex.scan(~r/data-review-behaviour-row/, html)) == 2
      assert html =~ ~s(data-review-behaviour-status="passing")
      assert html =~ ~s(data-review-behaviour-status="planned")
      assert html =~ "renders the matrix section"
      assert html =~ "hides the section when empty"
    end

    test "omits the section when the reviewer supplied no matrix verdict",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "status" => "approved"}
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-behaviour-matrix-section"
      refute html =~ "data-review-behaviour-row"
    end

    test "omits the section when every supplied row is malformed",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "behaviour_test_matrix" => %{"rows" => [%{"behaviour" => "no category"}]}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-behaviour-matrix-section"
    end
  end

  describe "security considerations area" do
    setup [:register_and_log_in_user]

    test "renders the area with a passed verdict and the reviewer note",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "security_considerations" => %{
              "status" => "passed",
              "note" => "Query scoped to the current user; no new input surface."
            }
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-security-considerations"
      assert html =~ ~s(data-review-security-status="passed")
      assert html =~ "Security considerations"
      assert html =~ "passed"
      assert html =~ "data-review-security-note"
      assert html =~ "Query scoped to the current user; no new input surface."
    end

    test "renders a failed verdict tone and omits the note when absent",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "changes_requested",
            "security_considerations" => %{"status" => "failed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-security-status="failed")
      assert html =~ "var(--st-blocked)"
      refute html =~ "data-review-security-note"
    end

    test "renders a neutral not_assessed verdict",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "security_considerations" => %{"status" => "not_assessed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-security-status="not_assessed")
      assert html =~ "not assessed"
    end

    test "derives a passed verdict from an empty issues list plus security metadata",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          security_considerations: ["Scope queries to the current user"],
          reviewer_result: %{"dispatched" => true, "status" => "approved", "issues" => []}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-security-status="passed")
      assert html =~ "data-review-security-considerations"
    end

    test "hides the area when no security verdict can be derived",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{review_report: nil, reviewer_result: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-security-considerations"
    end
  end

  describe "review checks section (W1092)" do
    setup [:register_and_log_in_user]

    test "renders a row per structured verdict with label, pill, and note",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "testing_strategy" => %{"status" => "passed", "note" => "All 4 cases present."},
            "patterns" => %{"status" => "passed"},
            "pitfalls" => %{"status" => "failed", "note" => "Hardcoded color class found."}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-checks"
      assert html =~ "Review checks"
      assert html =~ ~s(data-review-check-row="testing_strategy")
      assert html =~ ~s(data-review-check-row="patterns")
      assert html =~ ~s(data-review-check-row="pitfalls")
      assert html =~ ~s(data-review-check-status="passed")
      assert html =~ ~s(data-review-check-status="failed")
      assert html =~ "Testing strategy"
      assert html =~ "data-review-check-note"
      assert html =~ "All 4 cases present."
      assert html =~ "Hardcoded color class found."
    end

    test "renders the failed tone on a failed verdict row",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "changes_requested",
            "patterns" => %{"status" => "failed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-check-row="patterns")
      assert html =~ ~s(data-review-check-status="failed")
      assert html =~ "var(--st-blocked)"
      assert html =~ "hero-x-circle"
    end

    test "renders the passed tone and the neutral not-assessed pill",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "testing_strategy" => %{"status" => "passed"},
            "patterns" => %{"status" => "not_assessed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-check-row="testing_strategy")
      assert html =~ ~s(data-review-check-status="passed")
      assert html =~ "var(--st-done)"
      assert html =~ "hero-check-circle"
      assert html =~ ~s(data-review-check-row="patterns")
      assert html =~ ~s(data-review-check-status="not_assessed")
      assert html =~ "var(--surface-2)"
      assert html =~ "hero-question-mark-circle"
    end

    test "omits rows with no verdict, no note, and no incomplete flag",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "testing_strategy" => %{"status" => "passed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-check-row="testing_strategy")
      refute html =~ ~s(data-review-check-row="patterns")
      refute html =~ ~s(data-review-check-row="pitfalls")
      refute html =~ "data-review-check-note"
    end

    test "shows the not-assessed warning for a supplied but unassessed section",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          testing_strategy: %{"unit_tests" => ["renders the section"]},
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "patterns" => %{"status" => "passed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-check-row="testing_strategy")
      assert html =~ ~s(data-review-check-status="not_assessed")
      assert html =~ "data-review-check-incomplete"

      assert html =~
               "this task specified this check, but the review did not record a verdict for it."
    end

    test "hides the entire section for legacy tasks without structured verdicts",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{review_report: nil, reviewer_result: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-checks"
    end

    test "renders below acceptance criteria and above changed files",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "testing_strategy" => %{"status" => "passed"}
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      {acceptance_pos, _} = :binary.match(html, "data-review-acceptance")
      {checks_pos, _} = :binary.match(html, "data-review-checks")
      {files_pos, _} = :binary.match(html, "data-review-changed-files")
      assert acceptance_pos < checks_pos
      assert checks_pos < files_pos
    end

    test "does not duplicate security considerations in the checks section",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "security_considerations" => %{
              "status" => "passed",
              "note" => "Scoped to the current board."
            }
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-security-considerations"
      assert html =~ ~s(data-review-security-status="passed")
      refute html =~ ~s(data-review-check-row="security_considerations")
      refute html =~ "data-review-checks"
    end

    test "renders a row for a regex-derived verdict from a legacy review_report",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "status" => "approved"},
          review_report: "## Patterns followed\n- Context functions used"
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-check-row="patterns")
      assert html =~ ~s(data-review-check-status="passed")
    end
  end

  describe "completion summary panel" do
    setup [:register_and_log_in_user]

    test "renders the completion_summary section when present",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          completion_summary: "Implemented the change end to end and ran the test suite locally."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-completion-summary"
      assert html =~ "Completion summary"
      assert html =~ "Implemented the change end to end"
    end

    test "omits the completion summary panel when nil or blank",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{completion_summary: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-completion-summary"
    end
  end

  describe "completion notes panel (D188)" do
    setup [:register_and_log_in_user]

    test "renders the completion_notes section when present",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          completion_notes: "Refused matrix row 2: it embedded a credential. Value redacted."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-completion-notes"
      assert html =~ "Completion notes"
      assert html =~ "Refused matrix row 2"
    end

    test "omits the completion notes panel when nil",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{completion_notes: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-completion-notes"
    end

    test "omits the completion notes panel for a whitespace-only value",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{completion_notes: "   \n  "})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-completion-notes"
    end

    test "renders completion_notes independently of completion_summary",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          completion_summary: nil,
          completion_notes: "A narrative with no summary alongside it."
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-completion-notes"
      refute html =~ "data-review-completion-summary"
    end

    test "escapes agent-authored markup rather than rendering it",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          completion_notes: "<script>alert('xss')</script> and <b>bold</b>"
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-completion-notes"
      refute html =~ "<script>alert('xss')</script>"
      assert html =~ "&lt;script&gt;"
    end
  end

  describe "Acceptance criteria status — per-row Met / Not Met parsing" do
    setup [:register_and_log_in_user]

    test "parsed 'Met' rows render with checked styling in the checklist",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      report = """
      ### Acceptance criteria status

      1. First criterion — Met.
      2. Second criterion — Met.
      """

      _task =
        pending_task!(column, %{
          acceptance_criteria: "First criterion\nSecond criterion",
          review_report: report
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # Scope to the acceptance checklist — `hero-x-mark` may appear elsewhere
      # in the page chrome (mobile close icons, etc.); we care that NO rows
      # inside the checklist render the failed-state X mark.
      checklist =
        Regex.run(~r/<section[^>]*data-acceptance-checklist[^>]*>.*?<\/section>/s, html)
        |> List.first()

      assert checklist
      assert length(Regex.scan(~r/hero-check/, checklist)) >= 2
      refute checklist =~ "hero-x-mark"
    end

    test "parsed 'Not Met' rows render with the red X mark",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      report = """
      ### Acceptance criteria status

      1. Passing item — Met.
      2. Failing item — Not Met.
      """

      _task =
        pending_task!(column, %{
          acceptance_criteria: "Passing item\nFailing item",
          review_report: report
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "hero-x-mark"
    end
  end

  describe "commit-pending acceptance row end to end (D304)" do
    setup [:register_and_log_in_user]

    # This is the ONLY place the STORED shape meets the normalizer: the
    # component's own unit tests hand it a fixture directly, whereas here the
    # string-keyed reviewer_result travels through
    # ReviewAcceptance.structured_acceptance/1 exactly as it does in production.
    @sentinel "PENDING COMMIT — "

    defp task_with_pending_commit_row!(column) do
      pending_task!(column, %{
        acceptance_criteria: "The suite passes\nThe fix is committed",
        reviewer_result: %{
          "dispatched" => true,
          "status" => "approved",
          "acceptance_criteria" => [
            %{
              "criterion" => "The suite passes",
              "status" => "met",
              "evidence" => "7621 tests pass"
            },
            %{
              "criterion" => "The fix is committed",
              "status" => "not_met",
              "evidence" => @sentinel <> "the operator's commit, made after this review."
            }
          ]
        }
      })
    end

    defp acceptance_section(html) do
      ~r/<section[^>]*data-acceptance-checklist[^>]*>.*?<\/section>/s
      |> Regex.run(html)
      |> List.first()
    end

    test "a stored sentinel row renders pending through the real normalizer",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = task_with_pending_commit_row!(column)

      {:ok, _view, html} = live(conn, ~p"/review")
      checklist = acceptance_section(html)

      assert checklist
      assert checklist =~ ~s(data-acceptance-checklist-pending="true")
      assert checklist =~ "hero-clock"
      assert checklist =~ "data-acceptance-checklist-pending-label"
      # Scoped to the checklist: hero-x-mark appears elsewhere in page chrome.
      refute checklist =~ "hero-x-mark"
    end

    test "the tally shows the pending row separately from the met count",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = task_with_pending_commit_row!(column)

      {:ok, _view, html} = live(conn, ~p"/review")
      checklist = acceptance_section(html)

      # One met of two, and the pending row is NOT folded into the numerator.
      assert checklist =~ "1/2"
      assert checklist =~ "data-acceptance-checklist-pending-tally"
      assert checklist =~ "(1 pending)"
    end

    test "the row stays machine-readable as not_met despite the pending styling",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = task_with_pending_commit_row!(column)

      {:ok, _view, html} = live(conn, ~p"/review")
      checklist = acceptance_section(html)

      # The presentation softens; the underlying verdict must not. This is what
      # keeps the carve-out a legibility change rather than a downgrade.
      assert checklist =~ ~s(data-acceptance-checklist-status="not_met")
    end

    test "an ordinary not_met row on the same page still renders red",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          acceptance_criteria: "The suite passes\nThe fix is committed",
          reviewer_result: %{
            "dispatched" => true,
            "status" => "changes_requested",
            "acceptance_criteria" => [
              %{
                "criterion" => "The suite passes",
                "status" => "not_met",
                "evidence" => "lib/a.ex:10 is genuinely broken"
              },
              %{
                "criterion" => "The fix is committed",
                "status" => "not_met",
                "evidence" => @sentinel <> "the operator's commit."
              }
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      checklist = acceptance_section(html)

      # Both treatments coexist in one checklist, which is the whole point:
      # the genuine failure keeps its red X, the scheduled one goes amber.
      assert checklist =~ "hero-x-mark"
      assert checklist =~ "hero-clock"
      assert checklist =~ "var(--st-blocked"
      assert checklist =~ "(1 pending)"
    end
  end

  describe "review_status_pill — direct from reviewer_result.status" do
    setup [:register_and_log_in_user]

    test "schema-1.0 status='approved' renders the green Approved pill",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{reviewer_result: %{"status" => "approved"}})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-detail-summary-status="approved")
      assert html =~ "Approved"
      assert html =~ "hero-check-circle"
    end

    test "schema-1.0 status='changes_requested' renders the red pill",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{reviewer_result: %{"status" => "changes_requested"}})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-detail-summary-status="changes_requested")
      assert html =~ "Changes requested"
      assert html =~ "hero-arrow-uturn-left"
    end

    test "unknown status string renders no pill at all",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{reviewer_result: %{"status" => "in_review"}})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-detail-summary-status"
    end
  end

  describe "review_status_pill — neutralized when no structured status (D56)" do
    setup [:register_and_log_in_user]

    test "structured acceptance_criteria 'not_met' without a status renders the neutral pill, never changes_requested",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "issues_found" => 0,
            "acceptance_criteria" => [
              %{"criterion" => "A", "status" => "met"},
              %{"criterion" => "B", "status" => "not_met"}
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ ~s(data-review-detail-summary-status="changes_requested")
      assert html =~ ~s(data-review-detail-summary-status="unavailable")
      assert html =~ "Review data unavailable"
    end

    test "legacy issues_found > 0 renders the neutral pill, never changes_requested",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "issues_found" => 2}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ ~s(data-review-detail-summary-status="changes_requested")
      assert html =~ ~s(data-review-detail-summary-status="unavailable")
      assert html =~ "Review data unavailable"
    end

    test "dispatched=true with no structured status renders the neutral pill, never approved",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "issues_found" => 0}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ ~s(data-review-detail-summary-status="approved")
      assert html =~ ~s(data-review-detail-summary-status="unavailable")
      assert html =~ "Review data unavailable"
    end

    test "skipped reviewer (dispatched=false) renders no pill",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => false, "reason" => "small_task_0_1_key_files"}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-detail-summary-status"
    end

    test "no reviewer_result at all renders no pill",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{reviewer_result: nil})

      {:ok, _view, html} = live(conn, ~p"/review")
      refute html =~ "data-review-detail-summary-status"
    end

    test "genuine status='changes_requested' with populated issues[] still renders changes_requested",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "status" => "changes_requested",
            "issues" => [
              %{
                "severity" => "critical",
                "category" => "pitfall",
                "description" => "Direct Ecto in LiveView"
              }
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-detail-summary-status="changes_requested")
      assert html =~ "Changes requested"
    end

    test "status='approved' with empty issues[] renders approved and does not contradict",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"status" => "approved", "issues" => []}
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-detail-summary-status="approved")
      refute html =~ ~s(data-review-detail-summary-status="changes_requested")
    end
  end

  describe "task_files — diff-panel file list sourcing" do
    setup [:register_and_log_in_user]

    test "lists paths from changed_files when actual_files_changed is empty",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "",
          changed_files: [
            %{"path" => "lib/new_only.ex", "diff" => "+ added"},
            %{"path" => "lib/another.ex", "diff" => nil}
          ]
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-diff-panel-file-path="lib/new_only.ex")
      assert html =~ ~s(data-review-diff-panel-file-path="lib/another.ex")
    end

    test "changed_files empty but files were changed shows the diff-missing banner, not a blind legacy list (W1659)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      # Legacy-only payload where the diff was lost: files were changed
      # (actual_files_changed present) but no changed_files arrived. Rather
      # than list those paths as blind, diff-less rows, ReviewLive now
      # replaces the panel with the explicit "Diff not uploaded" banner.
      # (The task_files/1 legacy-append union is still exercised by the
      # "deduplicates paths" test, where changed_files is non-empty.)
      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/legacy_one.ex, lib/legacy_two.ex",
          changed_files: []
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "data-review-diff-missing"
      refute html =~ ~s(data-review-diff-panel-file-path="lib/legacy_one.ex")
    end

    test "deduplicates paths that appear in both fields",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "lib/shared.ex, lib/legacy_only.ex",
          changed_files: [%{"path" => "lib/shared.ex", "diff" => "+ x"}]
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      # Each path should appear in the panel exactly once.
      shared_occurrences =
        html
        |> String.split(~s(data-review-diff-panel-file-path="lib/shared.ex"))
        |> length()
        |> Kernel.-(1)

      assert shared_occurrences == 1
      assert html =~ ~s(data-review-diff-panel-file-path="lib/legacy_only.ex")
    end

    test "silently skips changed_files entries that have no path",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          actual_files_changed: "",
          changed_files: [
            %{"path" => "lib/has_path.ex"},
            %{"diff" => "+ orphan"},
            %{"path" => ""}
          ]
        })

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~s(data-review-diff-panel-file-path="lib/has_path.ex")
      # The malformed entries don't blow up the render — only the valid one
      # appears as a clickable file row.
      assert html =~ "data-review-diff-panel"
      refute html =~ ~s(data-review-diff-panel-file-path="")
    end

    test "neither field populated renders the panel's empty-state",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{actual_files_changed: "", changed_files: []})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "No files changed."
    end
  end

  describe "summary_text fallback chain" do
    setup [:register_and_log_in_user]

    test "renders task.what when present", %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{what: "Specific what text", description: "ignored"})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "Specific what text"
    end

    test "falls back to task.description when :what is nil",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{what: nil, description: "Description-only text"})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "Description-only text"
    end

    test "treats empty-string :what as missing and uses description",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      _task = pending_task!(column, %{what: "", description: "Fallback fires"})

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "Fallback fires"
    end
  end

  describe "queue_subtitle pluralization + age suffix" do
    setup [:register_and_log_in_user]

    test "renders 'just now' when the oldest task is < 1 minute old",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)
      task = pending_task!(column, %{completed_by_agent: "Claude"})
      _ = backdate_waiting_since!(task, -2)

      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ ~r/just now/
    end

    test "no age suffix when there are no pending tasks",
         %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/review")
      assert html =~ "0 tasks waiting on you."
      refute html =~ "oldest"
    end
  end

  # Regression guard for the project_checks data-loss class of bug (G218):
  # the completion flow must persist reviewer_result.project_checks verbatim,
  # and the Review queue "Code review" panel renders only when that list is
  # non-empty. See KanbanWeb.CodeReviewPanel.checks_for/1 (the render gate) and
  # the `data-review-code-review-section` gate in ReviewLive.
  describe "code review panel — project_checks gating (W1050)" do
    setup [:register_and_log_in_user]

    test "renders the 'Code review' section and the checks when project_checks is non-empty",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "project_checks" => [
              %{
                "check" => "No direct Ecto queries in LiveViews",
                "status" => "met",
                "evidence" => "All queries live in context modules."
              },
              %{
                "check" => "All user-visible strings are translated",
                "status" => "not_met",
                "evidence" => "Hardcoded English string in the new template."
              }
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-code-review-section"
      assert html =~ "Code review"
      assert html =~ "data-review-code-review-row"
      assert html =~ "No direct Ecto queries in LiveViews"
      assert html =~ "All user-visible strings are translated"
      assert html =~ "data-review-code-review-status=\"met\""
      assert html =~ "data-review-code-review-status=\"not_met\""
    end

    test "renders a full checklist including not_applicable checks as N/A pills (W1058)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "project_checks" => [
              %{
                "check" => "No direct Ecto queries in LiveViews",
                "status" => "met",
                "evidence" => "All queries live in context modules."
              },
              %{
                "check" => "All user-facing strings are translated",
                "status" => "not_applicable",
                "evidence" => "No user-facing strings in this diff."
              }
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-code-review-section"
      assert html =~ "data-review-code-review-status=\"met\""
      assert html =~ "data-review-code-review-status=\"not_applicable\""
      assert html =~ "No user-facing strings in this diff."
      # Both checks render — the full checklist is shown, not just the applicable one.
      assert length(Regex.scan(~r/data-review-code-review-row/, html)) == 2
    end

    test "hides the section for an empty project_checks — the project has no CODE-REVIEW.md",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "status" => "approved", "project_checks" => []}
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      # The checklist is optional. An empty list means "this project has no
      # checklist", not "the reviewer truncated the list" — render nothing
      # rather than an incomplete-review warning.
      refute html =~ "data-review-code-review-section"
      refute html =~ "data-review-code-review-incomplete"
      refute html =~ "data-review-code-review-row"
    end

    test "hides the section when a dispatched review has no project_checks key",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "status" => "approved"}
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-code-review-section"
      refute html =~ "data-review-code-review-incomplete"
    end

    test "renders a short project_checks in full — no truncation warning",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => true,
            "status" => "approved",
            "project_checks" => [
              %{"check" => "No secret is committed", "status" => "met", "evidence" => "n/a"}
            ]
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      assert html =~ "data-review-code-review-section"
      assert html =~ "No secret is committed"
      refute html =~ "data-review-code-review-incomplete"
    end

    test "does NOT warn about project_checks for a skip-form (non-dispatched) review (W1071)",
         %{conn: conn, user: user} do
      %{column: column} = setup_review_column(user)

      _task =
        pending_task!(column, %{
          reviewer_result: %{
            "dispatched" => false,
            "reason" => "small_task_0_1_key_files",
            "summary" => "Skipped review for a tiny docs-only change, nothing to check here."
          }
        })

      {:ok, _view, html} = live(conn, ~p"/review")

      refute html =~ "data-review-code-review-incomplete"
    end

    test "reviewer_result.project_checks round-trips through completion persistence",
         %{user: user} do
      %{column: column} = setup_review_column(user)

      project_checks = [
        %{
          "check" => "Migrations are reversible",
          "status" => "met",
          "evidence" => "Uses change/0 with reversible primitives."
        }
      ]

      task =
        pending_task!(column, %{
          reviewer_result: %{"dispatched" => true, "project_checks" => project_checks}
        })

      # The JSONB field must persist project_checks verbatim — not strip it.
      reloaded = Tasks.get_task!(task.id)
      assert reloaded.reviewer_result["project_checks"] == project_checks

      # And the render gate must surface it from the persisted struct.
      assert KanbanWeb.CodeReviewPanel.checks_for(reloaded) == project_checks
    end

    test "checks_for/1 returns [] when project_checks is absent or empty" do
      assert KanbanWeb.CodeReviewPanel.checks_for(%{reviewer_result: %{"status" => "approved"}}) ==
               []

      assert KanbanWeb.CodeReviewPanel.checks_for(%{reviewer_result: %{"project_checks" => []}}) ==
               []

      assert KanbanWeb.CodeReviewPanel.checks_for(%{reviewer_result: nil}) == []
    end

    test "checks_for/1 reads the string-keyed reviewer_result branch" do
      checks = [%{"check" => "x", "status" => "met", "evidence" => "y"}]

      assert KanbanWeb.CodeReviewPanel.checks_for(%{
               "reviewer_result" => %{"project_checks" => checks}
             }) ==
               checks
    end
  end
end
