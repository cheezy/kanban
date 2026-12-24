defmodule Kanban.Attachments.ImportFileTest do
  @moduledoc """
  `Kanban.Attachments.import_attachment/4` and `import_room/1`: one file
  downloaded from Jira onto one imported task.
  """
  # Not async: tests swap the application-wide storage adapter, attachment
  # limits and plan enforcement.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage, only: [use_hook_storage: 0]
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers

  alias Kanban.Attachments
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Tasks.TaskComment
  alias Kanban.Workspaces.Workspace

  @uploaded [:kanban, :attachment, :uploaded]
  @refused [:kanban, :attachment, :upload_refused]
  @feature_refused [:kanban, :plan, :feature_refused]

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)
    on_exit(fn -> restore_limits(previous) end)

    board = board_fixture(user_fixture())
    run = run_fixture(Repo.get!(Workspace, board.workspace_id), status: :imported)
    task = board |> column_fixture() |> task_fixture()
    link = task_link_fixture(board, task, run_id: run.id)
    %{author: user_fixture(), board: board, run: run, task: task, link: link}
  end

  defp restore_limits({:ok, limits}), do: Application.put_env(:kanban, Limits, limits)
  defp restore_limits(:error), do: Application.delete_env(:kanban, Limits)

  defp put_limits(limits) do
    current = Application.get_env(:kanban, Limits, [])
    Application.put_env(:kanban, Limits, Keyword.merge(current, limits))
  end

  defp upload(bytes, attrs \\ %{}) do
    {:ok, path} = Plug.Upload.random_file("import-file-test")
    File.write!(path, bytes)
    Map.merge(%{path: path, filename: "notes.txt", content_type: "text/plain"}, Map.new(attrs))
  end

  defp import_file(ctx, external_id \\ "77", upload \\ nil, source \\ %{}),
    do: Attachments.import_attachment(ctx.link, external_id, upload || upload("notes"), source)

  # Runs `fun` once, when the next file has been put in storage and its row is
  # not written yet: what another job does meanwhile.
  defp meanwhile(fun) do
    Process.put(:on_put, fn key, source, opts ->
      Process.delete(:on_put)
      result = Local.put(key, source, opts)
      fun.()
      result
    end)
  end

  defp stored,
    do: {Repo.aggregate(TaskAttachment, :count), Repo.aggregate(AttachmentLink, :count)}

  describe "import_attachment/4" do
    test "stores the file with its Jira author and time, and its link", ctx do
      attach_telemetry(@uploaded)
      source = %{uploaded_by_id: ctx.author.id, uploaded_at: ~U[2024-05-06 07:08:09.999Z]}

      assert {:ok, %TaskAttachment{} = attachment} = import_file(ctx, "77", nil, source)

      assert %{
               filename: "notes.txt",
               inserted_at: ~N[2024-05-06 07:08:09],
               comment_id: nil
             } = attachment

      assert attachment.task_id == ctx.task.id
      assert attachment.uploaded_by_id == ctx.author.id

      row = Repo.get_by!(AttachmentLink, task_attachment_id: attachment.id)

      assert {row.task_id, row.board_id, row.run_id, row.source_site, row.external_id} ==
               {ctx.task.id, ctx.board.id, ctx.run.id, ctx.link.source_site, "77"}

      # The author did not act in Stride, so no user id is sent.
      assert_received {:telemetry_event, @uploaded, _counts, %{source: :import} = metadata}
      refute Map.has_key?(metadata, :user_id)
    end

    test "puts the file and its link on the comment it is given", ctx do
      comment = Repo.insert!(%TaskComment{task_id: ctx.task.id, content: "See the notes"})

      assert {:ok, attachment} = import_file(ctx, "77", nil, %{comment_id: comment.id})
      assert {attachment.task_id, attachment.comment_id} == {ctx.task.id, comment.id}
      assert Repo.one!(AttachmentLink).comment_id == comment.id
    end

    test "a comment that is gone may be tried again, and nothing is kept", ctx do
      comment = Repo.insert!(%TaskComment{task_id: ctx.task.id, content: "See the notes"})
      Repo.delete!(comment)

      assert {:error, :not_found} = import_file(ctx, "77", nil, %{comment_id: comment.id})
      assert stored() == {0, 0}
    end

    test "without a Jira time the row has the time of the copy", ctx do
      assert {:ok, attachment} = import_file(ctx)
      assert abs(NaiveDateTime.diff(attachment.inserted_at, NaiveDateTime.utc_now())) < 60
      assert attachment.uploaded_by_id == nil
    end

    test "takes the file off the list of those not copied, and no other", ctx do
      entries = for id <- ["77", "78"], do: %{id: id, filename: "f#{id}.txt", reason: :failed}
      :ok = NotCopied.record(ctx.link.id, entries)

      assert {:ok, _attachment} = import_file(ctx)
      assert [%{id: "78"}] = ctx.link |> Repo.reload!() |> NotCopied.list()
    end

    test "gives a file to a task once, also after it was removed", ctx do
      assert {:ok, attachment} = import_file(ctx)

      # Refused before the file is put in storage.
      Process.put(:on_put, fn _key, _source, _opts -> flunk("stored again") end)
      assert import_file(ctx) == {:error, :already_copied}

      Repo.delete!(attachment)
      assert import_file(ctx) == {:error, :already_copied}
      assert stored() == {0, 1}

      Process.delete(:on_put)
      assert {:ok, _other} = import_file(ctx, "78")
    end

    test "a job that loses the race to store a file leaves nothing behind", ctx do
      # The other job's link commits after this one looked for it.
      meanwhile(fn -> assert {:ok, _attachment} = import_file(ctx) end)

      assert import_file(ctx) == {:error, :already_copied}
      assert stored() == {1, 1}
    end

    test "a limit reached by the same file is no refusal of it", ctx do
      attach_telemetry(@refused)
      put_limits(max_files_per_task: 1)
      meanwhile(fn -> assert {:ok, _attachment} = import_file(ctx) end)

      assert import_file(ctx) == {:error, :already_copied}
      refute_received {:telemetry_event, @refused, _counts, _metadata}

      assert import_file(ctx, "78") == {:error, :too_many_files}
      assert_received {:telemetry_event, @refused, _counts, %{reason: :too_many_files}}
    end

    test "a store that fails for a file another job stored is no refusal of it", ctx do
      attach_telemetry(@refused)

      Process.put(:on_put, fn _key, _source, _opts ->
        Process.delete(:on_put)
        assert {:ok, _attachment} = import_file(ctx)
        {:error, :unavailable}
      end)

      assert import_file(ctx) == {:error, :already_copied}
      assert stored() == {1, 1}
      refute_received {:telemetry_event, @refused, _counts, _metadata}

      Process.put(:on_put, fn _key, _source, _opts -> {:error, :unavailable} end)
      assert import_file(ctx, "78") == {:error, :storage_unavailable}
      assert_received {:telemetry_event, @refused, _counts, %{reason: :storage_unavailable}}
    end

    test "a file copied before is no refusal by the plan the board has lost", ctx do
      assert {:ok, _attachment} = import_file(ctx)
      attach_telemetry(@feature_refused)
      enforce_plans()

      assert import_file(ctx) == {:error, :already_copied}
      refute_received {:telemetry_event, @feature_refused, _counts, _metadata}

      assert import_file(ctx, "78") == {:error, {:plan_required, :attachments}}
      assert_received {:telemetry_event, @feature_refused, _counts, _metadata}
    end

    test "refuses a disguised file, and keeps no link to it", ctx do
      attach_telemetry(@refused)
      upload = upload("MZ program", filename: "a.png", content_type: "image/png")

      assert import_file(ctx, "77", upload) == {:error, :type_mismatch}
      assert stored() == {0, 0}
      assert_received {:telemetry_event, @refused, _counts, %{source: :import}}
    end

    test "refuses a file past the quota", ctx do
      put_limits(organization_quota_bytes: 3, board_quota_bytes: 3)
      assert import_file(ctx) == {:error, :quota_exceeded}
      assert stored() == {0, 0}
    end

    test "refuses a file for a board whose plan has no attachments", ctx do
      enforce_plans()
      assert import_file(ctx) == {:error, {:plan_required, :attachments}}
      refute_received {:storage_put, _key}
    end

    test "refuses a file for a run that is not importing or imported, or is gone", ctx do
      for status <- [:undone, :cancelled, :failed] do
        ctx.run |> Ecto.Changeset.change(status: status) |> Repo.update!()
        assert import_file(ctx) == {:error, :import_closed}
      end

      assert import_file(%{ctx | link: %{ctx.link | run_id: nil}}) == {:error, :import_closed}
      assert import_file(%{ctx | link: %{ctx.link | run_id: 0}}) == {:error, :import_closed}
      assert stored() == {0, 0}
    end

    test "a task that is gone is not found", ctx do
      Repo.delete!(ctx.task)
      assert import_file(ctx) == {:error, :not_found}
      assert import_file(%{ctx | link: %{ctx.link | task_id: nil}}) == {:error, :not_found}
    end

    test "an id the link cannot hold is not found, and stores nothing", ctx do
      assert import_file(ctx, String.duplicate("7", 300)) == {:error, :not_found}
      assert stored() == {0, 0}
    end
  end

  describe "import_room/1" do
    test "is what is left of the per-task limit, never below nothing", ctx do
      put_limits(max_files_per_task: 2)
      assert Attachments.import_room(ctx.task.id) == 2

      attachment_fixture(ctx.task)
      assert Attachments.import_room(ctx.task.id) == 1

      attachment_fixture(ctx.task)
      attachment_fixture(ctx.task)
      assert Attachments.import_room(ctx.task.id) == 0
    end
  end
end
