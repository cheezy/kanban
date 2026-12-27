defmodule KanbanWeb.EndpointLiveCompressionTest do
  @moduledoc """
  The `/live` websocket compresses what it sends to a client that offers it
  (W3387). `Phoenix.LiveViewTest` opens no websocket, so these tests start a
  real server and speak the protocol over a TCP connection.
  """
  use KanbanWeb.ConnCase

  import Kanban.BoardsFixtures
  import Kanban.TasksFixtures

  alias Kanban.Columns
  alias Kanban.Tasks
  alias KanbanWeb.TaskLive.AttachmentUploads

  @offer "sec-websocket-extensions: permessage-deflate; client_max_window_bits\r\n"
  @timeout 5_000

  setup [:register_and_log_in_user, :start_server]

  test "live socket: a client that offers compression gets it", ctx do
    {_socket, response} = open(ctx, @offer)

    assert response =~ "HTTP/1.1 101"
    assert response =~ "sec-websocket-extensions: permessage-deflate"
  end

  test "live socket: a client without compression connects", ctx do
    {socket, response} = open(ctx, "")

    assert response =~ "HTTP/1.1 101"
    refute response =~ "sec-websocket-extensions"

    join(socket, ctx.page)
    assert {:plain, reply} = receive_frame(socket, "phx_reply")
    assert reply =~ ~s("status":"ok")
  end

  test "A page over a compressed connection gets its updates", %{user: user} = ctx do
    task = ready_task(user, "Shown over a compressed connection")
    {socket, _response} = open(ctx, @offer)
    join(socket, ctx.page)

    inflate = :zlib.open()
    :ok = :zlib.inflateInit(inflate, -15)
    assert {:compressed, reply} = receive_frame(socket, "phx_reply", inflate)
    assert reply =~ ~s("status":"ok")

    {:ok, _claimed, _hook} =
      Tasks.claim_next_task([], user, task.board_id, task.identifier, "Claude Opus 5.6")

    assert {:compressed, _update} = receive_frame(socket, task.title, inflate)
  end

  test "a long form that is sent again compressed keeps its connection", ctx do
    {socket, _response} = open(ctx, @offer)
    deflate = :zlib.open()
    :ok = :zlib.deflateInit(deflate, :default, :deflated, -15, 8, :default)
    inflate = :zlib.open()
    :ok = :zlib.inflateInit(inflate, -15)
    text = 22_000 |> :crypto.strong_rand_bytes() |> Base.encode64()

    # The second message is mostly a copy of the first, so it unpacks to far
    # more than 25 times its size.
    for ref <- ["1", "2"] do
      message = Jason.encode!([nil, ref, "phoenix", "heartbeat", %{text: text}])
      :ok = :gen_tcp.send(socket, frame(deflate(deflate, message), 1, 1, 1))

      assert {:compressed, reply} = receive_frame(socket, "phx_reply", inflate)
      assert reply =~ ~s([null,"#{ref}","phoenix")
    end
  end

  test "a piece of a very repetitive uploaded file keeps the connection", ctx do
    socket = AttachmentUploads.allow(%Phoenix.LiveView.Socket{}, :attachments)
    piece = String.duplicate("-", socket.assigns.uploads.attachments.chunk_size)

    {connection, _response} = open(ctx, @offer)
    deflate = :zlib.open()
    :ok = :zlib.deflateInit(deflate, :default, :deflated, -15, 8, :default)
    inflate = :zlib.open()
    :ok = :zlib.inflateInit(inflate, -15)

    message = Jason.encode!([nil, "1", "phoenix", "heartbeat", %{text: piece}])
    :ok = :gen_tcp.send(connection, frame(deflate(deflate, message), 1, 1, 1))

    assert {:compressed, reply} = receive_frame(connection, "phx_reply", inflate)
    assert reply =~ ~s([null,"1","phoenix")
  end

  test "a message over the size limit closes the connection, whole or in parts", ctx do
    half = String.duplicate("a", 200_001)

    {whole, _response} = open(ctx, @offer)
    :ok = :gen_tcp.send(whole, frame(half <> half, 1, 0, 1))
    assert closed_with(whole) == 1009

    {parts, _response} = open(ctx, @offer)
    :ok = :gen_tcp.send(parts, [frame(half, 0, 0, 1), frame(half, 1, 0, 0)])
    assert closed_with(parts) == 1009
  end

  test "long polling still connects", %{conn: conn} do
    body = conn |> get("/live/longpoll?vsn=2.0.0") |> json_response(200)

    assert %{"status" => 410, "token" => token} = body
    assert is_binary(token)
  end

  test "the mobile socket's settings are unchanged" do
    assert {_path, KanbanWeb.UserSocket, options} =
             List.keyfind(KanbanWeb.Endpoint.__sockets__(), "/api/socket", 0)

    assert options == [websocket: true, longpoll: false]
  end

  defp start_server(%{conn: conn}) do
    # The websocket options of the app's own server.
    options = Application.fetch_env!(:kanban, KanbanWeb.Endpoint)[:http][:websocket_options]

    server =
      start_supervised!(
        {Bandit,
         plug: KanbanWeb.Endpoint,
         ip: :loopback,
         port: 0,
         startup_log: false,
         websocket_options: options}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    %{port: port, page: load_page(conn)}
  end

  # What a browser takes from the Agents page to open its live connection.
  defp load_page(conn) do
    conn = get(conn, ~p"/agents")
    document = conn |> html_response(200) |> LazyHTML.from_document()
    main = LazyHTML.query(document, "[data-phx-main]")

    %{
      cookie: conn.resp_cookies["_kanban_key"].value,
      csrf: attribute(LazyHTML.query(document, "meta[name=csrf-token]"), "content"),
      id: attribute(main, "id"),
      session: attribute(main, "data-phx-session"),
      static: attribute(main, "data-phx-static")
    }
  end

  defp attribute(element, name), do: element |> LazyHTML.attribute(name) |> hd()

  defp open(%{port: port, page: page}, extensions) do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false])
    query = URI.encode_query(vsn: "2.0.0", _csrf_token: page.csrf)

    :ok =
      :gen_tcp.send(socket, [
        "GET /live/websocket?#{query} HTTP/1.1\r\nhost: localhost\r\n",
        "connection: upgrade\r\nupgrade: websocket\r\nsec-websocket-version: 13\r\n",
        "sec-websocket-key: #{Base.encode64(:crypto.strong_rand_bytes(16))}\r\n",
        "cookie: _kanban_key=#{page.cookie}\r\n",
        extensions,
        "\r\n"
      ])

    {socket, read_head(socket, "")}
  end

  defp read_head(socket, head) do
    if String.ends_with?(head, "\r\n\r\n"),
      do: String.downcase(head) |> String.replace("http/1.1", "HTTP/1.1"),
      else: read_head(socket, head <> read(socket, 1))
  end

  defp join(socket, page) do
    payload = %{
      url: "http://localhost/agents",
      params: %{_csrf_token: page.csrf, _mounts: 0},
      session: page.session,
      static: page.static
    }

    data = Jason.encode!(["1", "1", "lv:" <> page.id, "phx_join", payload])
    :ok = :gen_tcp.send(socket, frame(data, 1, 0, 1))
  end

  # A client masks its frames; a zero mask leaves the text as it is.
  defp frame(data, fin, compressed, opcode) do
    data = IO.iodata_to_binary(data)
    [<<fin::1, compressed::1, 0::2, opcode::4, 1::1, 127::7, byte_size(data)::64, 0::32>>, data]
  end

  defp deflate(deflate, data) do
    data = deflate |> :zlib.deflate(data, :sync) |> IO.iodata_to_binary()
    binary_part(data, 0, byte_size(data) - 4)
  end

  defp closed_with(socket) do
    <<1::1, 0::3, 8::4, 0::1, size::7>> = read(socket, 2)
    <<code::16, _reason::binary>> = read(socket, size)
    code
  end

  # Reads frames until one holds `text`, and says whether it came compressed.
  defp receive_frame(socket, text, inflate \\ nil) do
    <<1::1, compressed::1, 0::2, _opcode::4, 0::1, size::7>> = read(socket, 2)
    data = read(socket, frame_size(socket, size))
    data = if compressed == 1, do: inflate(inflate, data), else: data

    if data =~ text,
      do: {if(compressed == 1, do: :compressed, else: :plain), data},
      else: receive_frame(socket, text, inflate)
  end

  defp frame_size(socket, 126), do: socket |> read(2) |> :binary.decode_unsigned()
  defp frame_size(socket, 127), do: socket |> read(8) |> :binary.decode_unsigned()
  defp frame_size(_socket, size), do: size

  defp inflate(inflate, data) do
    inflate |> :zlib.inflate([data, <<0, 0, 0xFF, 0xFF>>]) |> IO.iodata_to_binary()
  end

  defp read(_socket, 0), do: ""

  defp read(socket, size) do
    {:ok, data} = :gen_tcp.recv(socket, size, @timeout)
    data
  end

  defp ready_task(user, title) do
    board = ai_optimized_board_fixture(user)
    ready = board |> Columns.list_columns() |> Enum.find(&(&1.name == "Ready"))
    task = task_fixture(ready, %{title: title})
    Map.put(task, :board_id, board.id)
  end
end
