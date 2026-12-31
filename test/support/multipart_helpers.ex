defmodule KanbanWeb.MultipartHelpers do
  @moduledoc """
  Raw `multipart/form-data` bodies and image bytes for tests of
  `POST /api/me/tasks/:id/attachments` (W3444).

  `Phoenix.ConnTest` hands a `%Plug.Upload{}` param to the controller as it
  is, past every body limit, so a test of the limits must send the bytes a
  client would.
  """

  import Plug.Conn, only: [put_req_header: 3]

  @boundary "stride-test-boundary"

  @doc "The content type of a body `multipart/1` made."
  def multipart_type, do: "multipart/form-data; boundary=#{@boundary}"

  @doc "A whole body of the given parts."
  def multipart(parts), do: IO.iodata_to_binary([parts, "--", @boundary, "--\r\n"])

  @doc """
  One file part. `opts`: `:name`, the part's name (`file`); `:type`, its
  declared content type (`image/jpeg`).
  """
  def file_part(filename, bytes, opts \\ []) do
    name = Keyword.get(opts, :name, "file")
    type = Keyword.get(opts, :type, "image/jpeg")

    part(
      ~s(content-disposition: form-data; name="#{name}"; filename="#{filename}"\r\n) <>
        "content-type: #{type}",
      bytes
    )
  end

  @doc "One field that is no file."
  def field_part(name, value), do: part(~s(content-disposition: form-data; name="#{name}"), value)

  @doc "One part with the given header lines."
  def part(headers, bytes), do: ["--", @boundary, "\r\n", headers, "\r\n\r\n", bytes, "\r\n"]

  @doc "Puts the multipart content type on `conn`."
  def put_multipart(conn), do: put_req_header(conn, "content-type", multipart_type())

  @doc """
  A JPEG of exactly `size` bytes, at least 10, as the content checks see one:
  a comment segment, then scan data that no check reads. `fill` is the byte
  the scan is made of, so two files of one size can differ.
  """
  def jpeg(size \\ 64, fill \\ 0) when size >= 10 do
    head = <<0xFF, 0xD8, 0xFF, 0xFE, 2::16, 0xFF, 0xDA, 0, 2>>
    head <> :binary.copy(<<fill>>, size - byte_size(head))
  end

  @doc "A minimal GIF."
  def gif, do: "GIF89a" <> <<1::little-16, 1::little-16, 0, 0, 0, 0x3B>>

  @doc "A minimal lossless WebP."
  def webp, do: "RIFF" <> <<17::little-32>> <> "WEBPVP8L" <> <<5::little-32, 0x2F, 0, 0, 0, 0>>
end
