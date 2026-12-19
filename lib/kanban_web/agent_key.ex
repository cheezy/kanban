defmodule KanbanWeb.AgentKey do
  @moduledoc """
  The URL form of an agent identity `{name, owner_key}`, for the live agent
  panel's address (Live Agent View design, sections 7 and 13.3).

  An agent has no row of its own, so no id to put in a path: it is the name
  its tasks carry under the human it works for. The key is
  `"<owner_key>:<name>"` in URL-safe Base64 without padding. The owner key
  comes first and never holds a colon, so a name with colons, slashes,
  parentheses or any other text survives the round trip.

  ## The key is neither a secret nor a permission

  Anyone can decode a key, or build one for any agent they can name.
  `decode/1` says which agent a key names and nothing about who may see it:
  look the decoded identity up through the viewer's scope
  (`Kanban.Agents.LivePanel.build/3`), which answers an agent the viewer
  cannot see exactly as it answers one that does not exist.

  Decoding untrusted text never raises and creates no atom. The size is
  checked before anything is decoded.
  """

  # The longest name `Kanban.Tasks.AgentName` stores, in code points.
  @max_name_length 255

  # "none" or a positive 64-bit id, as `Kanban.Agents.owner_key_for_owner/1`
  # writes it.
  @owner_key ~r/\A(?:none|[1-9][0-9]{0,18})\z/

  # The longest owner key, the colon and the longest name at four bytes a
  # code point, then their Base64 length without padding.
  @max_payload_bytes 19 + 1 + @max_name_length * 4
  @max_key_bytes div(@max_payload_bytes * 4 + 2, 3)

  @type identity :: {name :: String.t(), owner_key :: String.t()}

  @doc """
  The URL-safe key of an agent identity.

      iex> KanbanWeb.AgentKey.encode({"Claude", "7"})
      "NzpDbGF1ZGU"
  """
  @spec encode(identity()) :: String.t()
  def encode({name, owner_key}) when is_binary(name) and is_binary(owner_key),
    do: Base.url_encode64(owner_key <> ":" <> name, padding: false)

  @doc """
  The identity a key names, or `:error` for anything `encode/1` could not
  have made from a stored agent: other types, oversized or non-Base64 text,
  invalid UTF-8, an owner key that is neither `"none"` nor a positive id, and
  a name that is empty, over 255 characters or holds a NUL byte (which
  PostgreSQL refuses).

      iex> KanbanWeb.AgentKey.decode("NzpDbGF1ZGU")
      {:ok, {"Claude", "7"}}

      iex> KanbanWeb.AgentKey.decode("not a key")
      :error
  """
  @spec decode(term()) :: {:ok, identity()} | :error
  def decode(key) when is_binary(key) and byte_size(key) <= @max_key_bytes do
    with {:ok, payload} <- Base.url_decode64(key, padding: false),
         true <- String.valid?(payload) do
      payload |> String.split(":", parts: 2) |> identity()
    else
      _invalid -> :error
    end
  end

  def decode(_key), do: :error

  defp identity([owner_key, name]) do
    if owner_key =~ @owner_key and valid_name?(name), do: {:ok, {name, owner_key}}, else: :error
  end

  defp identity(_no_separator), do: :error

  defp valid_name?(name) do
    name != "" and not String.contains?(name, <<0>>) and
      length(String.codepoints(name)) <= @max_name_length
  end
end
