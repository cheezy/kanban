defmodule KanbanWeb.API.Me.AttachmentDownloadTest do
  @moduledoc """
  `GET /api/me/tasks/:id/attachments/:attachment_id`
  (`KanbanWeb.API.Me.AttachmentController.download/2`, W3445): the app fetches
  the bytes of one of a task's files.
  """
  # async: false - these tests change the storage adapter, plan enforcement
  # and the rate limits, all application env.
  use KanbanWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Kanban.AccountsFixtures
  import Kanban.AttachmentHookStorage
  import Kanban.AttachmentsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.PlansHelpers
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers
  import Kanban.WorkspacesFixtures
  import KanbanWeb.MultipartHelpers

  alias Kanban.Accounts
  alias Kanban.ApiTokens
  alias Kanban.Attachments
  alias Kanban.Attachments.Storage
  alias Kanban.Attachments.Storage.Local
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Boards
  alias Kanban.Devices
  alias Kanban.Repo
  alias Kanban.Tasks.TaskComment

  @not_found %{"error" => "Not Found"}
  @signed_out %{"error" => "Invalid access token"}
  @downloaded [:kanban, :attachment, :downloaded]
  @locales ~w(de en es fr ja pt zh)

  setup do
    use_hook_storage()

    owner = user_fixture()
    board = board_fixture(owner)
    task = board |> column_fixture() |> task_fixture()
    {member, token} = member(board, owner, :read_only)

    %{owner: owner, board: board, task: task, member: member, token: token}
  end

  defp member(board, owner, access) do
    member = user_fixture()
    {:ok, _} = Boards.add_user_to_board(board, member, access, owner)
    {member, token(member)}
  end

  defp token(user, attrs \\ %{}) do
    {_device, tokens} = user |> user_scope_fixture() |> device_with_tokens_fixture(attrs)
    tokens.access_token
  end

  defp authed(token), do: put_req_header(build_conn(), "authorization", "Bearer " <> token)
  defp file_path(task_id, id), do: "/api/me/tasks/#{task_id}/attachments/#{id}"
  defp download(token, task_id, id), do: token |> authed() |> get(file_path(task_id, id))
  defp header(conn, name), do: get_resp_header(conn, name)

  defp sign_out(user) do
    scope = user_scope_fixture(user)
    [device] = Devices.list_devices(scope)
    {:ok, _} = Devices.revoke_device(scope, device)
  end

  # A refusal is JSON, never cached, and carries none of a file's headers.
  defp assert_refused(conn, status, body) do
    assert json_response(conn, status) == body
    assert header(conn, "cache-control") == ["private, no-store"]
    assert header(conn, "content-disposition") == []
  end

  describe "a download" do
    test "the download answers the bytes and headers", ctx do
      bytes = tiny_png()
      attrs = %{filename: "sync button.png", content_type: "image/png"}
      photo = stored_attachment_fixture(ctx.task, bytes, attrs)

      conn = download(ctx.token, ctx.task.id, photo.id)

      assert response(conn, 200) == bytes
      assert conn.state == :chunked
      assert header(conn, "content-type") == ["image/png"]
      assert header(conn, "content-length") == ["#{byte_size(bytes)}"]
      assert header(conn, "x-content-type-options") == ["nosniff"]
      assert header(conn, "cache-control") == ["private, no-store"]
      assert header(conn, "cross-origin-resource-policy") == ["same-origin"]

      assert header(conn, "content-disposition") ==
               ["attachment; filename=\"sync button.png\"; filename*=UTF-8''sync%20button.png"]

      assert header(conn, "content-security-policy") ==
               ["default-src 'none'; frame-ancestors 'none'; sandbox"]
    end

    test "a file larger than one chunk arrives whole", ctx do
      bytes = :crypto.strong_rand_bytes(200_000)
      file = stored_attachment_fixture(ctx.task, bytes, %{content_type: "application/pdf"})

      conn = download(ctx.token, ctx.task.id, file.id)

      assert response(conn, 200) == bytes
      assert header(conn, "content-type") == ["application/pdf"]
    end

    test "a page or a script is sent as a file, never as something that runs", ctx do
      page = %{filename: "x.html", content_type: "text/html"}
      file = stored_attachment_fixture(ctx.task, "<script>alert(1)</script>", page)

      conn = download(ctx.token, ctx.task.id, file.id)

      assert response(conn, 200) == "<script>alert(1)</script>"
      assert header(conn, "content-type") == ["application/octet-stream"]
      assert header(conn, "x-content-type-options") == ["nosniff"]
      assert ["attachment;" <> _ = _disposition] = header(conn, "content-disposition")
    end

    test "a file on one of the task's comments downloads", ctx do
      comment = Repo.insert!(%TaskComment{task_id: ctx.task.id, content: "The log"})
      file = stored_attachment_fixture(ctx.task, "log line", %{comment: comment})

      assert ctx.token |> download(ctx.task.id, file.id) |> response(200) == "log line"
    end

    test "a photo uploaded by one device is downloaded by another member", ctx do
      {_uploader, uploader_token} = member(ctx.board, ctx.owner, :modify)
      bytes = jpeg(3_000, 5)

      stored =
        uploader_token
        |> authed()
        |> put_multipart()
        |> post(
          "/api/me/tasks/#{ctx.task.id}/attachments",
          multipart([file_part("board.jpg", bytes)])
        )
        |> json_response(201)

      # The reader finds it in the task's detail, and fetches it from there.
      detail = ctx.token |> authed() |> get("/api/me/tasks/#{ctx.task.id}") |> json_response(200)
      assert detail["data"]["attachments"] == [stored["data"]]

      conn = download(ctx.token, ctx.task.id, stored["data"]["id"])

      assert response(conn, 200) == bytes
      assert sha256_hex(conn.resp_body) == stored["data"]["sha256"]
      assert header(conn, "content-type") == ["image/jpeg"]
    end

    test "a HEAD gets the headers and no body", ctx do
      file = stored_attachment_fixture(ctx.task, "twelve bytes")
      attach_telemetry(@downloaded)

      conn = ctx.token |> authed() |> head(file_path(ctx.task.id, file.id))

      assert response(conn, 200) == ""
      assert header(conn, "content-length") == ["12"]
      assert header(conn, "x-content-type-options") == ["nosniff"]
      assert_received {:telemetry_event, @downloaded, %{count: 1}, %{via: :head}}
    end

    test "is counted once as a download by this person", ctx do
      file = stored_attachment_fixture(ctx.task, "counted")
      attach_telemetry(@downloaded)

      assert ctx.token |> download(ctx.task.id, file.id) |> response(200)

      assert_received {:telemetry_event, @downloaded, %{count: 1, byte_size: 7}, metadata}
      assert metadata.user_id == ctx.member.id
      assert metadata.via == :download
      refute_received {:telemetry_event, @downloaded, _measurements, _metadata}
    end
  end

  describe "the Accept header" do
    test "an image, any type and no header at all get the file", ctx do
      file = stored_attachment_fixture(ctx.task, tiny_png(), %{content_type: "image/png"})

      types =
        for accept <- ["image/*", "image/png", "*/*", "application/octet-stream"] do
          ctx.token
          |> authed()
          |> put_req_header("accept", accept)
          |> get(file_path(ctx.task.id, file.id))
          |> header("content-type")
        end

      assert types == List.duplicate(["image/png"], 4)
      assert ctx.token |> download(ctx.task.id, file.id) |> response(200) == tiny_png()
    end

    test "a refusal is JSON even to a client that asks for an image", ctx do
      conn =
        ctx.token
        |> authed()
        |> put_req_header("accept", "image/*")
        |> get(file_path(ctx.task.id, 9_999_999))

      assert_refused(conn, 404, @not_found)
    end
  end

  describe "the file name in the header" do
    # The disposition of a download of a file with this name, which is put in
    # the row as it is, past the upload's own cleaning.
    defp disposition(ctx, name) do
      file = stored_attachment_fixture(ctx.task, "named", %{filename: name})
      conn = download(ctx.token, ctx.task.id, file.id)

      assert response(conn, 200) == "named"
      assert [disposition] = header(conn, "content-disposition")
      {conn, disposition}
    end

    defp sent_name(disposition) do
      [_all, encoded] = Regex.run(~r/; filename\*=UTF-8''([A-Za-z0-9._~%-]+)\z/, disposition)
      URI.decode(encoded)
    end

    test "an accented name is sent in the header safely", ctx do
      {_conn, disposition} = disposition(ctx, "Café à Zürich.png")

      assert disposition =~ ~r/\A[\x20-\x7E]+\z/
      assert sent_name(disposition) == "Café à Zürich.png"
    end

    test "a Japanese name and an emoji are not lost", ctx do
      {_conn, disposition} = disposition(ctx, "写真 🚀.png")

      assert disposition =~ ~r/\Aattachment; filename="[\x20-\x7E]+"; filename\*=/
      assert sent_name(disposition) == "写真 🚀.png"
    end

    test "a line break cannot split the header", ctx do
      {conn, disposition} = disposition(ctx, "a\r\nX-Injected: 1.png")

      assert header(conn, "x-injected") == []
      refute disposition =~ ~r/[\r\n]/
      assert sent_name(disposition) =~ ".png"
    end

    test "a bare line feed or carriage return cannot either", ctx do
      {conn, fed} = disposition(ctx, "a\nSet-Cookie: x=1.png")
      {_conn, returned} = disposition(ctx, "a\rSet-Cookie: x=1.png")

      assert header(conn, "set-cookie") == []
      refute fed =~ ~r/[\r\n]/
      refute returned =~ ~r/[\r\n]/
    end

    test "a quote cannot end the name early", ctx do
      {_conn, disposition} = disposition(ctx, ~s(my "best"; filename=x.png))

      assert [_all, ascii] =
               Regex.run(~r/\Aattachment; filename="([^"]*)"; filename\*=/, disposition)

      refute ascii =~ ~s(")
      assert sent_name(disposition) =~ "best"
    end
  end

  describe "a missing attachment" do
    test "another task's attachment answers 404", ctx do
      other = ctx.board |> column_fixture() |> task_fixture()
      theirs = stored_attachment_fixture(other, "of the other task")
      attach_telemetry(@downloaded)

      assert_refused(download(ctx.token, ctx.task.id, theirs.id), 404, @not_found)
      refute_received {:telemetry_event, @downloaded, _measurements, _metadata}
    end

    test "the same id under its own task answers 200", ctx do
      other = ctx.board |> column_fixture() |> task_fixture()
      theirs = stored_attachment_fixture(other, "of the other task")

      assert ctx.token |> download(other.id, theirs.id) |> response(200) == "of the other task"
    end

    test "an attachment on a board the person cannot read answers 404 under both tasks", ctx do
      foreign = user_fixture() |> board_fixture() |> column_fixture() |> task_fixture()
      secret = stored_attachment_fixture(foreign, "secret")

      assert_refused(download(ctx.token, foreign.id, secret.id), 404, @not_found)
      assert_refused(download(ctx.token, ctx.task.id, secret.id), 404, @not_found)
    end

    test "a deleted attachment answers 404", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes", %{uploaded_by: ctx.owner})

      detail = ctx.token |> authed() |> get("/api/me/tasks/#{ctx.task.id}") |> json_response(200)
      assert [%{"id" => id}] = detail["data"]["attachments"]
      assert id == file.id

      {:ok, _} = ctx.owner |> user_scope_fixture() |> Attachments.delete_attachment(file)

      assert_refused(download(ctx.token, ctx.task.id, id), 404, @not_found)
    end

    test "a file whose task was deleted answers 404", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")
      Repo.delete!(ctx.task)

      assert_refused(download(ctx.token, ctx.task.id, file.id), 404, @not_found)
    end

    test "an id that is not one answers 404 in either place", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")

      for bad <- ["abc", "0", "-1", "1.5", "99999999999999999999"] do
        assert_refused(download(ctx.token, ctx.task.id, bad), 404, @not_found)
        assert_refused(download(ctx.token, bad, file.id), 404, @not_found)
      end
    end
  end

  describe "storage" do
    test "a file missing from storage answers a clear error and no crash", ctx do
      gone = attachment_fixture(ctx.task, %{filename: "divorce-papers.pdf"})

      log =
        capture_log(fn ->
          conn = download(ctx.token, ctx.task.id, gone.id)
          assert_refused(conn, 404, @not_found)
          refute conn.resp_body =~ gone.storage_key
        end)

      assert log =~ "attachment_id=#{gone.id} reason=:not_found"
      refute log =~ gone.storage_key
      refute log =~ "divorce-papers"
    end

    test "a file removed from storage as it is opened answers 404", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")

      Process.put(:on_stream, fn key ->
        :ok = Local.delete(key)
        Local.stream(key)
      end)

      capture_log(fn ->
        assert_refused(download(ctx.token, ctx.task.id, file.id), 404, @not_found)
      end)
    end

    test "storage that is down is a 503 in the device's language", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")
      Process.put(:on_stream, fn _key -> {:error, :storage_unavailable} end)

      messages =
        for locale <- @locales do
          token = token(ctx.member, %{locale: locale})

          {conn, log} = with_log(fn -> download(token, ctx.task.id, file.id) end)

          assert %{"error" => "storage_unavailable", "message" => message} =
                   json_response(conn, 503)

          refute conn.resp_body =~ file.storage_key
          refute log =~ file.storage_key
          message
        end

      assert messages |> Enum.uniq() |> length() == length(@locales)
    end

    test "storage that is down is a 503 for a HEAD too", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")
      Process.put(:on_stream, fn _key -> {:error, :storage_unavailable} end)

      capture_log(fn ->
        conn = ctx.token |> authed() |> head(file_path(ctx.task.id, file.id))
        assert response(conn, 503) == ""
        assert header(conn, "content-disposition") == []
      end)
    end
  end

  describe "rights" do
    test "every member may download, a read-only one included", ctx do
      file = stored_attachment_fixture(ctx.task, "shared")
      {_modifier, modifier} = member(ctx.board, ctx.owner, :modify)

      bodies =
        for token <- [ctx.token, modifier, token(ctx.owner)],
            do: token |> download(ctx.task.id, file.id) |> response(200)

      assert bodies == ["shared", "shared", "shared"]
    end

    test "a stranger, and a public board's visitor, get the same 404", ctx do
      file = stored_attachment_fixture(ctx.task, "private")
      stranger = token(user_fixture())

      assert_refused(download(stranger, ctx.task.id, file.id), 404, @not_found)

      ctx.board |> Ecto.Changeset.change(read_only: true) |> Repo.update!()
      assert_refused(download(stranger, ctx.task.id, file.id), 404, @not_found)
    end

    test "a member removed since the list was read gets 404", ctx do
      file = stored_attachment_fixture(ctx.task, "private")
      assert ctx.token |> download(ctx.task.id, file.id) |> response(200)

      {:ok, _} = Boards.remove_user_from_board(ctx.board, ctx.member, ctx.owner)

      assert_refused(download(ctx.token, ctx.task.id, file.id), 404, @not_found)
    end

    test "an agent API token, a made-up one and none are refused", ctx do
      file = stored_attachment_fixture(ctx.task, "private")

      {:ok, {_api_token, agent}} =
        ApiTokens.create_api_token(ctx.owner, ctx.board, %{name: "Agent"})

      assert_refused(download(agent, ctx.task.id, file.id), 401, @signed_out)
      assert_refused(download("made-up", ctx.task.id, file.id), 401, @signed_out)
      assert build_conn() |> get(file_path(ctx.task.id, file.id)) |> json_response(401)
    end
  end

  describe "a device signed out while its file is opened" do
    # Downloads as the member, running `change` as storage opens the file,
    # after every other check.
    defp while_the_file_opens(ctx, change, request \\ &download/3) do
      file = stored_attachment_fixture(ctx.task, "never sent")

      Process.put(:on_stream, fn key ->
        change.()
        send(self(), :changed_meanwhile)
        Local.stream(key)
      end)

      conn = request.(ctx.token, ctx.task.id, file.id)
      assert_received :changed_meanwhile
      conn
    end

    test "gets 401 and no bytes", ctx do
      conn = while_the_file_opens(ctx, fn -> sign_out(ctx.member) end)

      assert_refused(conn, 401, @signed_out)
      assert [challenge] = header(conn, "www-authenticate")
      assert challenge =~ "invalid_token"
    end

    test "gets 401 when the account is disabled instead", ctx do
      conn =
        while_the_file_opens(ctx, fn ->
          {:ok, _} = Accounts.disable_user(ctx.member, admin_fixture())
        end)

      assert_refused(conn, 401, @signed_out)
    end

    test "gets 401 for a HEAD too", ctx do
      head = fn token, task_id, id -> token |> authed() |> head(file_path(task_id, id)) end
      conn = while_the_file_opens(ctx, fn -> sign_out(ctx.member) end, head)

      assert response(conn, 401) == ""
      assert header(conn, "content-disposition") == []
    end

    test "gets a 500 and no bytes in the instant after the last check", ctx do
      test_pid = self()
      handler_id = "me-download-rug-#{System.unique_integer([:positive])}"
      on_exit(fn -> :telemetry.detach(handler_id) end)

      # The first read of the device once the file is open is the last check.
      after_the_last_check = fn _event, _measurements, metadata, _config ->
        if self() == test_pid and metadata[:source] == "user_devices" do
          :telemetry.detach(handler_id)
          sign_out(ctx.member)
        end
      end

      watch = fn ->
        :telemetry.attach(handler_id, [:kanban, :repo, :query], after_the_last_check, nil)
      end

      {500, headers, body} =
        assert_error_sent(500, fn -> while_the_file_opens(ctx, watch) end)

      refute body =~ "never sent"
      refute List.keymember?(headers, "content-disposition", 0)
    end

    test "is not mistaken for another of the person's devices", ctx do
      other = token(ctx.member)
      scope = user_scope_fixture(ctx.member)
      {:ok, %{id: other_id}} = Devices.fetch_by_access_token(other)
      other_device = scope |> Devices.list_devices() |> Enum.find(&(&1.id == other_id))

      conn =
        while_the_file_opens(ctx, fn -> {:ok, _} = Devices.revoke_device(scope, other_device) end)

      assert response(conn, 200) == "never sent"
    end
  end

  describe "the plan" do
    test "a board outside the plan gets the web's refusal and no bytes", ctx do
      file = stored_attachment_fixture(ctx.task, "hidden")
      enforce_plans()

      assert_refused(download(ctx.token, ctx.task.id, file.id), 403, %{
        "error" => "plan_required",
        "feature" => "attachments",
        "message" => "Attachments are available to boards in an Organization."
      })

      # The file is kept, only hidden.
      assert Repo.get(TaskAttachment, file.id)
      assert Storage.exists(file.storage_key) == {:ok, true}
    end

    test "a stranger to that board still gets the 404", ctx do
      file = stored_attachment_fixture(ctx.task, "hidden")
      enforce_plans()

      assert_refused(download(token(user_fixture()), ctx.task.id, file.id), 404, @not_found)
    end

    test "a board in an Organization is served", ctx do
      file = stored_attachment_fixture(ctx.task, "paid")
      organization = organization_fixture()
      workspace = org_workspace_fixture(organization)
      ctx.board |> Ecto.Changeset.change(workspace_id: workspace.id) |> Repo.update!()
      enforce_plans()

      assert ctx.token |> download(ctx.task.id, file.id) |> response(200) == "paid"
    end
  end

  describe "the rate limit" do
    setup do
      previous = Application.fetch_env(:kanban, Kanban.RateLimit)

      on_exit(fn ->
        case previous do
          {:ok, value} -> Application.put_env(:kanban, Kanban.RateLimit, value)
          :error -> Application.delete_env(:kanban, Kanban.RateLimit)
        end
      end)

      Application.put_env(:kanban, Kanban.RateLimit,
        enabled: true,
        attachment_download: %{scale_ms: 86_400_000, id_limit: 2}
      )
    end

    test "a device's third download in the window is a 429", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")

      assert ctx.token |> download(ctx.task.id, file.id) |> response(200)
      # A refused download counts too.
      assert ctx.token |> download(ctx.task.id, file.id + 1_000_000) |> response(404)

      conn = download(ctx.token, ctx.task.id, file.id)

      assert %{"error" => "rate_limited"} = json_response(conn, 429)
      assert [seconds] = header(conn, "retry-after")
      assert String.to_integer(seconds) > 0
    end

    test "another device of the same person has its own limit", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes")

      for _ <- 1..2, do: assert(ctx.token |> download(ctx.task.id, file.id) |> response(200))
      assert ctx.token |> download(ctx.task.id, file.id) |> response(429)

      assert ctx.member |> token() |> download(ctx.task.id, file.id) |> response(200)
    end
  end

  describe "privacy" do
    test "the file's name reaches no log or telemetry", ctx do
      file = stored_attachment_fixture(ctx.task, "bytes", %{filename: "divorce-papers.pdf"})
      attach_telemetry([@downloaded, [:kanban, :api, :request]])

      # The level production logs at; the test config drops everything under a warning.
      original = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: original) end)

      log =
        capture_log([level: :info], fn ->
          assert ctx.token |> download(ctx.task.id, file.id) |> response(200)
        end)

      # Non-vacuous: the request itself is logged.
      assert log =~ "GET #{file_path(ctx.task.id, file.id)}"
      refute log =~ "divorce-papers"

      assert_received {:telemetry_event, @downloaded, _measurements, downloaded}
      assert_received {:telemetry_event, [:kanban, :api, :request], _, request}
      assert request.endpoint == "/api/me/tasks/:id/attachments/:attachment_id"
      refute inspect([downloaded, request]) =~ "divorce-papers"
    end
  end
end
