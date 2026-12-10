defmodule Mix.Tasks.Mobile.StringsTest do
  # async: false — swaps the process-wide Mix shell and changes the working
  # directory.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Kanban.Mobile.AndroidStrings
  alias Kanban.Mobile.InfoPlistCatalog
  alias Kanban.Mobile.StringAccessors
  alias Kanban.Mobile.StringCatalog
  alias Kanban.Mobile.Strings

  @moduletag :tmp_dir

  @task Mix.Tasks.Mobile.Strings
  @gettext Path.expand("../../../../priv/gettext", __DIR__)

  setup do
    previous_shell = Mix.shell()
    Mix.shell(Mix.Shell.IO)
    on_exit(fn -> Mix.shell(previous_shell) end)
    :ok
  end

  defp copy_domain!(gettext_dir) do
    File.mkdir_p!(gettext_dir)
    @gettext |> Path.join("mobile.pot") |> File.cp!(Path.join(gettext_dir, "mobile.pot"))

    for locale <- Strings.locales() do
      folder = Path.join([gettext_dir, locale, "LC_MESSAGES"])
      folder |> File.mkdir_p!()

      [@gettext, locale, "LC_MESSAGES", "mobile.po"]
      |> Path.join()
      |> File.cp!(Path.join(folder, "mobile.po"))
    end
  end

  defp read_all(dir) do
    dir |> File.ls!() |> Enum.sort() |> Enum.map(&(dir |> Path.join(&1) |> File.read!()))
  end

  # Call run([]) only inside the tmp dir, and generate/1 only with every path:
  # otherwise they write the repository's own files.
  test "generate/1 writes one JSON per locale, the catalogs and the accessors, creating their folders",
       %{tmp_dir: dir} do
    source = Path.join(dir, "gettext")
    output = Path.join([dir, "nested", "strings"])
    catalog = Path.join([dir, "resources", "Localizable.xcstrings"])
    accessors = Path.join([dir, "design", "L10n.swift"])
    info_plist = Path.join([dir, "plist", "InfoPlist.xcstrings"])
    android = Path.join([dir, "android", "res"])
    locale_config = Path.join([dir, "android", "app", "xml", "locales_config.xml"])

    opts = [
      source: source,
      output: output,
      catalog: catalog,
      accessors: accessors,
      info_plist: info_plist,
      android: android,
      android_locale_config: locale_config
    ]

    copy_domain!(source)

    printed = capture_io(fn -> assert @task.generate(opts) == :ok end)
    rendered = Strings.render!(source)
    android_rendered = source |> Strings.build!() |> AndroidStrings.render()

    paths =
      Map.new(
        Strings.locales(),
        &{&1, Path.join([android, AndroidStrings.values_dir(&1), "strings.xml"])}
      )

    assert Enum.reject(paths, fn {_locale, path} -> printed =~ "Wrote #{path}" end) == []
    assert Map.new(paths, fn {locale, path} -> {locale, File.read!(path)} end) == android_rendered

    assert android |> File.ls!() |> Enum.sort() ==
             ~w(values values-b+zh+Hans values-de values-es values-fr values-ja values-pt)

    assert printed =~ "Wrote #{locale_config}"
    assert File.read!(locale_config) == AndroidStrings.render_locale_config(Strings.locales())

    assert printed =~ "Wrote #{catalog}"
    assert File.read!(catalog) == source |> Strings.build!() |> StringCatalog.render()
    assert printed =~ "Wrote #{accessors}"
    assert File.read!(accessors) == source |> Strings.build!() |> StringAccessors.render()
    assert printed =~ "Wrote #{info_plist}"
    assert File.read!(info_plist) == source |> Strings.build!() |> InfoPlistCatalog.render()

    json_paths = Map.new(Strings.locales(), &{&1, Path.join(output, &1 <> ".json")})

    assert Enum.reject(json_paths, fn {_locale, path} -> printed =~ "Wrote #{path}" end) == []
    assert Map.new(json_paths, fn {locale, path} -> {locale, File.read!(path)} end) == rendered

    first = [
      File.read!(catalog),
      File.read!(accessors),
      File.read!(info_plist) | read_all(output)
    ]

    capture_io(fn -> @task.generate(opts) end)

    second = [
      File.read!(catalog),
      File.read!(accessors),
      File.read!(info_plist) | read_all(output)
    ]

    assert second == first
  end

  test "run/1 with no arguments writes the default paths relative to the working directory",
       %{tmp_dir: dir} do
    dir |> Path.join(Strings.source_path()) |> copy_domain!()

    File.cd!(dir, fn -> capture_io(fn -> assert @task.run([]) == :ok end) end)

    rendered = dir |> Path.join(Strings.source_path()) |> Strings.render!()

    written_json =
      Map.new(Strings.locales(), &{&1, dir |> Path.join(Strings.output_path(&1)) |> File.read!()})

    assert written_json == rendered

    assert dir |> Path.join(StringCatalog.output_path()) |> File.read!() ==
             dir
             |> Path.join(Strings.source_path())
             |> Strings.build!()
             |> StringCatalog.render()

    assert dir |> Path.join(StringAccessors.output_path()) |> File.read!() ==
             dir
             |> Path.join(Strings.source_path())
             |> Strings.build!()
             |> StringAccessors.render()

    assert dir |> Path.join(InfoPlistCatalog.output_path()) |> File.read!() ==
             dir
             |> Path.join(Strings.source_path())
             |> Strings.build!()
             |> InfoPlistCatalog.render()

    android =
      dir |> Path.join(Strings.source_path()) |> Strings.build!() |> AndroidStrings.render()

    written =
      Map.new(
        Strings.locales(),
        &{&1, dir |> Path.join(AndroidStrings.output_path(&1)) |> File.read!()}
      )

    assert written == android

    assert dir |> Path.join(AndroidStrings.locale_config_path()) |> File.read!() ==
             AndroidStrings.render_locale_config(Strings.locales())
  end

  test "a broken domain writes nothing", %{tmp_dir: dir} do
    source = Path.join(dir, "gettext")
    output = Path.join(dir, "strings")
    catalog = Path.join(dir, "Localizable.xcstrings")
    accessors = Path.join(dir, "L10n.swift")
    info_plist = Path.join(dir, "InfoPlist.xcstrings")
    android = Path.join(dir, "res")
    locale_config = Path.join(dir, "locales_config.xml")
    copy_domain!(source)
    [source, "zh", "LC_MESSAGES", "mobile.po"] |> Path.join() |> File.rm!()

    assert_raise ArgumentError, ~r/zh/, fn ->
      @task.generate(
        source: source,
        output: output,
        catalog: catalog,
        accessors: accessors,
        info_plist: info_plist,
        android: android,
        android_locale_config: locale_config
      )
    end

    refute File.exists?(android)
    refute File.exists?(locale_config)

    refute File.exists?(output)
    refute File.exists?(catalog)
    refute File.exists?(accessors)
    refute File.exists?(info_plist)
  end

  test "the task takes no arguments" do
    assert_raise Mix.Error, ~r/takes no arguments, got: --force/, fn -> @task.run(["--force"]) end
  end
end
