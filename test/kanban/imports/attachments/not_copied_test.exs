defmodule Kanban.Imports.Attachments.NotCopiedTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.AttachmentsFixtures, only: [attachment_fixture: 1]
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.ImportsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Imports.AttachmentLink
  alias Kanban.Imports.Attachments.NotCopied
  alias Kanban.Imports.TaskLink

  setup do
    board = board_fixture(user_fixture())
    task = board |> column_fixture() |> task_fixture()
    %{task: task, link: task_link_fixture(board, task, unmapped: %{"resolution" => "Fixed"})}
  end

  defp entry(id, reason, filename \\ "a.txt"),
    do: %{id: id, filename: filename, reason: reason}

  defp unmapped(link), do: Repo.reload!(link).unmapped

  defp copied(ctx, id) do
    %AttachmentLink{
      task_attachment_id: attachment_fixture(ctx.task).id,
      task_id: ctx.task.id,
      board_id: ctx.link.board_id
    }
    |> AttachmentLink.changeset(%{source_site: ctx.link.source_site, external_id: id})
    |> Repo.insert!()
  end

  describe "record/2" do
    test "lists each file with its reason beside the issue's other data", ctx do
      assert :ok = NotCopied.record(ctx.link.id, [entry("1", :too_large), entry("2", :quota)])

      assert unmapped(ctx.link) == %{
               "resolution" => "Fixed",
               "files_not_copied" => [
                 %{"id" => "1", "filename" => "a.txt", "reason" => "too_large"},
                 %{"id" => "2", "filename" => "a.txt", "reason" => "quota"}
               ]
             }
    end

    test "keeps the files listed before, and replaces what it said of the same one", ctx do
      :ok = NotCopied.record(ctx.link.id, [entry("1", :failed), entry("2", :quota)])
      :ok = NotCopied.record(ctx.link.id, [entry("1", :too_large)])

      assert ctx.link |> Repo.reload!() |> NotCopied.list() |> Map.new(&{&1.id, &1.reason}) ==
               %{"1" => "too_large", "2" => "quota"}
    end

    test "drops a file the task was given meanwhile, and the list once it is empty", ctx do
      :ok = NotCopied.record(ctx.link.id, [entry("1", :failed)])
      copied(ctx, "1")

      :ok = NotCopied.record(ctx.link.id, [])
      assert unmapped(ctx.link) == %{"resolution" => "Fixed"}
    end

    test "cleans a name as an upload's is", ctx do
      long = String.duplicate("n", 300) <> ".txt"

      :ok =
        NotCopied.record(ctx.link.id, [
          entry("1", :failed, "invoice\u202Egpj.txt"),
          entry("2", :failed, long),
          entry("3", :bad_name, ".."),
          entry("4", :bad_name, nil)
        ])

      assert [one, two, three, four] = ctx.link |> Repo.reload!() |> NotCopied.list()
      assert one.filename == "invoicegpj.txt"
      assert String.length(two.filename) == 255
      assert {three.filename, four.filename} == {nil, nil}
    end

    test "a link that is gone is told so", ctx do
      Repo.delete!(ctx.link)
      assert :gone = NotCopied.record(ctx.link.id, [entry("1", :failed)])
    end
  end

  describe "list/1" do
    test "leaves out what is not an entry" do
      entries = [
        %{"id" => "1", "filename" => 7, "reason" => "failed"},
        %{"id" => 2, "reason" => "failed"},
        %{"id" => "3"},
        "text",
        %{"id" => "4", "filename" => "d.txt", "reason" => "failed", "retry" => true}
      ]

      assert NotCopied.list(%TaskLink{unmapped: %{NotCopied.key() => entries}}) ==
               [
                 %{id: "1", filename: nil, reason: "failed", retry?: false},
                 %{id: "4", filename: "d.txt", reason: "failed", retry?: true}
               ]

      assert NotCopied.list(%TaskLink{unmapped: %{NotCopied.key() => "text"}}) == []
      assert NotCopied.list(%TaskLink{unmapped: %{}}) == []
    end
  end

  describe "copied_ids/1" do
    test "are the files the task was given, the removed ones too", ctx do
      assert NotCopied.copied_ids(ctx.link) == MapSet.new()

      copied(ctx, "1")
      removed = copied(ctx, "2")
      TaskAttachment |> Repo.get!(removed.task_attachment_id) |> Repo.delete!()

      assert NotCopied.copied_ids(ctx.link) == MapSet.new(["1", "2"])
      assert NotCopied.copied_ids(%{ctx.link | source_site: "https://x.example"}) == MapSet.new()
      assert NotCopied.copied_ids(%{ctx.link | task_id: nil}) == MapSet.new()
    end
  end
end
