defmodule KanbanWeb.EndpointBodyLimitsTest do
  @moduledoc """
  The request body limits as `KanbanWeb.Endpoint` configures them: JSON up to
  8 MB, which `docs/api/README.md` promises API clients, and Plug's defaults
  for form bodies. Each request goes through the real endpoint with no token,
  so a `401` means the body was read and parsed.
  """
  use KanbanWeb.ConnCase, async: true

  import KanbanWeb.MultipartHelpers

  @json_limit 8_000_000

  # A JSON object of exactly `size` bytes.
  defp json_of_size(size) do
    body = ~s({"pad":"#{String.duplicate("a", size - 10)}"})
    ^size = byte_size(body)
    body
  end

  defp post_body(conn, content_type, body) do
    conn
    |> put_req_header("content-type", content_type)
    |> post("/api/tasks", body)
  end

  test "a JSON body of 8 MB is parsed", %{conn: conn} do
    conn = post_body(conn, "application/json", json_of_size(@json_limit))

    assert conn.status == 401
    assert byte_size(conn.body_params["pad"]) == @json_limit - 10
  end

  test "a JSON body one byte over 8 MB gets the JSON 413", %{conn: conn} do
    {413, _headers, body} =
      assert_error_sent(413, fn ->
        post_body(conn, "application/json", json_of_size(@json_limit + 1))
      end)

    assert Jason.decode!(body)["message"] == "The request body is too large."
  end

  test "a urlencoded body keeps Plug's 1 MB limit", %{conn: conn} do
    body = "pad=" <> String.duplicate("a", 1_000_000)

    assert_error_sent(413, fn ->
      post_body(conn, "application/x-www-form-urlencoded", body)
    end)
  end

  test "a multipart part without a filename keeps Plug's 1 MB limit", %{conn: conn} do
    body =
      "--b\r\ncontent-disposition: form-data; name=\"pad\"\r\n\r\n" <>
        String.duplicate("a", 1_000_001) <> "\r\n--b--\r\n"

    assert_error_sent(413, fn ->
      post_body(conn, "multipart/form-data; boundary=b", body)
    end)
  end

  describe "the photo upload's larger limit (W3444)" do
    @upload "/api/me/tasks/1/attachments"

    # A file one byte over what every other route takes.
    defp over_the_old_limit(conn, method, path) do
      body = multipart([file_part("photo.jpg", jpeg(8_000_001))])
      conn |> put_multipart() |> dispatch(@endpoint, method, path, body)
    end

    test "the upload route takes a file over the old limit", %{conn: conn} do
      # No token, so the pipeline's own 401 is what answers.
      assert conn |> over_the_old_limit(:post, @upload) |> json_response(401)

      assert conn
             |> over_the_old_limit(:post, "/api/me/tasks/1/%61ttachments")
             |> json_response(401)
    end

    test "another route still refuses a body over the old limit", %{conn: conn} do
      for path <- [
            "/api/me/tasks",
            "/api/me/tasks/1/comments",
            "/api/me/tasks/1/attachments/1",
            "/api/me/reviews/1/approve",
            "/api/tasks/1/comments",
            "/api/tasks"
          ] do
        assert_error_sent(413, fn -> over_the_old_limit(conn, :post, path) end)
      end
    end

    test "another method on the upload's path still refuses it", %{conn: conn} do
      for method <- [:put, :patch] do
        assert_error_sent(413, fn -> over_the_old_limit(conn, method, @upload) end)
      end
    end

    test "a JSON body over the old limit is refused beside the upload", %{conn: conn} do
      assert_error_sent(413, fn ->
        conn
        |> put_req_header("content-type", "application/json")
        |> post("/api/me/tasks/1/comments", json_of_size(@json_limit + 1))
      end)
    end
  end
end
