defmodule KanbanWeb.Plugs.AttestationBodyTest do
  @moduledoc """
  The cap on the body of a device attestation (W3449). The requests go through the
  real endpoint with no token, so a `401` means the body was read and parsed, and
  a `413` that it was refused before anyone was even authenticated.
  """
  use KanbanWeb.ConnCase, async: true

  alias KanbanWeb.Plugs.AttestationBody

  doctest AttestationBody

  @path "/api/me/devices/current/attestation"
  @limit 32_768

  # A JSON object of exactly `size` bytes.
  defp json_of_size(size) do
    body = ~s({"attestation":"#{String.duplicate("a", size - 18)}"})
    ^size = byte_size(body)
    body
  end

  defp send_body(conn, body, opts \\ []) do
    conn
    |> put_req_header("content-type", Keyword.get(opts, :type, "application/json"))
    |> dispatch(
      @endpoint,
      Keyword.get(opts, :method, :post),
      Keyword.get(opts, :path, @path),
      body
    )
  end

  defp request?(method, path),
    do: method |> Plug.Test.conn(path) |> AttestationBody.attestation_request?()

  describe "the endpoint" do
    test "takes a body of exactly 32 KiB", %{conn: conn} do
      conn = send_body(conn, json_of_size(@limit))

      assert conn.status == 401
      assert byte_size(conn.body_params["attestation"]) == @limit - 18
    end

    test "a body over the limit is refused before it is read", %{conn: conn} do
      {413, _headers, body} =
        assert_error_sent(413, fn -> send_body(conn, json_of_size(@limit + 1)) end)

      assert Jason.decode!(body)["message"] == "The request body is too large."
    end

    test "a huge body, and one behind an encoded path, is refused too", %{conn: conn} do
      assert_error_sent(413, fn -> send_body(conn, json_of_size(5_000_000)) end)

      assert_error_sent(413, fn ->
        send_body(conn, json_of_size(@limit + 1), path: "/api/me/devices/current/%61ttestation")
      end)
    end

    test "takes JSON only: a body of another type is never read, whatever its size", %{conn: conn} do
      conn =
        send_body(conn, "attestation=" <> String.duplicate("a", 5_000_000),
          type: "application/x-www-form-urlencoded"
        )

      assert conn.status == 401
      assert %Plug.Conn.Unfetched{} = conn.body_params
    end

    test "leaves the limit of the routes beside it alone", %{conn: conn} do
      body = json_of_size(@limit + 1)

      assert send_body(conn, body, method: :put, path: "/api/me/devices/current").status == 401
      assert send_body(conn, body, path: @path <> "_challenge").status == 401
      assert send_body(conn, body, path: "/api/tasks").status == 401
    end
  end

  describe "attestation_request?/1" do
    test "is a POST to the one path, percent-encoded or not" do
      assert request?(:post, @path)
      assert request?(:post, @path <> "/")
      assert request?(:post, "/api/%6De/devices/current/%61ttestation")
    end

    test "is no other method and no other path" do
      refute request?(:get, @path)
      refute request?(:put, @path)
      refute request?(:post, @path <> "_challenge")
      refute request?(:post, @path <> "/1")
      refute request?(:post, "/api/me/devices/1/attestation")
      refute request?(:post, "/me/devices/current/attestation")
      refute request?(:post, "/")
    end
  end

  test "parser_opts/1 replaces the parsers and the cap and keeps the rest" do
    opts = [parsers: [:urlencoded, :multipart, :json], pass: ["*/*"], json_decoder: Jason]
    changed = AttestationBody.parser_opts(opts)

    assert changed[:parsers] == [:json]
    assert changed[:length] == 32_768
    assert changed[:pass] == ["*/*"]
    assert changed[:json_decoder] == Jason
  end
end
