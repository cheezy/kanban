defmodule KanbanWeb.MetaPixelRuntimeConfigTest do
  # The Meta Pixel block of config/runtime.exs (W3020) is cut out of the file,
  # written to a temporary config file and read with Config.Reader, so each
  # test sees the block exactly as it is deployed. It sets an environment
  # variable, so the module is not async; the variable is restored afterwards.
  use ExUnit.Case, async: false

  @runtime Path.expand("../../config/runtime.exs", __DIR__)
  @start "# Meta Pixel conversion (W3020)"
  @finish "# End of the Meta Pixel block"

  @name "META_PIXEL_ID"
  @pixel_id "1234567890123456"

  setup do
    saved = System.get_env(@name)
    System.delete_env(@name)

    on_exit(fn ->
      case saved do
        nil -> System.delete_env(@name)
        value -> System.put_env(@name, value)
      end
    end)

    path =
      Path.join(System.tmp_dir!(), "meta_pixel_runtime_#{System.unique_integer([:positive])}.exs")

    File.write!(path, block_script())
    on_exit(fn -> File.rm(path) end)

    %{path: path}
  end

  defp block_script do
    source = File.read!(@runtime)
    [_before, rest] = String.split(source, @start, parts: 2)
    [block, _after] = String.split(rest, @finish, parts: 2)

    """
    import Config

    #{@start}#{block}
    """
  end

  defp read(path), do: path |> Config.Reader.read!(env: :prod) |> Keyword.get(:kanban, [])

  test "the block's start and end markers each appear exactly once in runtime.exs" do
    source = File.read!(@runtime)

    assert source |> String.split(@start) |> length() == 2
    assert source |> String.split(@finish) |> length() == 2
  end

  test "with META_PIXEL_ID unset the Meta Pixel is off", %{path: path} do
    refute path |> read() |> Keyword.has_key?(:meta_pixel)
  end

  test "a blank META_PIXEL_ID counts as unset", %{path: path} do
    for blank <- ["", "   ", "\t\n"] do
      System.put_env(@name, blank)
      refute path |> read() |> Keyword.has_key?(:meta_pixel)
    end
  end

  test "a valid META_PIXEL_ID configures the pixel, trimmed", %{path: path} do
    System.put_env(@name, "  #{@pixel_id}\n")

    assert read(path)[:meta_pixel] == [pixel_id: @pixel_id]
  end

  test "META_PIXEL_ID accepts exactly 10 and exactly 20 digits", %{path: path} do
    for value <- [String.duplicate("1", 10), String.duplicate("9", 20)] do
      System.put_env(@name, value)
      assert read(path)[:meta_pixel] == [pixel_id: value]
    end
  end

  test "runtime config raises naming META_PIXEL_ID without its value", %{path: path} do
    for value <- [
          String.duplicate("1", 9),
          String.duplicate("1", 21),
          "AW-1234567890",
          "12345 67890",
          ~s("1234567890"),
          ~s(1234567890"><script>),
          "1234567890'",
          "12345abcde",
          "１２３４５６７８９０"
        ] do
      System.put_env(@name, value)

      error = assert_raise RuntimeError, fn -> read(path) end
      assert error.message =~ "META_PIXEL_ID must be 10 to 20 digits"
      assert error.message =~ "Its value is not shown here."
      refute error.message =~ value
    end
  end
end
