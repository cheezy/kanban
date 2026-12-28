defmodule KanbanWeb.TaskLive.ImportedFromComponentTest do
  use KanbanWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.TasksFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Imports
  alias Kanban.Imports.TaskLink.Display
  alias Kanban.Tasks
  alias KanbanWeb.LocalTime
  alias KanbanWeb.TaskLive.ImportedFromComponent
  alias KanbanWeb.TaskLive.ViewComponent

  setup :register_and_log_in_user

  setup %{user: user} do
    board = board_fixture(user)
    task = board |> column_fixture() |> task_fixture()
    %{board: board, task: Tasks.get_task_for_view(task.id)}
  end

  # Personal data a Jira issue can still carry once its accountId and
  # emailAddress keys are gone (section 12).
  @leaky %{
    "environment" =>
      "Ask ana.silva@acme.test or [~accountid:557058:f58131cb-b67d-43c7-b30d-6b58d40bd077]",
    "refused" => %{
      "Reviewer" => %{
        "displayName" => "Ana Silva",
        "self" =>
          "https://acme.atlassian.net/rest/api/3/user?accountId=712020%3Aa1b2c3d4-0000-4000-8000-000000000001"
      },
      "Approver" => "5b10ac8d82e05b22cc7d4ef5",
      "Watcher" => "ben%40acme.test",
      "Customer" =>
        "qm:3f1a2b3c-4d5e-4f60-8a7b-9c0d1e2f3a4b:0a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      # How the writer keeps a description it refused for a NUL byte.
      "description" => %{"base64" => Base.encode64("ping carla@acme.test\0")}
    }
  }

  @leaks [
    "carla@acme.test",
    Base.encode64("ping carla@acme.test\0"),
    "ana.silva@acme.test",
    "ben%40acme.test",
    "qm:3f1a2b3c",
    "557058:f58131cb",
    "712020%3Aa1b2c3d4",
    "5b10ac8d82e05b22cc7d4ef5",
    "accountid:557058"
  ]

  defp render_link(task, scope \\ nil) do
    render_component(ImportedFromComponent,
      id: ImportedFromComponent.dom_id(task.id),
      task: task,
      current_scope: scope
    )
  end

  defp open_task_view(conn, board, task) do
    {:ok, view, _html} = live(conn, ~p"/boards/#{board}")
    render_hook(view, "view_task", %{"id" => to_string(task.id)})
    # The board shows the task view on a delayed message; send it now.
    send(view.pid, {:show_task_modal, task.id})
    view
  end

  describe "task_link_for/2" do
    test "task_link_for/2 returns the link for an imported task",
         %{board: board, task: task, scope: scope} do
      link = task_link_fixture(board, task, unmapped: %{"story_points" => 3})

      assert %{id: id, key: "PAY-88", unmapped: %{"story_points" => 3}} =
               Imports.task_link_for(scope, task)

      assert id == link.id
      # Anyone who can see the task sees the link: no scope, or another user's.
      assert %{id: ^id} = Imports.task_link_for(nil, task)
      assert %{id: ^id} = Imports.task_link_for(user_scope_fixture(), task)
    end

    test "returns nil for a task that was not imported", %{task: task, scope: scope} do
      assert Imports.task_link_for(scope, task) == nil
    end

    test "returns nil when the link belongs to another board",
         %{user: user, task: task, scope: scope} do
      task_link_fixture(board_fixture(user), task)

      assert Imports.task_link_for(scope, task) == nil
    end

    test "returns nil for a task without its column, or anything else",
         %{board: board, task: task, scope: scope} do
      task_link_fixture(board, task)

      assert Imports.task_link_for(scope, %{task | column: %Ecto.Association.NotLoaded{}}) ==
               nil

      assert Imports.task_link_for(scope, nil) == nil
    end
  end

  describe "unmapped data" do
    test "Unmapped data is stripped of emails and account ids", %{board: board, task: task} do
      task_link_fixture(board, task, unmapped: @leaky)

      link = Imports.task_link_for(nil, task)
      stored = inspect(link.unmapped)
      html = render_link(task)

      for leak <- @leaks do
        refute stored =~ leak, "task_link_for/2 kept #{leak}"
        refute html =~ leak, "the panel rendered #{leak}"
      end

      refute html =~ ~r/[\w.+-]+(@|%40)acme\.test/
      assert link.unmapped["refused"]["Reviewer"]["displayName"] == "Ana Silva"
      assert html =~ "Ana Silva"
      assert html =~ Display.redacted()
      assert html =~ "accountId=" <> Display.redacted()
    end

    test "a value is rendered escaped", %{board: board, task: task} do
      task_link_fixture(board, task, unmapped: %{"environment" => "<script>alert(1)</script>"})

      html = render_link(task)

      refute html =~ "<script>"
      assert html =~ "&lt;script&gt;"
    end
  end

  describe "the line and the panel" do
    test "Task view shows the line and the collapsed panel",
         %{conn: conn, board: board, task: task} do
      task_link_fixture(board, task, unmapped: %{"story_points" => 5, "resolution" => "Fixed"})

      view = open_task_view(conn, board, task)

      assert has_element?(view, "[data-imported-from-line]", "Imported from")
      assert has_element?(view, "[data-imported-from-line] [data-imported-from-key]", "PAY-88")
      assert has_element?(view, "details[data-imported-from-panel]")
      refute has_element?(view, "details[data-imported-from-panel][open]")
      assert has_element?(view, "[data-imported-from-panel] dt", "Story points")
      assert has_element?(view, "[data-imported-from-panel] dd", "Fixed")
    end

    test "a task that was not imported shows no line and no panel", %{board: board, task: task} do
      html =
        render_component(ViewComponent,
          id: "task-view",
          task_id: task.id,
          board_id: board.id,
          field_visibility: %{}
        )

      assert html =~ task.title
      refute html =~ "data-imported-from-line"
      refute html =~ "data-imported-from-panel"
      refute html =~ "Imported from"
    end

    test "the key links to the Jira issue in a new tab", %{board: board, task: task} do
      task_link_fixture(board, task)

      html = render_link(task)

      assert html =~ ~s(href="https://acme.atlassian.net/browse/PAY-88")
      assert html =~ ~s(rel="noopener noreferrer")
      assert html =~ LocalTime.format(Imports.task_link_for(nil, task).inserted_at, :short_date)
    end

    test "a site or key that is not Jira's is shown as text, never as a link",
         %{board: board, task: task} do
      task_link_fixture(board, task, source_site: "javascript:alert(1)//acme.atlassian.net")

      html = render_link(task)

      refute html =~ "<a"
      refute html =~ "href="
      assert html =~ "PAY-88"
    end

    test "a link with no key says Jira", %{board: board, task: task} do
      task_link_fixture(board, task, key: nil)

      assert render_link(task) =~ ~r/data-imported-from-key[^>]*>\s*Jira\s*</
    end

    test "an empty unmapped map shows the line and no panel", %{board: board, task: task} do
      task_link_fixture(board, task)

      html = render_link(task)

      assert html =~ "data-imported-from-line"
      refute html =~ "data-imported-from-panel"
    end

    test "dates, estimates and booleans are formatted", %{board: board, task: task} do
      task_link_fixture(board, task,
        unmapped: %{
          "due_date" => "2026-03-14",
          "time_estimate_seconds" => 5400,
          "Flagged" => true,
          "Resolved at" => "2026-03-15T09:30:00.000+0000"
        }
      )

      html = render_link(task)

      assert html =~ LocalTime.format(~D[2026-03-14], :date)
      assert html =~ "Due date"
      assert html =~ "Original estimate"
      assert html =~ "1h 30m"
      assert html =~ "Yes"
      assert html =~ LocalTime.format(~U[2026-03-15 09:30:00.000Z], :datetime)
    end

    test "deep nesting and long lists are cut", %{board: board, task: task} do
      deep = Enum.reduce(1..10, "bottom", fn level, acc -> %{"level #{level}" => acc} end)
      long = Enum.map(1..60, &"label-#{&1}")

      task_link_fixture(board, task, unmapped: %{"Deep" => deep, "refused_labels" => long})

      html = render_link(task)

      assert html =~ "Nested data not shown"
      refute html =~ "bottom"
      assert html =~ "label-50"
      refute html =~ "label-51"
      assert html =~ "and 10 more"
    end

    test "long values and Jira field names are cut", %{board: board, task: task} do
      long_key = String.duplicate("k", 2_100)
      task_link_fixture(board, task, unmapped: %{long_key => String.duplicate("v", 2_100)})

      html = render_link(task)

      assert html =~ String.duplicate("k", 2_000) <> "…"
      refute html =~ String.duplicate("k", 2_001)
      assert html =~ String.duplicate("v", 2_000) <> "…"
      refute html =~ String.duplicate("v", 2_001)
    end

    test "the line and the panel are translated", %{board: board, task: task} do
      task_link_fixture(board, task, unmapped: %{"story_points" => 2})
      Gettext.put_locale(KanbanWeb.Gettext, "de")

      html = render_link(task)

      refute html =~ "Imported from"
      refute html =~ "Story points"
      refute html =~ "Jira data not mapped to Stride"
    end
  end

  describe "files not copied" do
    defp not_copied(id, reason, filename \\ "shot.png"),
      do: %{"id" => id, "filename" => filename, "reason" => reason}

    test "lists each file with its reason and a link to Jira", %{board: board, task: task} do
      files = [not_copied("10019", "too_many_files"), not_copied("x/../y", "quota", "b.txt")]

      task_link_fixture(board, task,
        unmapped: %{"files_not_copied" => files, "resolution" => "Fixed"}
      )

      document = task |> render_link() |> LazyHTML.from_fragment()
      panel = LazyHTML.query(document, "[data-imported-from-panel]")

      assert panel |> LazyHTML.query("[data-files-not-copied]") |> LazyHTML.text() =~
               "Files not copied from Jira"

      items = panel |> LazyHTML.query("[data-file-not-copied]") |> Enum.map(&LazyHTML.text/1)
      assert [first, second] = items
      assert first =~ "shot.png"
      assert first =~ "A task can hold at most"
      assert second =~ "b.txt"
      # Of when it was copied: there may be room for it by now.
      assert second =~ "Attachment storage ran out while this import's files were being copied."

      # Only an id that is Jira's becomes a link, to the link's own site.
      links = LazyHTML.query(panel, "[data-file-not-copied] a")

      assert LazyHTML.attribute(links, "href") ==
               ["https://acme.atlassian.net/rest/api/3/attachment/content/10019"]

      assert LazyHTML.attribute(links, "rel") == ["noopener noreferrer"]

      # The list replaces the raw entry.
      refute LazyHTML.text(panel) =~ "files_not_copied"
      assert LazyHTML.text(panel) =~ "Fixed"
    end

    test "every reason has its own sentence", %{board: board, task: task} do
      reasons =
        ~w(bad_name empty type_not_stored type_mismatch too_large too_many_files link_only plan) ++
          ~w(quota failed)

      files = Enum.with_index(reasons, &not_copied("#{&2}", &1))
      task_link_fixture(board, task, unmapped: %{"files_not_copied" => files})

      sentences =
        task
        |> render_link()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("[data-file-not-copied] > span")
        |> Enum.map(&(&1 |> LazyHTML.text() |> String.trim()))

      assert length(sentences) == length(reasons)
      assert Enum.uniq(sentences) == sentences
      assert "This file could not be copied from Jira." in sentences
      assert "This import was set to leave its files in Jira." in sentences
      # The code covers both, so no limit is named as the reason.
      assert "This file is over the size limit, or larger than Jira reported." in sentences
    end

    test "a name is escaped, cleaned, hides an email, and may be missing",
         %{board: board, task: task} do
      files = [
        not_copied("1", "failed", "<b>x</b>.png"),
        not_copied("2", "failed", "from ana@acme.test.txt"),
        not_copied("3", "bad_name", nil)
      ]

      task_link_fixture(board, task, unmapped: %{"files_not_copied" => files})
      html = render_link(task)

      refute html =~ "<b>x"
      refute html =~ "ana@acme"
      assert html =~ "unnamed file"
    end

    test "a long list is cut", %{board: board, task: task} do
      files = for n <- 1..55, do: not_copied("#{n}", "failed", "f#{n}.txt")
      task_link_fixture(board, task, unmapped: %{"files_not_copied" => files})
      html = render_link(task)

      assert html =~ "f50.txt"
      refute html =~ "f51.txt"
      assert html =~ "and 5 more"
    end

    test "is translated", %{board: board, task: task} do
      files = [not_copied("1", "failed"), not_copied("2", "bad_name")]
      task_link_fixture(board, task, unmapped: %{"files_not_copied" => files})
      english = render_link(task)

      for locale <- ~w(de es fr ja pt zh) do
        Gettext.put_locale(KanbanWeb.Gettext, locale)
        html = render_link(task)

        for text <- [
              "Files not copied from Jira",
              "This file could not be copied",
              "This file name"
            ] do
          assert english =~ text
          refute html =~ text, "#{locale}: #{text}"
        end
      end
    end
  end

  describe "Written from" do
    defp signed_off_rewrite(board) do
      workspace = org_workspace_fixture(organization_fixture())
      run = run_fixture(workspace, status: :imported)
      rewrite_fixture(run, board, status: :signed_off)
    end

    defp cite(rewrite, task, key, id, lines) do
      source_link_fixture(rewrite, task,
        external_id: id,
        external_key: key,
        external_url: "https://acme.atlassian.net/browse/" <> key,
        covered_lines: lines
      )
    end

    test "Written from lists every cited key", %{conn: conn, board: board, task: task} do
      rewrite = signed_off_rewrite(board)
      cite(rewrite, task, "PAY-91", "10091", ["p-1"])
      cite(rewrite, task, "PAY-88", "10088", ["description", "p-2", "c-1"])

      assert [%{key: "PAY-88", line_count: 3}, %{key: "PAY-91", line_count: 1}] =
               Imports.source_links_for(nil, task)

      view = open_task_view(conn, board, task)

      assert has_element?(view, "[data-written-from-line]", "Written from")
      assert has_element?(view, "[data-written-from-line] [data-written-from-key]", "PAY-88")
      assert has_element?(view, "[data-written-from-line] [data-written-from-key]", "PAY-91")
      assert has_element?(view, "details[data-written-from-panel]")
      refute has_element?(view, "details[data-written-from-panel][open]")

      assert has_element?(
               view,
               ~s([data-written-from-source] a[href="https://acme.atlassian.net/browse/PAY-88"]),
               "PAY-88"
             )

      assert has_element?(view, "[data-written-from-source]", "3 lines cited")
      assert has_element?(view, "[data-written-from-source]", "1 line cited")
      refute has_element?(view, "[data-imported-from-line]")
    end

    test "keys are escaped and open in a new tab; a stored URL that is not a web URL is text",
         %{board: board, task: task} do
      rewrite = signed_off_rewrite(board)

      source_link_fixture(rewrite, task,
        external_id: "1",
        external_key: "<b>PAY-1</b>",
        external_url: "https://acme.atlassian.net/browse/PAY-1",
        covered_lines: ["p"]
      )

      bad = cite(rewrite, task, "PAY-2", "2", ["p"])

      # The changeset refuses such a URL; one stored by other means is still not linked.
      bad
      |> Ecto.Changeset.change(external_url: "javascript:alert(1)")
      |> Kanban.Repo.update!()

      html = render_link(task)

      assert html =~ "&lt;b&gt;PAY-1&lt;/b&gt;"
      refute html =~ "<b>PAY-1</b>"
      assert html =~ ~s(rel="noopener noreferrer")
      refute html =~ "javascript:"
      assert html =~ ~r/<span[^>]*data-written-from-key[^>]*>PAY-2</
    end

    test "a task that was not written from Jira shows no Written from", %{task: task} do
      html = render_link(task)
      refute html =~ "data-written-from-line"
      refute html =~ "Written from"
    end

    test "Written from is translated", %{board: board, task: task} do
      cite(signed_off_rewrite(board), task, "PAY-88", "10088", ["p"])
      Gettext.put_locale(KanbanWeb.Gettext, "de")

      html = render_link(task)

      assert html =~ "PAY-88"
      refute html =~ "Written from"
      refute html =~ "Jira issues this task was written from"
      refute html =~ "line cited"
    end
  end
end
