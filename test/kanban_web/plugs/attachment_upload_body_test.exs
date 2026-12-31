defmodule KanbanWeb.Plugs.AttachmentUploadBodyTest do
  @moduledoc """
  The body of a photo upload (W3444): which requests are uploads, what
  `read/1` makes of a body, and what a client on a real connection sees when a
  refusal is sent before its file was read.
  """
  # async: false - some tests change the attachment limits, application env.
  use KanbanWeb.ConnCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ColumnsFixtures
  import Kanban.DevicesFixtures
  import Kanban.TasksFixtures
  import Kanban.TelemetryHelpers, only: [attach_telemetry: 2]
  import KanbanWeb.MultipartHelpers

  alias Kanban.Attachments.Limits
  alias Kanban.Attachments.TaskAttachment
  alias Kanban.Repo
  alias KanbanWeb.Plugs.AttachmentUploadBody

  @timeout 10_000

  defp put_limit(bytes) do
    previous = Application.fetch_env(:kanban, Limits)
    Application.put_env(:kanban, Limits, max_file_bytes: bytes)

    on_exit(fn ->
      case previous do
        {:ok, value} -> Application.put_env(:kanban, Limits, value)
        :error -> Application.delete_env(:kanban, Limits)
      end
    end)
  end

  defp deferred(body) do
    :post
    |> Plug.Test.conn("/api/me/tasks/1/attachments", body)
    |> put_multipart()
    |> AttachmentUploadBody.defer()
  end

  describe "upload_request?/1" do
    test "is a POST to the upload path, percent-encoded or not" do
      for path <- [
            "/api/me/tasks/1/attachments",
            "/api/me/tasks/abc/attachments",
            "/api/me/tasks/1/%61ttachments",
            "/api/%6De/tasks/1/attachments/"
          ] do
        assert :post |> Plug.Test.conn(path) |> AttachmentUploadBody.upload_request?()
      end
    end

    test "is no other method" do
      for method <- [:get, :put, :patch, :delete, :head, :options] do
        conn = Plug.Test.conn(method, "/api/me/tasks/1/attachments")
        refute AttachmentUploadBody.upload_request?(conn)
      end
    end

    test "is no other path" do
      for path <- [
            "/api/me/tasks",
            "/api/me/tasks/1",
            "/api/me/tasks/attachments",
            "/api/me/tasks/1/attachments/2",
            "/api/me/tasks/1/comments",
            "/api/me/goals/1/attachments",
            "/api/tasks/1/attachments",
            "/me/tasks/1/attachments"
          ] do
        refute :post |> Plug.Test.conn(path) |> AttachmentUploadBody.upload_request?()
      end
    end
  end

  describe "read/1" do
    test "returns the one file on disk with the name it came with" do
      bytes = jpeg(300_000, 5)
      conn = [file_part("a b.jpg", bytes, type: "image/gif")] |> multipart() |> deferred()

      assert {:ok, %Plug.Upload{} = upload, read} = AttachmentUploadBody.read(conn)
      assert upload.filename == "a b.jpg"
      assert File.read!(upload.path) == bytes
      Plug.Upload.delete(upload)

      # A body read to its end keeps the connection open.
      assert read |> send_resp(201, "") |> get_resp_header("connection") == []
    end

    test "takes a file of exactly the limit and no byte more" do
      put_limit(200_000)

      assert {:ok, upload, _conn} =
               [file_part("a.jpg", jpeg(200_000))]
               |> multipart()
               |> deferred()
               |> AttachmentUploadBody.read()

      assert File.stat!(upload.path).size == 200_000
      Plug.Upload.delete(upload)

      assert {:error, :too_large, conn} =
               [file_part("a.jpg", jpeg(200_001))]
               |> multipart()
               |> deferred()
               |> AttachmentUploadBody.read()

      assert conn |> send_resp(413, "") |> get_resp_header("connection") == ["close"]
    end

    test "limits what is no file to 64 KB" do
      small = field_part("caption", String.duplicate("c", 60_000))
      large = field_part("caption", String.duplicate("c", 65_000))
      file = file_part("a.jpg", jpeg())

      assert {:ok, upload, _conn} =
               [small, file] |> multipart() |> deferred() |> AttachmentUploadBody.read()

      Plug.Upload.delete(upload)

      assert {:error, :too_large, _conn} =
               [large, file] |> multipart() |> deferred() |> AttachmentUploadBody.read()
    end

    test "two files are refused and neither is kept" do
      {:ok, probe} = Plug.Upload.random_file("probe")
      dir = Path.dirname(probe)
      before = File.ls!(dir)

      assert {:error, :one_file_only, _conn} =
               [file_part("a.jpg", jpeg()), file_part("b.jpg", jpeg(), name: "other")]
               |> multipart()
               |> deferred()
               |> AttachmentUploadBody.read()

      assert File.ls!(dir) -- before == []
      Plug.Upload.delete(probe)
    end

    test "a content type that is no multipart form is refused without reading" do
      for type <- [
            "application/json",
            "multipart/mixed; boundary=b",
            "multipart/form-data",
            "nonsense"
          ] do
        conn = put_req_header(deferred("body"), "content-type", type)
        assert {:error, :not_multipart, conn} = AttachmentUploadBody.read(conn)
        assert {:ok, "body", _conn} = read_body(conn)
        assert conn |> send_resp(415, "") |> get_resp_header("connection") == ["close"]
      end
    end
  end

  describe "on a real connection" do
    setup do
      server =
        start_supervised!(
          {Bandit, plug: KanbanWeb.Endpoint, ip: :loopback, port: 0, startup_log: false}
        )

      {:ok, {_address, port}} = ThousandIsland.listener_info(server)
      owner = user_fixture()
      task = owner |> board_fixture() |> column_fixture() |> task_fixture()
      {_device, tokens} = owner |> user_scope_fixture() |> device_with_tokens_fixture()

      %{port: port, task: task, token: tokens.access_token}
    end

    test "a whole upload is stored, and the connection serves the next request", ctx do
      socket = connect(ctx.port)
      send_upload(socket, ctx, ctx.token, jpeg(1_000_000))
      assert {201, headers, body} = read_response(socket)
      assert %{"data" => %{"byte_size" => 1_000_000}} = Jason.decode!(body)
      refute headers =~ "connection: close"

      send_upload(socket, ctx, ctx.token, jpeg())
      assert {201, _headers, _body} = read_response(socket)
    end

    test "a refusal sent before the file was read arrives whole", ctx do
      # Three times the socket buffers of a loopback connection: a server that
      # closed at once would reset the connection before the answer is read.
      socket = connect(ctx.port)
      send_upload(socket, ctx, "an expired token", jpeg(20_000_000))

      assert {401, headers, body} = read_response(socket)
      assert %{"error" => _} = Jason.decode!(body)
      assert headers =~ "connection: close"
      assert {:error, :closed} = :gen_tcp.recv(socket, 1, @timeout)
    end

    test "a file over the limit is told so, and nothing is stored", ctx do
      put_limit(1_000_000)
      socket = connect(ctx.port)
      send_upload(socket, ctx, ctx.token, jpeg(1_900_000))

      assert {413, headers, body} = read_response(socket)
      assert %{"error" => "too_large", "message" => _} = Jason.decode!(body)
      assert headers =~ "connection: close"
      assert Repo.aggregate(TaskAttachment, :count) == 0
    end

    test "a connection that breaks in the middle of the file stores nothing", ctx do
      attach_telemetry([:phoenix, :endpoint, :stop], any_process: true)
      path = "/api/me/tasks/#{ctx.task.id}/attachments"
      socket = connect(ctx.port)
      body = multipart([file_part("a.jpg", jpeg(1_000_000))])
      part = binary_part(body, 0, 400_000)
      :ok = :gen_tcp.send(socket, [request_head(ctx, ctx.token, body), part])
      :ok = :gen_tcp.close(socket)

      # The client is gone, so the server's own event tells when it is done.
      assert_receive {:telemetry_event, _event, _measurements,
                      %{conn: %{request_path: ^path, status: 400}}},
                     @timeout

      assert Repo.aggregate(TaskAttachment, :count) == 0
    end

    test "a client that waits for permission to send its file gets it", ctx do
      socket = connect(ctx.port)
      body = multipart([file_part("a.jpg", jpeg(100_000))])
      expect = "expect: 100-continue\r\n"
      :ok = :gen_tcp.send(socket, request_head(ctx, ctx.token, body, expect))

      assert "http/1.1 100 " <> _continue = read_head(socket, "")
      :ok = :gen_tcp.send(socket, body)
      assert {201, _headers, _body} = read_response(socket)
    end

    test "a refused client that waits for permission is never told to send its file", ctx do
      socket = connect(ctx.port)
      body = multipart([file_part("a.jpg", jpeg(1_000_000))])
      expect = "expect: 100-continue\r\n"
      :ok = :gen_tcp.send(socket, request_head(ctx, "an expired token", body, expect))

      assert {401, headers, _body} = read_response(socket)
      assert headers =~ "connection: close"
      assert {:error, :closed} = :gen_tcp.recv(socket, 1, @timeout)
    end

    test "a client that was given permission still reads why its file is refused", ctx do
      put_limit(1_000_000)
      socket = connect(ctx.port)
      body = multipart([file_part("a.jpg", jpeg(1_900_000))])
      expect = "expect: 100-continue\r\n"
      :ok = :gen_tcp.send(socket, request_head(ctx, ctx.token, body, expect))
      assert "http/1.1 100 " <> _continue = read_head(socket, "")

      # Over the limit already, but the server waits for the rest and drops it.
      <<over_the_limit::binary-size(1_500_000), rest::binary>> = body
      :ok = :gen_tcp.send(socket, over_the_limit)
      assert :gen_tcp.recv(socket, 1, 500) == {:error, :timeout}

      :ok = :gen_tcp.send(socket, rest)
      assert {413, _headers, body} = read_response(socket)
      assert %{"error" => "too_large"} = Jason.decode!(body)
      assert Repo.aggregate(TaskAttachment, :count) == 0
    end

    defp connect(port) do
      {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
      socket
    end

    defp send_upload(socket, ctx, token, bytes) do
      body = multipart([file_part("a.jpg", bytes)])
      :ok = :gen_tcp.send(socket, [request_head(ctx, token, body), body])
    end

    defp request_head(ctx, token, body, extra \\ "") do
      [
        "POST /api/me/tasks/#{ctx.task.id}/attachments HTTP/1.1\r\nhost: localhost\r\n",
        "authorization: Bearer #{token}\r\ncontent-type: #{multipart_type()}\r\n",
        "content-length: #{byte_size(body)}\r\n",
        extra,
        "\r\n"
      ]
    end

    defp read_response(socket) do
      "http/1.1 " <> <<status::binary-size(3), headers::binary>> = read_head(socket, "")
      [_all, length] = Regex.run(~r/content-length: (\d+)/, headers)
      {:ok, body} = :gen_tcp.recv(socket, String.to_integer(length), @timeout)
      {String.to_integer(status), headers, body}
    end

    defp read_head(socket, head) do
      if String.ends_with?(head, "\r\n\r\n") do
        String.downcase(head)
      else
        {:ok, byte} = :gen_tcp.recv(socket, 1, @timeout)
        read_head(socket, head <> byte)
      end
    end
  end
end
