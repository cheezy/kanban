defmodule Kanban.IosReleaseScriptsTest do
  @moduledoc """
  Runs the two scripts the iOS release workflow starts with (W2822,
  `docs/ios-release.md`): `mobile/ios/scripts/release_check.sh`, which checks
  the tag, the version and the lock file, and `release_preflight.sh`, which
  names each secret that is not set. Neither is given a secret:
  `Kanban.IosReleaseTest` pins the workflow that calls them.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  # The names the workflow passes; the script takes any names.
  @secrets ~w(
    APP_STORE_CONNECT_KEY_ID
    APP_STORE_CONNECT_ISSUER_ID
    APP_STORE_CONNECT_KEY_BASE64
    MATCH_GIT_URL
    MATCH_PASSWORD
    MATCH_GIT_BASIC_AUTHORIZATION
  )

  @version_message "::error::mobile/ios/project.yml must set MARKETING_VERSION once"

  describe "release_check.sh" do
    @describetag :tmp_dir

    test "prints the version of a tag that names it", %{tmp_dir: dir} do
      release_tree(dir)

      for tag <- ["ios-v1.2.3", "ios-v1.2.3-beta.2", "ios-v1.2.3-rc1", ""] do
        assert {"1.2.3\n", 0} = release_check([tag, dir])
      end
    end

    test "refuses a tag that is not ios-v and a version, without printing it", %{tmp_dir: dir} do
      release_tree(dir)

      for tag <- ["v1.2.3", "ios-v1.2", "ios-v1.2.3-", "ios-v1.2.3-a..b", "ios-v1.2.3;echo", "x"] do
        assert {output, 64} = release_check([tag, dir])
        assert output =~ "::error::A release tag is ios-v and a version"
        refute output =~ tag
      end

      assert {_, 64} = release_check([])
      assert {_, 64} = release_check(["ios-v1.2.3", dir, "more"])
    end

    test "fails when the tag's version is not the project's, naming both", %{tmp_dir: dir} do
      release_tree(dir, version: "1.2.4")

      assert {output, 1} = release_check(["ios-v1.2.3", dir])
      assert output =~ "::error::The tag is for version 1.2.3"
      assert output =~ "mobile/ios/project.yml is 1.2.4"
    end

    test "fails without a Gemfile.lock that names fastlane, for a tag and a manual run",
         %{tmp_dir: dir} do
      for lock <- [false, "", "GEM\n  specs:\n    fastlane-sirp (1.0.0)\n"],
          tag <- ["ios-v1.2.3", ""] do
        release_tree(dir, lock: lock)

        assert {output, 1} = release_check([tag, dir])
        assert output =~ "::error::mobile/ios/Gemfile.lock is missing or names no fastlane"
      end
    end

    test "fails when project.yml has no version it can read", %{tmp_dir: dir} do
      for version <- ["1.2", "1.2.3.4", "one"] do
        release_tree(dir, version: version)

        assert {output, 1} = release_check(["ios-v1.2.3", dir])
        assert output =~ @version_message
      end

      dir |> Path.join("mobile/ios/project.yml") |> File.rm!()
      assert {output, 1} = release_check(["ios-v1.2.3", dir])
      assert output =~ "::error::mobile/ios/project.yml is missing"
    end

    # Xcode builds with a target's or a configuration's version when one sets
    # it, while the tag was checked against the base one.
    test "fails when project.yml sets the version a second time, however it is spelled",
         %{tmp_dir: dir} do
      for again <- [
            "        MARKETING_VERSION: 9.9.9",
            ~s(        "MARKETING_VERSION": "9.9.9"),
            ~s(        'MARKETING_VERSION' : "9.9.9"),
            ~s(        MARKETING_VERSION : "1.2.3"),
            ~s(    configs: {Release: {MARKETING_VERSION: "9.9.9"}})
          ] do
        release_tree(dir, more: again)

        assert {output, 1} = release_check(["ios-v1.2.3", dir])
        assert output =~ @version_message, "passed with #{String.trim(again)}"
      end
    end

    test "fails when the version is set only outside the top-level settings' base",
         %{tmp_dir: dir} do
      for project <- [
            ~s(targets:\n  Stride:\n    settings:\n      base:\n        MARKETING_VERSION: "1.2.3"\n),
            ~s(targets:\n  base:\n    MARKETING_VERSION: "1.2.3"\n),
            ~s(settings:\n  base:\n    OTHER: "1"\n  configs:\n    MARKETING_VERSION: "1.2.3"\n),
            ~s(settings:\n  base:\n    OTHER: "1"\noptions:\n  base:\n    MARKETING_VERSION: "1.2.3"\n),
            ~s(settings:\n  base:\n    OTHER: "1"\nsettings:\n    MARKETING_VERSION: "1.2.3"\n)
          ] do
        release_tree(dir, project: project)

        assert {output, 1} = release_check(["ios-v1.2.3", dir])
        assert output =~ @version_message, "passed with #{inspect(project)}"
      end
    end

    test "warns that the app has no icon, however that is written, and goes on",
         %{tmp_dir: dir} do
      for icon <- [~s(""), "''", "", "~", "null", ~s("" # none yet)] do
        release_tree(dir, icon: icon)

        assert {output, 0} = release_check(["ios-v1.2.3", dir])
        assert output =~ "::warning::The app has no icon", "no warning for #{inspect(icon)}"
        assert output |> String.split("\n", trim: true) |> List.last() == "1.2.3"
      end

      for icon <- ["AppIcon", "AppIcon # the icon"] do
        release_tree(dir, icon: icon)
        assert {"1.2.3\n", 0} = release_check(["ios-v1.2.3", dir])
      end
    end

    test "reads the version of the real project.yml", %{tmp_dir: dir} do
      release_tree(dir)
      project = "mobile/ios/project.yml"
      @root |> Path.join(project) |> File.cp!(Path.join(dir, project))

      assert {output, 0} = release_check(["", dir])
      assert output |> String.split("\n", trim: true) |> List.last() =~ ~r/\A\d+\.\d+\.\d+\z/
    end
  end

  describe "release_preflight.sh" do
    test "passes when every secret is set, and prints no name" do
      assert {output, 0} = release_preflight(@secrets, Enum.map(@secrets, &{&1, "true"}))

      for secret <- @secrets, do: refute(output =~ secret)
    end

    for secret <- @secrets do
      test "names #{secret} when it alone is missing" do
        set = @secrets |> List.delete(unquote(secret)) |> Enum.map(&{&1, "true"})

        assert {output, 1} = release_preflight(@secrets, set)

        assert output ==
                 "::error::The secret #{unquote(secret)} is not set (docs/ios-release.md).\n"
      end
    end

    test "names all of them in a fork, where none is set" do
      assert {output, 1} = release_preflight(@secrets, Enum.map(@secrets, &{&1, "false"}))

      for secret <- @secrets do
        assert output =~ "::error::The secret #{secret} is not set"
      end

      assert output |> String.split("\n", trim: true) |> length() == length(@secrets)
    end

    # The workflow passes "true" or "false". Anything else counts as missing
    # and is never printed, so a value passed by mistake stays out of the log.
    test "counts any other value as missing, and never prints it" do
      assert {output, 1} = release_preflight(["MATCH_PASSWORD"], [{"MATCH_PASSWORD", "s3ntinel"}])

      assert output =~ "::error::The secret MATCH_PASSWORD is not set"
      refute output =~ "s3ntinel"
    end

    test "refuses no names, and a name that is not a variable's" do
      assert {_, 64} = release_preflight([], [])
      assert {output, 64} = release_preflight(["MATCH_PASSWORD", "x; echo"], [])
      refute output =~ "::error::"
    end
  end

  # A tree with only what release_check.sh reads. `more:` adds a line to the
  # target's settings, and `project:` replaces the whole project.yml.
  defp release_tree(dir, opts \\ []) do
    ios = Path.join(dir, "mobile/ios")
    File.mkdir_p!(ios)

    project = """
    settings:
      base:
        MARKETING_VERSION: "#{Keyword.get(opts, :version, "1.2.3")}"
    targets:
      Stride:
        settings:
          base:
            ASSETCATALOG_COMPILER_APPICON_NAME: #{Keyword.get(opts, :icon, "AppIcon")}
    #{Keyword.get(opts, :more, "")}
    """

    ios |> Path.join("project.yml") |> File.write!(Keyword.get(opts, :project, project))

    lock = Path.join(ios, "Gemfile.lock")

    case Keyword.get(opts, :lock, "GEM\n  specs:\n    fastlane (2.242.0)\n") do
      false -> File.rm(lock)
      text -> File.write!(lock, text)
    end
  end

  defp release_check(arguments) do
    script = Path.join(@root, "mobile/ios/scripts/release_check.sh")
    System.cmd("bash", [script | arguments], stderr_to_stdout: true)
  end

  # Runs release_preflight.sh with only the given secrets in its environment.
  defp release_preflight(names, set) do
    script = Path.join(@root, "mobile/ios/scripts/release_preflight.sh")
    env = @secrets |> Map.new(&{&1, nil}) |> Map.merge(Map.new(set)) |> Map.to_list()

    System.cmd("bash", [script | names], env: env, stderr_to_stdout: true)
  end
end
