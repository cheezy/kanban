defmodule Kanban.Push.LogRedaction do
  @moduledoc """
  Keeps the push credentials, and the key of the account that checks Android
  devices, out of the log.

  Pigeon and Goth hold the APNs `.p8` key and the FCM service account's
  private key in their child-spec arguments and process state, and OTP prints
  both in supervisor and crash reports when a dispatcher worker or the token
  server exits abnormally or fails to start. `Kanban.Devices.PlayIntegrity`
  hands its own service account's key to Goth inside a request, so the report of
  a request that crashes could hold it. `install/0` adds a `:logger`
  primary filter that replaces every line of each private key's body with
  `#{inspect("[REDACTED credential]")}` in each warning-or-worse event,
  whether the event is still a report term or has already been translated to
  a string. A body line shorter than 16 characters, such as the last line of
  an Apple `.p8` key, is replaced together with the line next to it, so it is
  redacted wherever the key is logged but never on its own inside ordinary
  text (`fragments/1`).

  It installs nothing when none of these keys is configured, which is
  always the case in dev and test. See docs/push-notifications.md.
  """

  alias Kanban.Devices.PlayIntegrity
  alias Kanban.Push.APNs
  alias Kanban.Push.FCM

  @filter_id :kanban_push_credentials
  @redacted "[REDACTED credential]"
  @levels [:warning, :error, :critical, :alert, :emergency]

  # A fragment shorter than this is not distinctive enough to redact on its
  # own; base64 PEM lines are 64 characters, the last one often far shorter,
  # so a short line is redacted joined to a neighbouring line (fragments/1).
  @min_fragment 16

  @doc """
  Adds the filter for the configured keys. Returns `:ok`, also when no
  key is configured (nothing is added) or the filter is already installed.
  """
  @spec install() :: :ok
  def install, do: install(@filter_id, configured_fragments())

  @doc false
  @spec install(atom(), [String.t()]) :: :ok
  def install(_filter_id, []), do: :ok

  def install(filter_id, fragments) do
    case :logger.add_primary_filter(filter_id, {&__MODULE__.filter/2, fragments}) do
      :ok -> :ok
      {:error, {:already_exist, _id}} -> :ok
    end
  end

  @doc "The redactable fragments of every configured private key."
  @spec configured_fragments() :: [String.t()]
  def configured_fragments do
    [
      private_key(APNs.config(), [:key]),
      private_key(FCM.config(), [:service_account, "private_key"]),
      private_key(PlayIntegrity.config(), [:service_account, "private_key"])
    ]
    |> Enum.flat_map(&fragments/1)
    |> Enum.uniq()
  end

  defp private_key({:ok, config}, path), do: get_in(config, path)
  defp private_key({:error, _not_configured}, _path), do: nil

  @doc """
  The fragments that redact every body line of a PEM private key, the base64
  lines between its `-----BEGIN` and `-----END` lines.

  A body line of at least #{@min_fragment} characters is a fragment on its
  own. A shorter one, such as the last line of an Apple `.p8` key, is too
  short to redact wherever it appears, because ordinary text could hold it,
  so it is redacted together with the line before it and the line after it
  (an armour line included), joined as a log can show them: by a line break,
  by an escaped `\\n` as `inspect/1` prints one, or by nothing. Wherever the
  key itself is logged, the short line sits next to its neighbour and is
  redacted with it.
  """
  @spec fragments(term()) :: [String.t()]
  def fragments(pem) when is_binary(pem) do
    lines =
      pem
      |> String.replace("\\n", "\n")
      |> String.split(["\r\n", "\n"])
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    lines
    |> Enum.with_index()
    |> Enum.flat_map(fn {line, index} -> line_fragments(line, index, lines) end)
    |> Enum.uniq()
  end

  def fragments(_not_a_key), do: []

  # How a log can join two lines of a key: a newline or CRLF as stored, the
  # same escaped as `inspect/1` prints them, or nothing once the line breaks
  # are stripped.
  @separators ["\n", "\r\n", "\\n", "\\r\\n", ""]

  defp line_fragments("-----" <> _armour, _index, _lines), do: []

  defp line_fragments(line, _index, _lines) when byte_size(line) >= @min_fragment, do: [line]

  defp line_fragments(line, index, lines) do
    for separator <- @separators,
        fragment <-
          joined(neighbour(lines, index - 1), line, neighbour(lines, index + 1), separator),
        byte_size(fragment) >= @min_fragment,
        do: fragment
  end

  defp neighbour(_lines, index) when index < 0, do: nil
  defp neighbour(lines, index), do: Enum.at(lines, index)

  # The short line joined to the line before it and to the line after it.
  defp joined(before, line, following, separator) do
    for {first, second} <- [{before, line}, {line, following}],
        is_binary(first) and is_binary(second),
        do: first <> separator <> second
  end

  @doc """
  The `:logger` filter: returns the event with every fragment redacted when
  its level is warning or worse, and unchanged otherwise.
  """
  @spec filter(:logger.log_event(), [String.t()]) :: :logger.log_event()
  def filter(%{level: level, msg: msg, meta: meta} = event, fragments) when level in @levels do
    %{event | msg: redact_msg(msg, fragments), meta: redact(meta, fragments)}
  end

  def filter(event, _fragments), do: event

  defp redact_msg({:string, chardata}, fragments) do
    {:string, chardata |> to_binary() |> redact(fragments)}
  end

  defp redact_msg({:report, report}, fragments), do: {:report, redact(report, fragments)}

  defp redact_msg({format, args}, fragments) when is_list(args),
    do: {redact(format, fragments), redact(args, fragments)}

  defp redact_msg(other, fragments), do: redact(other, fragments)

  defp to_binary(chardata) do
    IO.chardata_to_string(chardata)
  rescue
    ArgumentError -> inspect(chardata)
  end

  @doc false
  @spec redact(term(), [String.t()]) :: term()
  def redact(binary, fragments) when is_binary(binary) do
    if String.contains?(binary, fragments),
      do: String.replace(binary, fragments, @redacted),
      else: binary
  end

  def redact(list, fragments) when is_list(list), do: redact_list(list, fragments)

  def redact(tuple, fragments) when is_tuple(tuple) do
    tuple |> Tuple.to_list() |> redact_list(fragments) |> List.to_tuple()
  end

  # :maps.map/2 keeps a struct a struct; Map.new/2 would need it enumerable.
  def redact(map, fragments) when is_map(map) do
    :maps.map(fn _key, value -> redact(value, fragments) end, map)
  end

  def redact(other, _fragments), do: other

  # Walks proper and improper lists alike. A charlist (a printable list of
  # integers, as Erlang formatting produces) is turned into a string first,
  # since a fragment inside one is invisible element by element.
  defp redact_list(list, fragments) do
    if List.ascii_printable?(list, :infinity) and list != [] do
      list |> List.to_string() |> redact(fragments) |> String.to_charlist()
    else
      walk(list, fragments)
    end
  end

  defp walk([head | tail], fragments), do: [redact(head, fragments) | walk(tail, fragments)]
  defp walk([], _fragments), do: []
  defp walk(improper_tail, fragments), do: redact(improper_tail, fragments)
end
