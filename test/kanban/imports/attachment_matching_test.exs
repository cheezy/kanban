defmodule Kanban.Imports.AttachmentMatchingTest do
  @moduledoc """
  Which comment a copied Jira file ends up on, which files are never copied,
  and the choice to copy none, from the Jira issue as it was sent to the
  board (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, section 14.3).
  """
  # Not async: tests swap the application-wide storage adapter, and feature
  # flags are global.
  use Kanban.DataCase, async: false
  use Oban.Testing, repo: Kanban.Repo

  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.Scope
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.FeatureFlags
  alias Kanban.Imports
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.CommentMatch
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.Attachments.Stranded
  alias Kanban.Imports.Connection
  alias Kanban.Imports.FileChoice
  alias Kanban.Imports.Rewrite
  alias Kanban.Imports.Rewrite.Freeze
  alias Kanban.Imports.RewriteFile
  alias Kanban.Imports.Sources.JiraCloud.Client
  alias Kanban.Imports.Sources.JiraCloud.Normalize
  alias Kanban.Imports.TaskLink
  alias Kanban.Imports.Workers.AttachmentWorker
  alias Kanban.Imports.Workers.RewriteFileWorker
  alias Kanban.Imports.Writer
  alias Kanban.Tasks.TaskComment

  @site "https://example-site.atlassian.net"
  @visibility %{"type" => "role", "value" => "Administrators"}

  setup do
    use_hook_storage()

    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    :ok = FeatureFlags.enable_for_user(:jira_import, admin)
    workspace = org_workspace_fixture(organization)
    connection = connection_fixture(workspace, admin, %{site_url: @site})

    ctx = %{
      organization: organization,
      admin: admin,
      workspace: workspace,
      connection: connection
    }

    # Every request to Jira is sent to the test; each file holds its id.
    test_pid = self()

    Req.Test.stub(Client, fn conn ->
      id = List.last(conn.path_info)
      send(test_pid, {:requested, id})
      Plug.Conn.send_resp(conn, 200, "f#{id}")
    end)

    Map.put(ctx, :run, run(ctx, %{}))
  end

  # -- helpers -----------------------------------------------------------------

  defp run(ctx, options, status \\ :importing) do
    run_fixture(ctx.workspace, %{
      status: status,
      connection_id: ctx.connection.id,
      created_by_id: ctx.admin.id,
      options: options
    })
  end

  defp choose(user, run, choice),
    do: user |> Scope.for_user() |> Imports.choose_files(run, choice)

  defp media(alt),
    do: %{
      "type" => "mediaSingle",
      "content" => [%{"type" => "media", "attrs" => %{"type" => "file", "alt" => alt}}]
    }

  defp text(text),
    do: %{"type" => "paragraph", "content" => [%{"type" => "text", "text" => text}]}

  defp comment(id, nodes, extra \\ %{}) do
    Map.merge(
      %{
        "id" => id,
        "created" => "2026-10-02T09:00:00.000+0000",
        "author" => %{"accountId" => "a", "displayName" => "Jane Doe"},
        "body" => %{"type" => "doc", "version" => 1, "content" => List.wrap(nodes)}
      },
      extra
    )
  end

  defp hidden(id, nodes), do: comment(id, nodes, %{"visibility" => @visibility})

  # The started story STRA-51 as Jira sends it, normalised as a fetch does.
  # `files` are `{id, name}`.
  defp item(files, comments) do
    attachments =
      for {id, name} <- files do
        %{
          "id" => id,
          "filename" => name,
          "size" => byte_size("f#{id}"),
          "mimeType" => "text/plain",
          "created" => "2026-10-01T09:00:00.000+0000"
        }
      end

    issue = %{
      "id" => "50051",
      "key" => "STRA-51",
      "fields" => %{
        "summary" => "Pay invoices",
        "created" => "2026-10-01T09:00:00.000+0000",
        "issuetype" => %{"name" => "Story", "hierarchyLevel" => 0},
        "status" => %{
          "id" => "3",
          "name" => "In Progress",
          "statusCategory" => %{"key" => "indeterminate"}
        },
        "comment" => %{"comments" => comments, "total" => length(comments)},
        "attachment" => attachments
      }
    }

    {:ok, item} = Normalize.issue(issue, Normalize.context(site_url: @site))
    item
  end

  # The board is written, but its files are not copied yet.
  defp write(ctx, run, items) do
    stage_full_items(run, List.wrap(items))
    {:ok, %{board: board} = summary} = Writer.write_board(run, "STRA", ctx.admin)
    :ok = Imports.Attachments.after_write(run, "STRA", {:ok, summary})
    board.id
  end

  defp copy(run, board_id),
    do: perform_job(AttachmentWorker, %{run_id: run.id, board_id: board_id})

  defp link(run), do: Repo.get_by!(TaskLink, run_id: run.id, key: "STRA-51")

  # The comment ids of the task's files, by name.
  defp on_comments(run) do
    task_id = link(run).task_id

    from(a in TaskAttachment, where: a.task_id == ^task_id, select: {a.filename, a.comment_id})
    |> Repo.all()
    |> Map.new()
  end

  defp comment_with(run, text) do
    task_id = link(run).task_id
    comments = from(c in TaskComment, where: c.task_id == ^task_id) |> Repo.all()
    Enum.find(comments, &(&1.content =~ text)) || flunk("no comment with #{text}")
  end

  defp reasons(run), do: run |> link() |> NotCopied.list() |> Map.new(&{&1.filename, &1.reason})

  defp stored, do: Repo.aggregate(TaskAttachment, :count) + Repo.aggregate(AttachmentLink, :count)

  # -- the comment of a file -----------------------------------------------------

  describe "the comment of a file" do
    test "Comment matched by the media node's `alt`", ctx do
      item =
        item([{"1", "login error.txt"}, {"2", "spec.txt"}], [
          comment("901", text("First words")),
          comment("902", [text("It fails"), media("login error.txt")])
        ])

      board_id = write(ctx, ctx.run, item)
      assert :ok = copy(ctx.run, board_id)

      shows = comment_with(ctx.run, "It fails")

      assert on_comments(ctx.run) == %{"login error.txt" => shows.id, "spec.txt" => nil}

      # The import attachment link remembers the comment too.
      links = from(l in AttachmentLink, select: {l.external_id, l.comment_id}) |> Repo.all()
      assert Map.new(links) == %{"1" => shows.id, "2" => nil}
    end

    test "of two files with the same name on one issue, neither gets the comment", ctx do
      item =
        item([{"1", "shot.txt"}, {"2", "shot.txt"}, {"3", "other.txt"}], [
          comment("902", [media("shot.txt"), media("other.txt")])
        ])

      board_id = write(ctx, ctx.run, item)
      assert :ok = copy(ctx.run, board_id)

      shows = from(c in TaskComment, select: c.id) |> Repo.one!()
      rows = from(a in TaskAttachment, select: {a.filename, a.comment_id}) |> Repo.all()

      assert Enum.sort(rows) ==
               [{"other.txt", shows}, {"shot.txt", nil}, {"shot.txt", nil}]
    end

    test "a file that two comments show goes on the task", ctx do
      item =
        item([{"1", "shot.txt"}], [
          comment("901", media("shot.txt")),
          comment("902", media("shot.txt"))
        ])

      board_id = write(ctx, ctx.run, item)
      assert :ok = copy(ctx.run, board_id)
      assert on_comments(ctx.run) == %{"shot.txt" => nil}
    end

    test "a comment deleted before the copy leaves its file on the task", ctx do
      item = item([{"1", "shot.txt"}], [comment("902", media("shot.txt"))])
      board_id = write(ctx, ctx.run, item)
      Repo.delete_all(TaskComment)

      assert :ok = copy(ctx.run, board_id)
      assert on_comments(ctx.run) == %{"shot.txt" => nil}
      assert reasons(ctx.run) == %{}
    end

    test "a comment on another task is never used", ctx do
      item = item([{"1", "shot.txt"}], [comment("902", media("shot.txt"))])
      other = jira_item("STRA-52", status: jira_status(:in_progress))
      write(ctx, ctx.run, [item, other])

      link = link(ctx.run)
      file = hd(item.attachments)
      own = Repo.one!(TaskComment)
      assert link.snapshot["comments"] == %{"902" => own.id}
      assert CommentMatch.comment_id(link, file) == own.id

      other_task = Repo.get_by!(TaskLink, run_id: ctx.run.id, key: "STRA-52").task_id
      assert CommentMatch.comment_id(%{link | task_id: other_task}, file) == nil
    end

    test "a link without what the comments became, or a file no comment shows, gives none" do
      file = %{comment_external_id: "902"}
      link = %TaskLink{task_id: 1, snapshot: %{"v" => 1}}

      assert CommentMatch.comment_id(link, file) == nil

      for comments <- [%{}, %{"902" => "seven"}, []] do
        assert CommentMatch.comment_id(%{link | snapshot: %{"comments" => comments}}, file) == nil
      end

      link = %{link | snapshot: %{"comments" => %{"902" => 7}}}
      assert CommentMatch.comment_id(link, %{comment_external_id: nil}) == nil
      assert CommentMatch.comment_id(%{link | task_id: nil}, file) == nil
    end
  end

  describe "a file of a restricted comment" do
    test "Restricted-only skipped", ctx do
      item =
        item([{"1", "salaries.txt"}, {"2", "plan.txt"}], [
          hidden("901", media("salaries.txt")),
          comment("902", media("plan.txt"))
        ])

      assert [%{restricted?: true, comment_external_id: nil}, %{restricted?: false}] =
               item.attachments

      board_id = write(ctx, ctx.run, item)

      assert {:ok, :settled, %{copied: 1, restricted: 1, linked: 0, failed: 0}} =
               Imports.Attachments.run(ctx.run.id, board_id, last?: true)

      # Not copied, not asked for and not listed, by name or otherwise.
      assert %{"plan.txt" => comment_id} = files = on_comments(ctx.run)
      assert map_size(files) == 1
      assert is_integer(comment_id)
      assert_received {:requested, "2"}
      refute_received {:requested, "1"}
      assert reasons(ctx.run) == %{}
      refute inspect(link(ctx.run)) =~ "salaries"
    end

    test "is not listed when no file is copied either", ctx do
      run = run(ctx, %{"files" => "link_only"})
      item = item([{"1", "salaries.txt"}], [hidden("901", media("salaries.txt"))])
      board_id = write(ctx, run, item)

      assert :ok = copy(run, board_id)
      assert reasons(run) == %{}
      refute inspect(link(run)) =~ "salaries"
    end
  end

  # -- the choice ----------------------------------------------------------------

  describe "Link to Jira only" do
    test "Link to Jira only copies nothing", ctx do
      run = run(ctx, %{"files" => "link_only"})

      item =
        item([{"1", "shot.txt"}, {"2", "archive.zip"}], [comment("902", media("shot.txt"))])

      # The rule that refuses a file whatever the choice keeps its reason.
      item = put_in(item.attachments, Enum.map(item.attachments, &zip/1))
      board_id = write(ctx, run, item)

      assert {:ok, :settled, %{copied: 0, bytes: 0, linked: 2, failed: 0}} =
               Imports.Attachments.run(run.id, board_id, [])

      assert stored() == 0
      refute_received {:requested, _id}
      # The connection to Jira was not even looked up.
      assert Repo.reload!(ctx.connection).last_used_at == ctx.connection.last_used_at
      assert reasons(run) == %{"shot.txt" => "link_only", "archive.zip" => "type_not_stored"}

      # Nothing is left for the daily job to start again.
      later = DateTime.add(DateTime.utc_now(), 3, :hour)
      Repo.delete_all(Oban.Job)
      Stranded.requeue(later)
      assert all_enqueued(worker: AttachmentWorker) == []
    end

    test "needs no connection to Jira", ctx do
      run = run(ctx, %{"files" => "link_only"})
      board_id = write(ctx, run, item([{"1", "shot.txt"}], []))
      Repo.delete_all(Connection)

      assert :ok = copy(run, board_id)
      assert reasons(run) == %{"shot.txt" => "link_only"}
    end

    test "a job that crashed still records the choice, not a failure", ctx do
      run = run(ctx, %{"files" => "link_only"})
      board_id = write(ctx, run, item([{"1", "shot.txt"}], []))

      assert :ok = Imports.Attachments.give_up(run.id, board_id)
      assert reasons(run) == %{"shot.txt" => "link_only"}
    end

    test "copies no file of the issues to rewrite, and lists them in the bundle", ctx do
      run = run(ctx, %{"files" => "link_only"})
      files = item([{"1", "shot.txt"}], []).attachments

      items = [
        jira_item("STRA-50", kind: :epic, source_type: "Epic"),
        jira_item("STRA-53", jira_under("STRA-50") ++ [attachments: files])
      ]

      board_id = write(ctx, run, items)
      assert %{frozen: 1, copying: 0, failed: 0} = Freeze.freeze_board(run, board_id)

      assert all_enqueued(worker: RewriteFileWorker) == []
      assert Repo.aggregate(RewriteFile, :count) == 0

      rewrite = Repo.get_by!(Rewrite, run_id: run.id, group_key: "STRA-50")
      bundle = Jason.decode!(rewrite.bundle_json)
      assert bundle["files"] == []

      assert [%{"key" => "STRA-53", "filename" => "shot.txt", "reason" => "link_only"}] =
               bundle["files_not_copied"]

      refute_received {:requested, _id}
    end

    defp zip(%{filename: "archive.zip"} = file), do: %{file | mime_type: "application/zip"}
    defp zip(file), do: file
  end

  describe "FileChoice.choose/4" do
    test "stores the choice beside the others, and takes it back", ctx do
      left = %{"left_in_jira" => %{"STRA-1" => %{"reason" => "Later"}}}
      run = run(ctx, left, :fetched)
      refute FileChoice.link_only?(run)

      assert {:ok, chosen} = choose(ctx.admin, run, :link_only)
      assert Imports.link_only?(chosen)
      assert Repo.reload!(run).options == Map.put(left, "files", "link_only")

      # The struct the caller holds may be older than the row.
      assert {:ok, back} = choose(ctx.admin, run, :copy)
      refute Imports.link_only?(back)
      assert Repo.reload!(run).options == left
    end

    test "any other stored value copies", ctx do
      for options <- [%{}, %{"files" => "copy"}, %{"files" => true}, %{"files" => nil}] do
        refute FileChoice.link_only?(%{ctx.run | options: options})
      end
    end

    test "is refused once Import was pressed, or when the run is gone", ctx do
      assert {:error, :not_fetched} = choose(ctx.admin, ctx.run, :link_only)
      assert Repo.reload!(ctx.run).options == %{}

      gone = run(ctx, %{}, :fetched)
      Repo.delete!(gone)
      assert {:error, :stale} = choose(ctx.admin, gone, :link_only)
    end

    test "is refused for anyone but an org-admin", ctx do
      run = run(ctx, %{}, :fetched)
      member = user_fixture()
      organization_member_fixture(ctx.organization, member, :member)
      workspace_member_fixture(ctx.workspace, member, :member)
      :ok = FeatureFlags.enable_for_user(:jira_import, member)

      assert {:error, :forbidden} = choose(member, run, :link_only)
      assert {:error, :user_unavailable} = choose(nil, run, :link_only)
      assert Repo.reload!(run).options == %{}
    end
  end
end
