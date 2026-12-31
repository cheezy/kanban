defmodule KanbanWeb.API.Me.AttachmentControllerTest do
  @moduledoc """
  `POST /api/me/tasks/:id/attachments` (`KanbanWeb.API.Me.AttachmentController`,
  W3444): the app attaches one photo to a task. Every request is sent as the
  raw bytes a client sends, so the body goes through the real parser. A repeated
  upload is in `attachment_idempotency_test.exs`, and the body's own reading in
  `test/kanban_web/plugs/attachment_upload_body_test.exs`.
  """
  # async: false - these tests change the attachment limits, the storage
  # adapter, plan enforcement and the rate limits, all application env.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import KanbanWeb.MultipartHelpers

  import Phoenix.LiveViewTest,
    only: [live: 2, has_element?: 2, has_element?: 3, render: 1, render_click: 3]

  alias Kanban.Accounts
  alias Kanban.ApiTokens
  alias Kanban.Attachments.BlobDeletion
  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards
  alias Kanban.Devices
  alias Kanban.Devices.Nonce
  alias Kanban.Repo
  alias Kanban.Tasks
  alias KanbanWeb.TaskLive.AttachmentUploads

  @not_found %{"error" => "Not Found"}
  @signed_out %{"error" => "Invalid access token"}
  @keys ~w(byte_size comment_id content_type filename id sha256 uploaded_at uploaded_by_name)
  @locales ~w(de en es fr ja pt zh)
  @uploaded [:kanban, :attachment, :uploaded]
  @refused [:kanban, :attachment, :upload_refused]

  setup do
    use_hook_storage()
    keep_env(Limits)
    keep_env(Kanban.RateLimit)

    owner = user_fixture()
    board = board_fixture(owner)
    task = board |> column_fixture() |> task_fixture()
    {member, token} = member(board, owner, :modify)

    %{owner: owner, board: board, task: task, member: member, token: token}
  end

  defp keep_env(key) do
    previous = Application.fetch_env(:kanban, key)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, key, value)
        :error -> Application.delete_env(:kanban, key)
      end
    end)
  end

  defp put_limits(limits), do: Application.put_env(:kanban, Limits, limits)

  defp member(board, owner, access) do
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(board, member, access, owner)
    {member, token(member)}
  end

  defp token(user, attrs \\ %{}) do
    {_device, tokens} = user |> user_scope_fixture() |> device_with_tokens_fixture(attrs)
    tokens.access_token
  end

  defp upload_body(token, task_id, body, headers \\ []) do
    conn = build_conn() |> put_multipart() |> put_req_header("authorization", "Bearer " <> token)

    headers
    |> Enum.reduce(conn, fn {name, value}, conn -> put_req_header(conn, name, value) end)
    |> post("/api/me/tasks/#{task_id}/attachments", body)
  end

  defp upload(token, task_id, filename \\ "photo.jpg", bytes \\ jpeg(), opts \\ []),
    do: upload_body(token, task_id, multipart([file_part(filename, bytes, opts)]))

  defp files, do: Repo.all(TaskAttachment)

  # No row, nothing put in storage, and no blob waiting to be cleaned up.
  defp assert_nothing_stored do
    assert files() == []
    refute_received {:storage_put, _key}
    assert Repo.all(BlobDeletion) == []
  end

  defp web_sentence(reason, locale \\ "en") do
    Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
      AttachmentUploads.error_message(reason)
    end)
  end

  describe "a photo" do
    test "a member uploads a JPEG and gets its metadata", ctx do
      bytes = jpeg(2_000)
      conn = upload(ctx.token, ctx.task.id, "IMG_0042.jpg", bytes)

      assert %{"data" => data} = json_response(conn, 201)
      assert data |> Map.keys() |> Enum.sort() == @keys
      assert data["filename"] == "IMG_0042.jpg"
      assert data["content_type"] == "image/jpeg"
      assert data["byte_size"] == 2_000
      assert data["sha256"] == sha256_hex(bytes)
      assert data["comment_id"] == nil
      assert data["uploaded_by_name"] == ctx.member.email
      assert {:ok, _at, 0} = DateTime.from_iso8601(data["uploaded_at"])
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      assert [%TaskAttachment{} = row] = files()
      assert row.id == data["id"]
      assert row.task_id == ctx.task.id
      assert row.uploaded_by_id == ctx.member.id
      assert_received {:storage_put, key}
      assert key == row.storage_key
      assert Storage.exists(key) == {:ok, true}
      assert Repo.all(BlobDeletion) == []
    end

    test "a PNG, a GIF and a WebP are stored with the type of their contents", ctx do
      uploads = [
        {"a.png", tiny_png(), "image/png"},
        {"a.gif", gif(), "image/gif"},
        {"a.webp", webp(), "image/webp"},
        {"a.jpeg", jpeg(), "image/jpeg"}
      ]

      answered =
        for {name, bytes, _type} <- uploads do
          assert %{"data" => data} =
                   ctx.token |> upload(ctx.task.id, name, bytes) |> json_response(201)

          data["content_type"]
        end

      assert answered == Enum.map(uploads, &elem(&1, 2))
    end

    test "the declared type is never looked at", ctx do
      for declared <- ["text/html", "image/png", "application/octet-stream", "nonsense"] do
        assert %{"data" => %{"content_type" => "image/jpeg"}} =
                 ctx.token
                 |> upload(ctx.task.id, "photo.jpg", jpeg(), type: declared)
                 |> json_response(201)
      end
    end

    test "a name with no extension is kept, and the photo is not changed", ctx do
      bytes = jpeg(500, 7)
      ctx.token |> upload(ctx.task.id, "photo", bytes) |> json_response(201)

      assert [%TaskAttachment{filename: "photo", content_type: "image/jpeg"} = row] = files()
      assert {:ok, chunks} = Storage.stream(row.storage_key)
      assert Enum.join(chunks) == bytes
    end

    test "a path in the name is dropped, as on the web", ctx do
      ctx.token |> upload(ctx.task.id, "../../etc/holiday.jpg") |> json_response(201)
      assert [%TaskAttachment{filename: "holiday.jpg"}] = files()
    end

    test "the owner may upload too", ctx do
      assert ctx.owner |> token() |> upload(ctx.task.id) |> json_response(201)
    end

    test "another field in the body is ignored", ctx do
      body = multipart([field_part("caption", "Look"), file_part("photo.jpg", jpeg())])
      assert ctx.token |> upload_body(ctx.task.id, body) |> json_response(201)
      assert [_one] = files()
    end
  end

  describe "the web task page" do
    test "the web task page lists the uploaded photo", ctx do
      open_page = open_task(ctx)
      refute render(open_page) =~ "from-the-app.jpg"

      ctx.token |> upload(ctx.task.id, "from-the-app.jpg") |> json_response(201)

      # The page that was already open shows it at once, and a new one does.
      assert [%{id: id}] = files()
      row = "#attachments-view-#{ctx.task.id}-attachment-#{id}"

      # The board hears of the change and then tells the open panel.
      render(open_page)
      assert has_element?(open_page, row, "from-the-app.jpg")
      assert ctx |> open_task() |> has_element?(row, "from-the-app.jpg")
    end

    test "a photo on a goal shows on the goal's page, to a read-only member too", ctx do
      goal =
        ctx.task.column_id
        |> Kanban.Columns.get_column!()
        |> task_fixture(%{type: :goal, title: "Goal"})

      {viewer, _token} = member(ctx.board, ctx.owner, :read_only)

      {:ok, page, _html} =
        build_conn() |> log_in_user(viewer) |> live(~p"/boards/#{ctx.board}/goals/#{goal.id}")

      ctx.token |> upload(goal.id, "whiteboard.jpg") |> json_response(201)

      assert [%{id: id}] = files()
      render(page)
      assert has_element?(page, "#attachments-view-#{goal.id}-attachment-#{id}", "whiteboard.jpg")
    end

    # The owner's board with the task's panel open.
    defp open_task(ctx) do
      {:ok, page, _html} =
        build_conn() |> log_in_user(ctx.owner) |> live(~p"/boards/#{ctx.board}")

      render_click(page, "view_task", %{"id" => ctx.task.id})
      # The board opens the panel on a short timer; this is its message.
      send(page.pid, {:show_task_modal, ctx.task.id})
      assert has_element?(page, "#attachments-view-#{ctx.task.id}")
      page
    end

    test "the board is told once, and a refused upload tells no one", ctx do
      Phoenix.PubSub.subscribe(Kanban.PubSub, "board:#{ctx.board.id}")
      changed = {Kanban.Attachments, :attachment_changed, ids(ctx)}

      ctx.token |> upload(ctx.task.id, "photo.jpg", "not an image") |> json_response(422)
      refute_received ^changed

      ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert_received ^changed
      refute_received ^changed
    end

    defp ids(ctx), do: %{task_id: ctx.task.id, board_id: ctx.board.id}
  end

  describe "the size" do
    test "25 MB is accepted", ctx do
      limit = Limits.max_file_bytes()
      assert limit == 26_214_400

      assert %{"data" => %{"byte_size" => ^limit}} =
               ctx.token |> upload(ctx.task.id, "big.jpg", jpeg(limit)) |> json_response(201)

      assert [%TaskAttachment{byte_size: ^limit}] = files()
    end

    test "one byte more is refused and nothing is stored", ctx do
      bytes = jpeg(Limits.max_file_bytes() + 1)
      conn = upload(ctx.token, ctx.task.id, "big.jpg", bytes)

      assert json_response(conn, 413) == %{
               "error" => "too_large",
               "message" => web_sentence(:too_large)
             }

      assert get_resp_header(conn, "connection") == ["close"]
      assert_nothing_stored()
    end

    test "the limit is the configured one, counted on the file alone", ctx do
      put_limits(max_file_bytes: 1_000)
      padding = field_part("caption", String.duplicate("c", 30_000))
      send_with_padding = &multipart([padding, file_part("a.jpg", jpeg(&1))])

      assert ctx.token
             |> upload_body(ctx.task.id, send_with_padding.(1_000))
             |> json_response(201)

      assert %{"error" => "too_large"} =
               ctx.token
               |> upload_body(ctx.task.id, send_with_padding.(1_001))
               |> json_response(413)

      assert %{"error" => "too_large"} =
               ctx.token |> upload(ctx.task.id, "a.jpg", jpeg(900_000)) |> json_response(413)

      assert [_one] = files()
    end

    test "an empty file is refused", ctx do
      conn = upload(ctx.token, ctx.task.id, "photo.jpg", "")

      assert json_response(conn, 422) == %{"error" => "empty", "message" => web_sentence(:empty)}
      assert_nothing_stored()
    end

    test "a file of one byte is no image", ctx do
      assert %{"error" => "type_not_allowed"} =
               ctx.token |> upload(ctx.task.id, "photo.jpg", <<0xFF>>) |> json_response(422)

      assert_nothing_stored()
    end
  end

  describe "the type" do
    test "a file whose content is not an image is refused whatever its name says", ctx do
      impostors = [
        "<html><script>alert(1)</script></html>",
        "%PDF-1.7 a report",
        ~s(<svg xmlns="http://www.w3.org/2000/svg"/>),
        <<"PK", 3, 4, 0, 0>>,
        "plain words",
        # A PNG's signature with HTML behind it.
        <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, "<html></html>">>,
        # A HEIC, which an iPhone keeps its photos in.
        <<0, 0, 0, 24, "ftypheic", 0, 0, 0, 0>>
      ]

      for bytes <- impostors, name <- ["photo.jpg", "photo.png", "photo"] do
        conn = upload(ctx.token, ctx.task.id, name, bytes, type: "image/jpeg")

        assert json_response(conn, 422) == %{
                 "error" => "type_not_allowed",
                 "message" => web_sentence(:type_not_allowed)
               }
      end

      assert_nothing_stored()
    end

    test "a type the web accepts is still refused here when it is no image", ctx do
      for {name, bytes, type} <- [
            {"notes.txt", "some notes", "text/plain"},
            {"report.pdf", "%PDF-1.7", "application/pdf"},
            {"data.csv", "a,b", "text/csv"}
          ] do
        assert %{"error" => "type_not_allowed"} =
                 ctx.token
                 |> upload(ctx.task.id, name, bytes, type: type)
                 |> json_response(422)
      end

      assert_nothing_stored()
    end

    test "a photo whose name says another type is refused", ctx do
      for name <- ["photo.png", "photo.heic", "photo.html", ".svg"] do
        conn = upload(ctx.token, ctx.task.id, name, jpeg())

        assert json_response(conn, 422) == %{
                 "error" => "type_mismatch",
                 "message" => web_sentence(:type_mismatch)
               }
      end

      assert_nothing_stored()
    end
  end

  describe "the body" do
    test "a call with no file part is refused", ctx do
      bodies = [
        multipart([]),
        multipart([field_part("caption", "no photo here")]),
        # The part is there but names no file.
        multipart([field_part("file", jpeg() |> Base.encode64())]),
        multipart([file_part("", jpeg())]),
        multipart([file_part("photo.jpg", jpeg(), name: "photo")])
      ]

      for body <- bodies do
        assert ctx.token |> upload_body(ctx.task.id, body) |> json_response(422) == %{
                 "error" => "file_missing",
                 "message" => "Send one file at a time."
               }
      end

      assert_nothing_stored()
    end

    test "two files in one call are refused, whatever their parts are named", ctx do
      photo = file_part("one.jpg", jpeg())

      for second <- [
            file_part("two.jpg", jpeg()),
            file_part("two.jpg", jpeg(), name: "second"),
            file_part("one.jpg", jpeg(), name: "file[]")
          ] do
        assert ctx.token
               |> upload_body(ctx.task.id, multipart([photo, second]))
               |> json_response(422) == %{
                 "error" => "one_file_only",
                 "message" => "Send one file at a time."
               }
      end

      assert_nothing_stored()
    end

    test "a body that is cut off or malformed is refused", ctx do
      whole = multipart([file_part("photo.jpg", jpeg(500))])

      for body <- [
            binary_part(whole, 0, byte_size(whole) - 60),
            binary_part(whole, 0, 40),
            "no multipart at all"
          ] do
        conn = upload_body(ctx.token, ctx.task.id, body)

        assert json_response(conn, 400) == %{
                 "error" => "upload_incomplete",
                 "message" => web_sentence(:incomplete)
               }

        assert get_resp_header(conn, "connection") == ["close"]
      end

      assert_nothing_stored()
    end

    test "a body of too many parts is refused", ctx do
      fields = for n <- 1..10, do: field_part("f#{n}", "x")
      body = multipart(fields ++ [file_part("photo.jpg", jpeg())])

      assert %{"error" => "upload_incomplete"} =
               ctx.token |> upload_body(ctx.task.id, body) |> json_response(400)

      assert_nothing_stored()
    end

    test "a body that is not multipart is refused, and no other parser reads it", ctx do
      for {type, body} <- [
            {"application/json", Jason.encode!(%{file: Base.encode64(jpeg())})},
            {"image/jpeg", jpeg()},
            {"application/x-www-form-urlencoded", "file=abc"},
            {"multipart/mixed; boundary=b", "--b--"}
          ] do
        conn = upload_body(ctx.token, ctx.task.id, body, [{"content-type", type}])

        assert json_response(conn, 415) == %{
                 "error" => "unsupported_media_type",
                 "message" => web_sentence(:external_client_failure)
               }
      end

      no_type =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> ctx.token)
        |> post("/api/me/tasks/#{ctx.task.id}/attachments")

      assert %{"error" => "unsupported_media_type"} = json_response(no_type, 415)
      assert_nothing_stored()
    end

    test "a name that cannot be kept is refused without being repeated", ctx do
      for name <- ["\u200B", "..", "caf\xE9.jpg"] do
        conn = upload(ctx.token, ctx.task.id, name)

        assert json_response(conn, 422) == %{
                 "error" => "invalid_file",
                 "message" => web_sentence(%Ecto.Changeset{})
               }
      end

      assert_nothing_stored()
    end
  end

  describe "rights" do
    test "a read-only member is refused", ctx do
      {_reader, token} = member(ctx.board, ctx.owner, :read_only)

      assert token |> upload(ctx.task.id) |> json_response(403) == %{
               "error" => "Forbidden",
               "message" => web_sentence(:unauthorized)
             }

      assert_nothing_stored()
    end

    test "a stranger, a missing task and a malformed id get the same 404", ctx do
      stranger = token(user_fixture())
      assert stranger |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert ctx.token |> upload(ctx.task.id + 1_000_000) |> json_response(404) == @not_found
      assert ctx.token |> upload("abc") |> json_response(404) == @not_found
      assert ctx.token |> upload(ctx.task.identifier) |> json_response(404) == @not_found
      assert_nothing_stored()
    end

    test "a member of a public board only by its link is a stranger", ctx do
      ctx.board |> Ecto.Changeset.change(read_only: true) |> Repo.update!()

      assert user_fixture() |> token() |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert_nothing_stored()
    end

    test "an upload after losing access is refused", ctx do
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
    end

    test "nothing is stored after that refusal", ctx do
      attach_telemetry([@uploaded, @refused])
      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
      upload(ctx.token, ctx.task.id)

      assert_nothing_stored()
      refute_received {:telemetry_event, _event, _measurements, _metadata}
    end

    test "a member made read-only since is refused", ctx do
      {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)

      assert ctx.token |> upload(ctx.task.id) |> json_response(403)
      assert_nothing_stored()
    end

    test "access lost while the file arrives is refused", ctx do
      conn =
        while_the_file_arrives(ctx, fn ->
          {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
        end)

      assert json_response(conn, 404) == @not_found
      assert_nothing_stored()
    end

    test "write access lost while the file arrives is refused", ctx do
      conn =
        while_the_file_arrives(ctx, fn ->
          {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)
        end)

      assert json_response(conn, 403)["message"] == web_sentence(:unauthorized)
      assert_nothing_stored()
    end

    test "a device signed out while the file arrives stores nothing", ctx do
      conn = while_the_file_arrives(ctx, fn -> sign_out(ctx.member) end)

      assert json_response(conn, 401) == @signed_out
      assert [~s(Bearer error="invalid_token") <> _] = get_resp_header(conn, "www-authenticate")
      assert_nothing_left()
    end

    test "an account disabled while the file arrives stores nothing", ctx do
      conn = while_the_file_arrives(ctx, fn -> disable(ctx.member) end)

      assert json_response(conn, 401) == @signed_out
      assert_nothing_left()
    end

    test "a device signed out while the file is stored leaves nothing", ctx do
      conn = while_the_file_is_stored(ctx, fn -> sign_out(ctx.member) end)

      assert json_response(conn, 401) == @signed_out
      assert_nothing_left()
    end

    test "an account disabled while the file is stored leaves nothing", ctx do
      conn = while_the_file_is_stored(ctx, fn -> disable(ctx.member) end)

      assert json_response(conn, 401) == @signed_out
      assert_nothing_left()
    end

    test "access lost while the file is stored leaves nothing", ctx do
      conn =
        while_the_file_is_stored(ctx, fn ->
          {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)
        end)

      assert json_response(conn, 404) == @not_found
      assert_nothing_left()
    end

    test "write access lost while the file is stored leaves nothing", ctx do
      conn =
        while_the_file_is_stored(ctx, fn ->
          {:ok, _} = Boards.update_user_access(ctx.board, ctx.member, :read_only, ctx.owner)
        end)

      assert json_response(conn, 403)["message"] == web_sentence(:unauthorized)
      assert_nothing_left()
    end

    test "another of the person's devices signed out meanwhile changes nothing", ctx do
      other = ctx.member |> user_scope_fixture() |> device_fixture()

      conn =
        while_the_file_is_stored(ctx, fn ->
          {:ok, _} = ctx.member |> user_scope_fixture() |> Devices.revoke_device(other)
        end)

      assert json_response(conn, 201)
      assert [_one] = files()
    end

    test "the body is not read for a person who may not upload", ctx do
      {_reader, reader} = member(ctx.board, ctx.owner, :read_only)
      truncated = "not multipart, so reading it would answer 400"

      assert reader |> upload_body(ctx.task.id, truncated) |> json_response(403)

      assert user_fixture()
             |> token()
             |> upload_body(ctx.task.id, truncated)
             |> json_response(404)

      # Non-vacuous: the same body from a member who may upload is read.
      assert ctx.token |> upload_body(ctx.task.id, truncated) |> json_response(400)
    end

    test "an agent API token and no token are refused", ctx do
      {:ok, {_api_token, agent}} =
        ApiTokens.create_api_token(ctx.owner, ctx.board, %{name: "Agent"})

      for token <- [agent, "made-up"] do
        conn = upload(token, ctx.task.id)
        assert json_response(conn, 401)
        assert get_resp_header(conn, "connection") == ["close"]
      end

      assert_nothing_stored()
    end
  end

  describe "the task" do
    test "a deleted task answers 404", ctx do
      {:ok, _} = Tasks.delete_task(ctx.task, ctx.owner)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert_nothing_stored()
    end

    test "a task deleted while the file arrives answers 404", ctx do
      conn =
        while_the_file_arrives(ctx, fn -> {:ok, _} = Tasks.delete_task(ctx.task, ctx.owner) end)

      assert json_response(conn, 404) == @not_found
      assert_nothing_stored()
    end

    test "a task deleted while the file is stored leaves no blob", ctx do
      Process.put(:on_put, fn key, source, opts ->
        {:ok, _} = Tasks.delete_task(ctx.task, ctx.owner)
        Local.put(key, source, opts)
      end)

      assert ctx.token |> upload(ctx.task.id) |> json_response(404) == @not_found
      assert files() == []
      assert_received {:storage_put, key}
      assert_received {:storage_deleted, ^key}
      assert Storage.exists(key) == {:ok, false}
      assert Repo.all(BlobDeletion) == []
    end

    test "an archived task answers as the web does", ctx do
      {:ok, archived} = Tasks.archive_task(ctx.task)

      # The web's own path takes the file, so the app's does.
      name = "web-#{System.unique_integer([:positive])}.jpg"
      path = System.tmp_dir!() |> Path.join(name)
      File.write!(path, jpeg())
      on_exit(fn -> File.rm(path) end)

      file = %{path: path, filename: "web.jpg", content_type: "image/jpeg"}
      scope = user_scope_fixture(ctx.member)
      assert {:ok, _} = Kanban.Attachments.create_attachment(scope, archived, file)

      assert ctx.token |> upload(archived.id, "app.jpg") |> json_response(201)
      assert files() |> Enum.map(& &1.filename) |> Enum.sort() == ["app.jpg", "web.jpg"]
    end

    test "a completed task takes a photo, as on the web", ctx do
      ctx.task |> Ecto.Changeset.change(status: :completed) |> Repo.update!()
      assert ctx.token |> upload(ctx.task.id) |> json_response(201)
    end
  end

  describe "the plan" do
    test "a board outside the plan gets the web's refusal", ctx do
      enforce_plans()

      assert ctx.token |> upload(ctx.task.id) |> json_response(403) == %{
               "error" => "plan_required",
               "feature" => "attachments",
               "message" => web_sentence({:plan_required, :attachments})
             }

      assert_nothing_stored()
    end

    test "a stranger to that board still gets the 404", ctx do
      enforce_plans()

      assert user_fixture() |> token() |> upload(ctx.task.id) |> json_response(404) == @not_found
    end
  end

  describe "how many and how much" do
    test "a full task refuses another file", ctx do
      put_limits(max_files_per_task: 2)
      assert ctx.token |> upload(ctx.task.id, "1.jpg") |> json_response(201)
      assert ctx.token |> upload(ctx.task.id, "2.jpg") |> json_response(201)
      flush_puts()

      assert ctx.token |> upload(ctx.task.id, "3.jpg") |> json_response(422) == %{
               "error" => "too_many_files",
               "message" => web_sentence(:too_many_files)
             }

      refute_received {:storage_put, _key}
      assert length(files()) == 2
    end

    test "the second of two uploads over quota is refused", ctx do
      put_limits(organization_quota_bytes: 150)
      assert ctx.token |> upload(ctx.task.id, "1.jpg", jpeg(100)) |> json_response(201)
      flush_puts()

      assert ctx.token |> upload(ctx.task.id, "2.jpg", jpeg(100)) |> json_response(422) == %{
               "error" => "quota_exceeded",
               "message" => web_sentence(:quota_exceeded)
             }

      refute_received {:storage_put, _key}
      assert [%TaskAttachment{filename: "1.jpg"}] = files()
    end

    test "the quota counts only the stored one", ctx do
      put_limits(organization_quota_bytes: 150)
      ctx.token |> upload(ctx.task.id, "1.jpg", jpeg(100)) |> json_response(201)
      ctx.token |> upload(ctx.task.id, "2.jpg", jpeg(100)) |> json_response(422)

      # Exactly what the first left is still free.
      assert ctx.token |> upload(ctx.task.id, "3.jpg", jpeg(50)) |> json_response(201)
      assert ctx.token |> upload(ctx.task.id, "4.jpg", jpeg(10)) |> json_response(422)
      assert files() |> Enum.map(& &1.byte_size) |> Enum.sum() == 150
    end

    test "an upload that lost the last of the quota while it was stored leaves no blob", ctx do
      put_limits(organization_quota_bytes: 150)

      Process.put(:on_put, fn key, source, opts ->
        attachment_fixture(ctx.task, %{byte_size: 100, filename: "faster.jpg"})
        Local.put(key, source, opts)
      end)

      assert %{"error" => "quota_exceeded"} =
               ctx.token |> upload(ctx.task.id, "slower.jpg", jpeg(100)) |> json_response(422)

      assert [%TaskAttachment{filename: "faster.jpg"}] = files()
      assert_received {:storage_put, key}
      assert Storage.exists(key) == {:ok, false}
      assert Repo.all(BlobDeletion) == []
    end

    test "storage that is down is a 503 and leaves no row", ctx do
      Process.put(:on_put, fn _key, _source, _opts -> {:error, :down} end)

      assert ctx.token |> upload(ctx.task.id) |> json_response(503) == %{
               "error" => "storage_unavailable",
               "message" => web_sentence(:storage_unavailable)
             }

      assert files() == []
      assert Repo.all(BlobDeletion) == []
    end

    defp flush_puts do
      receive do
        {:storage_put, _key} -> flush_puts()
      after
        0 -> :ok
      end
    end
  end

  describe "the rate limit" do
    setup do
      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        attachment_upload: %{scale_ms: 86_400_000, id_limit: 2}
      )
    end

    test "a device's third upload in the window is a 429 and reads no body", ctx do
      assert ctx.token |> upload(ctx.task.id) |> json_response(201)
      # A refused upload counts too.
      assert ctx.token |> upload(ctx.task.id + 1_000_000) |> json_response(404)
      flush_puts()

      conn = upload(ctx.token, ctx.task.id)
      assert %{"error" => "rate_limited"} = json_response(conn, 429)
      assert [seconds] = get_resp_header(conn, "retry-after")
      assert String.to_integer(seconds) > 0
      refute_received {:storage_put, _key}
      assert [_one] = files()
    end

    test "another device of the same person has its own limit", ctx do
      for _ <- 1..2, do: ctx.token |> upload(ctx.task.id) |> json_response(201)
      assert ctx.token |> upload(ctx.task.id) |> json_response(429)

      assert ctx.member |> token() |> upload(ctx.task.id) |> json_response(201)
    end
  end

  describe "privacy" do
    @name "divorce-papers.jpg"

    test "the file's name reaches no log, telemetry or request param", ctx do
      attach_telemetry([@uploaded, @refused, [:kanban, :api, :request]])

      # The level production logs at; the test config drops everything under a warning.
      original = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: original) end)

      log =
        capture_log([level: :info], fn ->
          stored = upload(ctx.token, ctx.task.id, @name)
          assert json_response(stored, 201)
          assert stored.params == %{"id" => "#{ctx.task.id}"}
          refute inspect(stored.body_params) =~ @name

          assert ctx.token |> upload(ctx.task.id, @name, "no image") |> json_response(422)
          assert ctx.token |> upload_body(ctx.task.id, cut_off(@name)) |> json_response(400)
        end)

      # Non-vacuous: the requests themselves are logged.
      assert log =~ "POST /api/me/tasks/#{ctx.task.id}/attachments"
      refute log =~ "divorce-papers"

      assert_received {:telemetry_event, @uploaded, %{count: 1}, uploaded}
      assert_received {:telemetry_event, @refused, %{count: 1}, refused}
      assert refused.reason == :type_not_allowed
      refute inspect([uploaded, refused]) =~ "divorce-papers"

      assert_received {:telemetry_event, [:kanban, :api, :request], _, request}
      assert request.endpoint == "/api/me/tasks/:id/attachments"
      refute inspect(request) =~ "divorce-papers"
    end

    defp cut_off(name) do
      whole = multipart([file_part(name, jpeg(500))])
      binary_part(whole, 0, 300)
    end
  end

  describe "the temporary file" do
    test "is removed after a stored and a refused upload", ctx do
      for {name, bytes} <- [{"photo.jpg", jpeg()}, {"photo.jpg", "no image"}, {"\u200B", jpeg()}] do
        before = temp_files()
        upload(ctx.token, ctx.task.id, name, bytes)
        assert temp_files() -- before == []
      end

      before = temp_files()
      two = multipart([file_part("1.jpg", jpeg()), file_part("2.jpg", jpeg())])
      assert ctx.token |> upload_body(ctx.task.id, two) |> json_response(422)
      assert temp_files() -- before == []
    end

    # Plug.Upload's own directory; no other test runs beside this module.
    defp temp_files do
      {:ok, probe} = Plug.Upload.random_file("probe")
      Plug.Upload.delete(probe)
      probe |> Path.dirname() |> File.ls!()
    end
  end

  describe "Every Locale" do
    test "a refusal is in the device's language, in the web's words", ctx do
      for locale <- @locales do
        token = token(ctx.member, %{locale: locale})

        assert %{"message" => type} =
                 token |> upload(ctx.task.id, "a.jpg", "no image") |> json_response(422)

        assert type == web_sentence(:type_not_allowed, locale)

        assert %{"message" => one} =
                 token |> upload_body(ctx.task.id, multipart([])) |> json_response(422)

        assert one ==
                 Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
                   Gettext.gettext(KanbanWeb.Gettext, "Send one file at a time.")
                 end)
      end
    end

    test "every language has its own sentence for one file at a time" do
      sentences =
        for locale <- @locales do
          Gettext.with_locale(KanbanWeb.Gettext, locale, fn ->
            Gettext.gettext(KanbanWeb.Gettext, "Send one file at a time.")
          end)
        end

      assert sentences |> Enum.uniq() |> length() == length(@locales)
    end
  end

  defp sign_out(user) do
    scope = user_scope_fixture(user)
    [device] = Devices.list_devices(scope)
    {:ok, _} = Devices.revoke_device(scope, device)
  end

  defp disable(user), do: {:ok, _} = Accounts.disable_user(user, admin_fixture())

  # No row, no stored bytes, and the key is free for a later try.
  defp assert_nothing_left do
    assert files() == []
    assert Repo.all(Nonce) == []
    assert stored_blobs() == []
  end

  # Uploads as the member, running `change` as the bytes are put in storage,
  # after every check made before that.
  defp while_the_file_is_stored(ctx, change) do
    Process.put(:on_put, fn key, source, opts ->
      change.()
      send(self(), :changed_meanwhile)
      Local.put(key, source, opts)
    end)

    conn = keyed_upload(ctx)
    assert_received :changed_meanwhile
    conn
  end

  defp keyed_upload(ctx) do
    key = [{"idempotency-key", Ecto.UUID.generate()}]
    upload_body(ctx.token, ctx.task.id, multipart([file_part("photo.jpg", jpeg())]), key)
  end

  # Uploads as the member, running `change` once in the middle: at the lookup of
  # the Idempotency-Key, which comes after the checks and the reading of the
  # body, and before the file is stored.
  defp while_the_file_arrives(ctx, change) do
    test_pid = self()
    handler_id = "me-attachment-rug-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      handler_id,
      [:kanban, :repo, :query],
      fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata[:source] == "device_nonces" do
          :telemetry.detach(handler_id)
          change.()
          send(test_pid, :changed_meanwhile)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    conn = keyed_upload(ctx)
    assert_received :changed_meanwhile
    conn
  end
end
