defmodule KanbanWeb.GoogleAdsRuntimeConfigTest do
  # The Google Ads block of config/runtime.exs (W2944) is cut out of the file,
  # written to a temporary config file and read with Config.Reader, so each
  # test sees the block exactly as it is deployed. It sets environment
  # variables, so the module is not async; every variable it sets is restored
  # afterwards.
  use ExUnit.Case, async: false

  @runtime Path.expand("../../config/runtime.exs", __DIR__)
  @start "# Google Ads conversion (W2944)"
  @finish "# End of the Google Ads block"

  @names ~w(GOOGLE_ADS_TAG_ID GOOGLE_ADS_SIGNUP_CONVERSION_LABEL)

  @tag_id "AW-123456789"
  @label "AbC-12_xyz"
  @valid %{
    "GOOGLE_ADS_TAG_ID" => @tag_id,
    "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL" => @label
  }

  setup do
    saved = Map.new(@names, &{&1, System.get_env(&1)})
    Enum.each(@names, &System.delete_env/1)

    on_exit(fn ->
      Enum.each(saved, fn
        {name, nil} -> System.delete_env(name)
        {name, value} -> System.put_env(name, value)
      end)
    end)

    path =
      Path.join(System.tmp_dir!(), "google_ads_runtime_#{System.unique_integer([:positive])}.exs")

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

  defp put(vars), do: Enum.each(vars, fn {name, value} -> System.put_env(name, value) end)

  test "the block's start marker appears exactly once in runtime.exs" do
    assert @runtime |> File.read!() |> String.split(@start) |> length() == 2
  end

  test "with no variables set Google Ads is off", %{path: path} do
    refute path |> read() |> Keyword.has_key?(:google_ads)
  end

  test "blank variables count as unset", %{path: path} do
    put(Map.new(@names, &{&1, "  "}))

    refute path |> read() |> Keyword.has_key?(:google_ads)
  end

  test "both variables configure Google Ads, trimmed", %{path: path} do
    put(%{
      "GOOGLE_ADS_TAG_ID" => "  #{@tag_id} ",
      "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL" => "\t#{@label}\n"
    })

    assert read(path)[:google_ads] == [tag_id: @tag_id, signup_conversion_label: @label]
  end

  test "only one variable set stops the boot naming the missing one, without printing values",
       %{path: path} do
    for {set, missing} <- [
          {"GOOGLE_ADS_TAG_ID", "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL"},
          {"GOOGLE_ADS_SIGNUP_CONVERSION_LABEL", "GOOGLE_ADS_TAG_ID"}
        ] do
      Enum.each(@names, &System.delete_env/1)
      put(Map.take(@valid, [set]))

      error = assert_raise RuntimeError, fn -> read(path) end
      assert error.message =~ "#{missing} not set"
      refute error.message =~ "#{set} not set"
      refute error.message =~ @tag_id
      refute error.message =~ @label
    end
  end

  test "a blank value next to a set one counts as missing", %{path: path} do
    put(%{@valid | "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL" => "   "})

    error = assert_raise RuntimeError, fn -> read(path) end
    assert error.message =~ "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL not set"
  end

  test "a malformed tag id stops the boot without printing it", %{path: path} do
    for value <- [
          "GTM-ABC1234",
          "AW-12345",
          "AW-1234567890123",
          "aw-123456789",
          "AW-123456789\"><script>",
          "AW-123456789 x"
        ] do
      put(Map.put(@valid, "GOOGLE_ADS_TAG_ID", value))

      error = assert_raise RuntimeError, fn -> read(path) end
      assert error.message =~ "GOOGLE_ADS_TAG_ID must be AW- followed by 6 to 12 digits"
      refute error.message =~ value
    end
  end

  test "a malformed conversion label stops the boot without printing it", %{path: path} do
    for value <- ["abc\"def", "abc def", "abc<def", "abc;def", String.duplicate("a", 65)] do
      put(Map.put(@valid, "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL", value))

      error = assert_raise RuntimeError, fn -> read(path) end
      assert error.message =~ "GOOGLE_ADS_SIGNUP_CONVERSION_LABEL must be 1 to 64"
      refute error.message =~ value
    end
  end
end
