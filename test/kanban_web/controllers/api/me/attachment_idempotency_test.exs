defmodule KanbanWeb.API.Me.AttachmentIdempotencyTest do
  @moduledoc """
  `POST /api/me/tasks/:id/attachments` with an `Idempotency-Key` (W3444): the
  app sends the same photo again when it lost the answer, and one file is
  stored. The route's other rules are in
  `KanbanWeb.API.Me.AttachmentControllerTest`.
  """
  # async: false - the storage adapter and the attachment limits are
  # application env, and some tests upload from two processes at once.
  use KanbanWeb.ConnCase, async: false

  import Ecto.Query, only: [where: 2]
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import KanbanWeb.MultipartHelpers

  alias Kanban.Attachments
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards
  alias Kanban.Devices.Nonce
  alias Kanban.Repo
  alias Kanban.Tasks

  @key "9a1c4e7b-2d5f-4a80-b3c6-d9e2f5a8b1c4"
  @not_found %{"error" => "Not Found"}
  @reused %{
    "error" => "idempotency_key_reused",
    "message" => "This Idempotency-Key was already used for another file. Send a new key."
  }

  setup do
    use_hook_storage()
    previous = Application.fetch_env(:kanban, Limits)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Limits, value)
        :error -> Application.delete_env(:kanban, Limits)
      end
    end)

    owner = user_fixture()
    board = board_fixture(owner)
    column = column_fixture(board)
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(board, member, :modify, owner)

    %{
      owner: owner,
      board: board,
      column: column,
      task: task_fixture(column),
      member: member,
      token: token(member)
    }
  end

  defp token(user) do
    {_device, tokens} = user |> user_scope_fixture() |> device_with_tokens_fixture()
    tokens.access_token
  end

  # A list of keys is the header sent once per value.
  defp upload(token, task_id, opts \\ []) do
    name = Keyword.get(opts, :name, "photo.jpg")
    body = multipart([file_part(name, Keyword.get(opts, :bytes, jpeg()))])

    build_conn()
    |> put_multipart()
    |> put_req_header("authorization", "Bearer " <> token)
    |> put_keys(Keyword.get(opts, :key, @key))
    |> post("/api/me/tasks/#{task_id}/attachments", body)
  end

  defp put_keys(conn, keys) do
    headers = for key <- List.wrap(keys), do: {"idempotency-key", key}
    %{conn | req_headers: headers ++ conn.req_headers}
  end

  defp files, do: Repo.all(TaskAttachment)

  # Runs `fun` once, in the test process, at the request's first look for a
  # stored result: it found none and has not claimed the key yet.
  defp after_first_lookup(fun) do
    test_pid = self()
    handler_id = "first-upload-lookup-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata[:source] == "device_nonces" do
          :telemetry.detach(handler_id)
          fun.()
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end

  # A whole upload from another process, answered before this returns.
  defp upload_meanwhile(token, task_id, opts \\ []) do
    test_pid = self()

    after_first_lookup(fn ->
      response = fn -> upload(token, task_id, opts) end |> Task.async() |> Task.await()
      send(test_pid, {:meanwhile, response.status, Jason.decode!(response.resp_body)})
    end)
  end

  describe "a repeat" do
    test "a repeated upload with one key stores one file", ctx do
      attach_telemetry([
        [:kanban, :attachment, :uploaded],
        [:kanban, :attachment, :upload_refused]
      ])

      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")

      first = ctx.token |> upload(ctx.task.id) |> json_response(201)
      repeat = upload(ctx.token, ctx.task.id)

      assert json_response(repeat, 201) == first
      assert get_resp_header(repeat, "cache-control") == ["private, no-store"]
      assert ctx.token |> upload(ctx.task.id) |> json_response(201) == first

      assert [%TaskAttachment{id: id, storage_key: key}] = files()
      assert id == first["data"]["id"]
      assert stored_blobs() == [key]
      assert Repo.aggregate(Nonce, :count) == 1

      # One upload happened, so one is counted and announced.
      assert_received {:telemetry_event, [:kanban, :attachment, :uploaded], _, _}
      refute_received {:telemetry_event, _event, _, _}
      assert_received {Attachments, :attachment_changed, _}
      refute_received {Attachments, :attachment_changed, _}
    end

    test "the photo is told by its contents: another name is the same photo", ctx do
      first = ctx.token |> upload(ctx.task.id, name: "IMG_1.jpg") |> json_response(201)

      assert ctx.token |> upload(ctx.task.id, name: "IMG_2.jpg") |> json_response(201) == first
      assert [%TaskAttachment{filename: "IMG_1.jpg"}] = files()
    end

    test "a repeat is answered though the first took the last place", ctx do
      Application.put_env(:kanban, Limits,
        max_files_per_task: 1,
        organization_quota_bytes: byte_size(jpeg())
      )

      first = ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert ctx.token |> upload(ctx.task.id) |> json_response(201) == first

      # Non-vacuous: a new upload finds the task full.
      assert %{"error" => "too_many_files"} =
               ctx.token |> upload(ctx.task.id, key: "another") |> json_response(422)
    end

    test "the nonce row holds the attachment's id and a digest, never the file's name", ctx do
      %{"data" => %{"id" => id}} =
        ctx.token |> upload(ctx.task.id, name: "zebra.jpg") |> json_response(201)

      assert [%Nonce{kind: :idempotency, response_status: 201, response_body: stored} = row] =
               Repo.all(Nonce)

      assert %{"attachment_id" => ^id, "request_sha256" => _digest} = stored
      assert map_size(stored) == 2

      text = row |> Map.from_struct() |> Map.delete(:__meta__) |> inspect(limit: :infinity)
      refute text =~ "zebra"
      refute text =~ @key
    end
  end

  describe "a key used for something else" do
    test "another photo with the same key is refused and not stored", ctx do
      ctx.token |> upload(ctx.task.id) |> json_response(201)
      conn = upload(ctx.token, ctx.task.id, bytes: jpeg(64, 1))

      assert json_response(conn, 409) == @reused
      assert [_one] = files()
      assert length(stored_blobs()) == 1
    end

    test "the same photo for another task is refused", ctx do
      other = task_fixture(ctx.column)
      ctx.token |> upload(ctx.task.id) |> json_response(201)

      assert ctx.token |> upload(other.id) |> json_response(409) == @reused
      assert [%TaskAttachment{task_id: task_id}] = files()
      assert task_id == ctx.task.id
    end

    test "another key stores the photo again, and so does no key", ctx do
      assert ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert ctx.token |> upload(ctx.task.id, key: "another") |> json_response(201)
      assert ctx.token |> upload(ctx.task.id, key: []) |> json_response(201)
      assert ctx.token |> upload(ctx.task.id, key: []) |> json_response(201)
      assert length(files()) == 4
      assert Repo.aggregate(Nonce, :count) == 2
    end

    test "two devices may use the same key", ctx do
      first = ctx.token |> upload(ctx.task.id) |> json_response(201)
      second = ctx.owner |> token() |> upload(ctx.task.id) |> json_response(201)

      refute first["data"]["id"] == second["data"]["id"]
      assert length(files()) == 2
    end

    test "an empty, malformed or repeated key is a 400 before the photo is read", ctx do
      for key <- ["", String.duplicate("k", 300), ["one", "two"]] do
        conn = upload(ctx.token, ctx.task.id, key: key, bytes: "no image")
        assert %{"error" => "Bad Request"} = json_response(conn, 400)
        assert get_resp_header(conn, "connection") == ["close"]
      end

      assert files() == []
      assert Repo.aggregate(Nonce, :count) == 0
    end
  end

  describe "a repeat that may no longer be answered" do
    test "after the photo was deleted it is a 404, and stores no other", ctx do
      %{"data" => %{"id" => id}} = ctx.token |> upload(ctx.task.id) |> json_response(201)

      stored = Repo.get!(TaskAttachment, id)
      {:ok, _} = ctx.member |> user_scope_fixture() |> Attachments.delete_attachment(stored)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert files() == []
    end

    test "after the person lost the board it is a 404", ctx do
      ctx.token |> upload(ctx.task.id) |> json_response(201)
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
    end

    test "after the person was made read-only it is the 403", ctx do
      ctx.token |> upload(ctx.task.id) |> json_response(201)
      {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)

      assert %{"error" => "Forbidden"} = ctx.token |> upload(ctx.task.id) |> json_response(403)
      assert [_one] = files()
    end

    test "after the task was deleted it is a 404", ctx do
      ctx.token |> upload(ctx.task.id) |> json_response(201)
      {:ok, _} = Tasks.delete_task(ctx.task, ctx.owner)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert files() == []
    end

    test "past the key's 24 hours the photo is stored anew", ctx do
      ctx.token |> upload(ctx.task.id) |> json_response(201)

      {1, _} =
        Nonce
        |> where(kind: :idempotency)
        |> Repo.update_all(set: [expires_at: DateTime.add(DateTime.utc_now(), -1, :second)])

      ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert length(files()) == 2
    end
  end

  describe "a refused upload" do
    test "leaves the key unused for the corrected one", ctx do
      assert ctx.token |> upload(ctx.task.id, bytes: "no image") |> json_response(422)
      assert ctx.token |> upload(ctx.task.id, bytes: "") |> json_response(422)
      assert Repo.aggregate(Nonce, :count) == 0

      assert ctx.token |> upload(ctx.task.id) |> json_response(201)
    end

    test "by storage leaves the key unused for the retry", ctx do
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :down} end)
      assert ctx.token |> upload(ctx.task.id) |> json_response(503)
      assert Repo.aggregate(Nonce, :count) == 0

      Process.delete(:on_put)
      assert ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert [_one] = files()
    end
  end

  describe "two uploads at once" do
    test "with one key store one file and leave no blob behind", ctx do
      answers =
        1..2
        |> Enum.map(fn _n ->
          Task.async(fn ->
            response = upload(ctx.token, ctx.task.id)
            {response.status, Jason.decode!(response.resp_body), stored_blobs()}
          end)
        end)
        |> Task.await_many(10_000)

      assert [{201, first, _}, {201, first, _}] = answers
      assert [%TaskAttachment{id: id, storage_key: key}] = files()
      assert first["data"]["id"] == id
      assert answers |> Enum.flat_map(&elem(&1, 2)) |> Enum.uniq() == [key]
      assert Repo.all(BlobDeletion) == []
    end

    test "the second one's stored bytes are removed when the first won the key", ctx do
      attach_telemetry(
        [[:kanban, :attachment, :uploaded], [:kanban, :attachment, :upload_refused]],
        any_process: true
      )

      upload_meanwhile(ctx.token, ctx.task.id)
      second = ctx.token |> upload(ctx.task.id) |> json_response(201)

      assert_received {:meanwhile, 201, ^second}
      assert [%TaskAttachment{id: id}] = files()
      assert second["data"]["id"] == id

      # This request put its copy, then lost the claim and took it back.
      assert_received {:storage_put, lost}
      assert_received {:storage_deleted, ^lost}
      assert Storage.exists(lost) == {:ok, false}
      assert Repo.all(BlobDeletion) == []

      assert_received {:telemetry_event, [:kanban, :attachment, :uploaded], _, _}
      refute_received {:telemetry_event, _event, _, _}
    end

    test "with one key and two photos store one and refuse the other", ctx do
      upload_meanwhile(ctx.token, ctx.task.id)

      assert ctx.token |> upload(ctx.task.id, bytes: jpeg(64, 1)) |> json_response(409) == @reused
      assert_received {:meanwhile, 201, %{"data" => %{"id" => id}}}
      assert [%TaskAttachment{id: ^id}] = files()
      assert stored_blobs() == []
    end

    test "the second gets the first's photo though it took the last place", ctx do
      Application.put_env(:kanban, Limits, max_files_per_task: 1)

      upload_meanwhile(ctx.token, ctx.task.id)
      second = ctx.token |> upload(ctx.task.id) |> json_response(201)

      assert_received {:meanwhile, 201, ^second}
      assert [_one] = files()
    end

    test "with two keys may not pass the quota together", ctx do
      Application.put_env(:kanban, Limits, organization_quota_bytes: 100)

      upload_meanwhile(ctx.token, ctx.task.id, key: "first")

      assert %{"error" => "quota_exceeded"} =
               ctx.token |> upload(ctx.task.id, key: "second") |> json_response(422)

      assert_received {:meanwhile, 201, _}
      assert [%TaskAttachment{byte_size: 64}] = files()
      assert stored_blobs() == []
    end
  end
end
