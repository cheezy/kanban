defmodule KanbanWeb.AgentKeyTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.AgentKey

  doctest AgentKey

  defp raw(payload), do: Base.url_encode64(payload, padding: false)

  describe "encode/1 and decode/1" do
    test "AgentKey round-trips names with spaces, parentheses and unicode" do
      for name <- [
            "Claude Opus 5.5",
            "Claude Opus 5.5 (stride:task-runner)",
            "Agente Ñandú 東京 🤖",
            "a/b?c#d&e=f%20",
            "none:7",
            "Claude: reviewer",
            ":",
            "a::b:",
            "stride:task-runner/v2",
            "../../users/settings",
            "C:\\agents\\claude",
            "e\u0301 \u202Eright to left",
            "line\nbreak\ttab",
            String.duplicate("a", 255),
            " leading and trailing ",
            String.duplicate("🤖", 255)
          ],
          owner_key <- ["none", "7", "9223372036854775807"] do
        key = AgentKey.encode({name, owner_key})

        assert key =~ ~r/\A[A-Za-z0-9_-]+\z/
        assert AgentKey.decode(key) == {:ok, {name, owner_key}}
      end
    end

    test "the same name under two owners gives two keys" do
      refute AgentKey.encode({"Claude", "7"}) == AgentKey.encode({"Claude", "8"})
    end
  end

  describe "decode/1" do
    test "AgentKey.decode returns :error for malformed, oversized and non-base64 input" do
      malformed = [
        "",
        "!!!not base64!!!",
        "a b",
        # The alphabet of plain base64.
        "Nzp+/w",
        raw("no separator"),
        raw("7:"),
        raw(":Claude"),
        raw("0:Claude"),
        raw("07:Claude"),
        raw("-7:Claude"),
        raw("abc:Claude"),
        raw("None:Claude"),
        raw("12345678901234567890:Claude"),
        raw("7\n:Claude"),
        raw("none\n:Claude"),
        raw("7:Cla" <> <<0>> <> "ude"),
        raw("7:" <> <<0xFF, 0xFE>>),
        raw("7:" <> String.duplicate("a", 256)),
        raw("7:" <> String.duplicate("a", 300)),
        raw(:erlang.term_to_binary({"Claude", "7"}))
      ]

      for input <- malformed do
        assert AgentKey.decode(input) == :error, "decoded #{inspect(input)}"
      end

      oversized = String.duplicate("A", 5_000_000)
      assert AgentKey.decode(oversized) == :error
    end

    test "refuses an oversized key before decoding it" do
      # Decoding this much text takes millions of reductions.
      oversized = raw("7:" <> String.duplicate("a", 5_000_000))
      {:reductions, before} = Process.info(self(), :reductions)
      assert AgentKey.decode(oversized) == :error
      {:reductions, later} = Process.info(self(), :reductions)

      assert later - before < 100_000
    end

    test "a name of 255 characters is the longest a key can hold, however many bytes it takes" do
      for character <- ["a", ":", "/", "é", "東", "🤖"] do
        longest = {String.duplicate(character, 255), "9223372036854775807"}
        assert longest |> AgentKey.encode() |> AgentKey.decode() == {:ok, longest}

        # No stored agent has a longer name, so its key opens nothing.
        for length <- [256, 300] do
          key = AgentKey.encode({String.duplicate(character, length), "7"})
          assert AgentKey.decode(key) == :error
        end
      end
    end

    test "a key cut short, extended or altered never raises" do
      key = AgentKey.encode({"Claude: a/b 🤖", "7"})

      cut = for size <- 0..(byte_size(key) - 1), do: binary_part(key, 0, size)

      extended =
        for suffix <- ["=", "==", "\n", " ", "/", "%00", <<0>>, <<0xFF>>], do: key <> suffix

      altered =
        for at <- 0..(byte_size(key) - 1), byte <- [?A, ?_, ?:, 0, 0xFF] do
          <<before::binary-size(^at), _byte, rest::binary>> = key
          <<before::binary, byte, rest::binary>>
        end

      for input <- cut ++ extended ++ altered do
        case AgentKey.decode(input) do
          :error ->
            :ok

          {:ok, identity} ->
            assert identity |> AgentKey.encode() |> AgentKey.decode() == {:ok, identity}
        end
      end

      for input <- extended, do: assert(AgentKey.decode(input) == :error)
    end

    test "input that is not a string is :error" do
      for input <- [nil, 7, :none, ~c"7", %{}, ["7"], {"Claude", "7"}, <<1::3>>] do
        assert AgentKey.decode(input) == :error
      end
    end
  end
end
