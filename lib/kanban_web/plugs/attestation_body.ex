defmodule KanbanWeb.Plugs.AttestationBody do
  @moduledoc """
  Caps the body of `POST /api/me/devices/current/attestation` (W3449), so a
  statement that is far too large is refused before it is read in full, decoded
  or checked.

  `KanbanWeb.Plugs.Parsers` parses that one route with `parser_opts/1`: JSON only,
  at most `max_bytes/0` bytes. A larger body gets the endpoint's own `413`, as on
  every other route, and a body that is not JSON is not read at all, so the
  statement counts as missing. Apple's own example, about 8 KB in base64, fits
  several times over; the statement inside has a smaller limit still
  (`Kanban.Devices.AppAttest.Verifier`).
  """

  @max_bytes 32_768

  @doc """
  The most bytes the body may take: 32 KiB.

      iex> KanbanWeb.Plugs.AttestationBody.max_bytes()
      32_768
  """
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The `Plug.Parsers` options for the attestation route, from the endpoint's
  options `opts`: JSON only, capped at `max_bytes/0`.
  """
  @spec parser_opts(keyword()) :: keyword()
  def parser_opts(opts) when is_list(opts),
    do: Keyword.merge(opts, parsers: [:json], length: @max_bytes)

  @doc """
  Whether `conn` sends an attestation. The path segments are decoded as the
  router decodes them (`KanbanWeb.PathScope`), so a percent-encoded path is capped
  too.
  """
  @spec attestation_request?(Plug.Conn.t()) :: boolean()
  def attestation_request?(%Plug.Conn{method: "POST", path_info: path_info}) do
    Enum.map(path_info, &URI.decode/1) == ["api", "me", "devices", "current", "attestation"]
  end

  def attestation_request?(%Plug.Conn{}), do: false
end
