defmodule Kanban.AndroidReleaseScriptsTest do
  @moduledoc """
  Runs what the Android release workflow checks before it builds (W2865,
  `docs/android-release.md`): `mobile/android/scripts/release_check.sh`, which
  checks the tag and the version, `release_preflight.sh`, which names each
  secret that is not set, and the script of the workflow's own "Write the key
  files" step, with made-up values and a stand-in for `keytool`.
  `Kanban.AndroidReleaseTest` pins the workflow that calls them.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  # The names the workflow passes; the script takes any names.
  @secrets ~w(
    STRIDE_UPLOAD_KEYSTORE_BASE64
    STRIDE_UPLOAD_STORE_PASSWORD
    STRIDE_UPLOAD_KEY_ALIAS
    STRIDE_UPLOAD_KEY_PASSWORD
    STRIDE_PLAY_CREDENTIALS_JSON
    STRIDE_FIREBASE_RELEASE_PROJECT_ID
    STRIDE_FIREBASE_RELEASE_APP_ID
    STRIDE_FIREBASE_RELEASE_API_KEY
    STRIDE_FIREBASE_RELEASE_SENDER_ID
  )

  @version_message "::error::mobile/android/app/build.gradle.kts must set versionName once"

  describe "release_check.sh" do
    @describetag :tmp_dir

    for tag <- ["android-v1.2.3", "android-v1.2.3-beta.2", "android-v1.2.3-rc1", ""] do
      test "prints the version for the tag #{inspect(tag)}", %{tmp_dir: dir} do
        release_tree(dir)
        assert release_check([unquote(tag), dir]) == {"1.2.3\n", 0}
      end
    end

    for tag <- [
          "v1.2.3",
          "ios-v1.2.3",
          "android-v1.2",
          "android-v1.2.3-",
          "android-v1.2.3-a..b",
          "android-v1.2.3;echo",
          "android-v1.2.3\nandroid-v1.2.3"
        ] do
      test "refuses the tag #{inspect(tag)} without printing it", %{tmp_dir: dir} do
        release_tree(dir)

        assert {output, 64} = release_check([unquote(tag), dir])
        assert output =~ "::error::A release tag is android-v and a version"
        refute output =~ unquote(tag)
      end
    end

    test "refuses no argument and one too many", %{tmp_dir: dir} do
      assert {_, 64} = release_check([])
      assert {_, 64} = release_check(["android-v1.2.3", dir, "more"])
    end

    test "fails when the tag's version is not the app's, naming both", %{tmp_dir: dir} do
      release_tree(dir, version: ~s("1.2.4"))

      assert {output, 1} = release_check(["android-v1.2.3", dir])
      assert output =~ "::error::The tag is for version 1.2.3"
      assert output =~ "build.gradle.kts is 1.2.4"
    end

    test "fails when a label hides another version", %{tmp_dir: dir} do
      release_tree(dir)

      assert {output, 1} = release_check(["android-v1.2.4-1.2.3", dir])
      assert output =~ "::error::The tag is for version 1.2.4"
    end

    test "fails when the build file is missing", %{tmp_dir: dir} do
      assert {output, 1} = release_check(["android-v1.2.3", dir])
      assert output =~ "::error::mobile/android/app/build.gradle.kts is missing"
    end

    for version <- [~s("1.2"), ~s("1.2.3.4"), ~s("one"), "appVersion", ~s("1.2.3-beta")] do
      test "fails when versionName is #{version}", %{tmp_dir: dir} do
        release_tree(dir, version: unquote(version))

        assert {output, 1} = release_check(["android-v1.2.3", dir])
        assert output =~ @version_message
      end
    end

    # Gradle builds with a build type's version when one sets it, while the
    # tag was checked against defaultConfig's.
    for line <- [
          ~s(            versionNameSuffix = "-rc"),
          ~s(        versionName = "9.9.9"),
          ~s|    onVariants { it.outputs.first().versionName.set("9.9.9"\)}|
        ] do
      test "fails when the version is set again by #{String.trim(line)}", %{tmp_dir: dir} do
        release_tree(dir, more: unquote(line))

        assert {output, 1} = release_check(["android-v1.2.3", dir])
        assert output =~ @version_message
      end
    end

    test "reads past a comment that names versionName", %{tmp_dir: dir} do
      release_tree(dir, more: ~s(        // versionName = "9.9.9"))
      assert release_check(["android-v1.2.3", dir]) == {"1.2.3\n", 0}
    end

    test "reads the version of the real build file" do
      assert {output, 0} = release_check([""])
      assert output =~ ~r/\A\d+\.\d+\.\d+\n\z/
    end
  end

  describe "release_preflight.sh" do
    test "passes when every secret is set, and prints no name" do
      assert {output, 0} = release_preflight(@secrets, Enum.map(@secrets, &{&1, "true"}))
      assert Enum.filter(@secrets, &(output =~ &1)) == []
    end

    for secret <- @secrets do
      test "names #{secret} when it alone is missing" do
        set = @secrets |> List.delete(unquote(secret)) |> Enum.map(&{&1, "true"})

        assert release_preflight(@secrets, set) ==
                 {"::error::The secret #{unquote(secret)} is not set (docs/android-release.md).\n",
                  1}
      end
    end

    test "names all of them in a fork, where none is set" do
      assert {output, 1} = release_preflight(@secrets, Enum.map(@secrets, &{&1, "false"}))

      assert String.split(output, "\n", trim: true) ==
               Enum.map(
                 @secrets,
                 &"::error::The secret #{&1} is not set (docs/android-release.md)."
               )
    end

    # The workflow passes "true" or "false". Anything else counts as missing
    # and is never printed, so a value passed by mistake stays out of the log.
    test "counts any other value as missing, and never prints it" do
      name = "STRIDE_UPLOAD_KEY_PASSWORD"
      assert {output, 1} = release_preflight([name], [{name, "s3ntinel"}])

      assert output =~ "::error::The secret #{name} is not set"
      refute output =~ "s3ntinel"
    end

    test "refuses no names, and a name that is not a variable's" do
      assert {_, 64} = release_preflight([], [])
      assert {output, 64} = release_preflight(["STRIDE_UPLOAD_KEY_ALIAS", "x; echo"], [])
      refute output =~ "::error::"
    end
  end

  describe "the workflow's Write the key files step" do
    @describetag :tmp_dir

    test "writes both files for their owner alone and names them to the build", %{tmp_dir: dir} do
      assert write_keys(dir) == {"", 0}

      store = Path.join(dir, "play/upload.jks")
      key = Path.join(dir, "play/service-account.json")
      assert File.read!(store) == "the keystore"

      assert dir |> Path.join("github_env") |> File.read!() |> String.split("\n", trim: true) == [
               "STRIDE_UPLOAD_STORE_FILE=#{store}",
               "STRIDE_PLAY_CREDENTIALS_FILE=#{key}"
             ]

      modes = Enum.map([store, key], &Bitwise.band(File.stat!(&1).mode, 0o777))
      assert modes == [0o600, 0o600]
    end

    test "stops at a keystore that is not base64", %{tmp_dir: dir} do
      assert {output, 1} = write_keys(dir, %{"KEYSTORE_BASE64" => "s3ntinel!"})
      assert output == "::error::The upload keystore is not base64 (docs/android-release.md).\n"
    end

    test "stops at a password that does not open the keystore", %{tmp_dir: dir} do
      assert {output, 1} = write_keys(dir, %{"STORE_PASSWORD" => "s3ntinel"})

      assert output ==
               "::error::The upload keystore does not open with its password (docs/android-release.md).\n"
    end

    for credentials <- [
          "s3ntinel",
          ~s({"type": "authorized_user", "private_key": "s3ntinel"}),
          ~s({"type": "service_account"})
        ] do
      test "stops at the Google Play credentials #{credentials}", %{tmp_dir: dir} do
        assert {output, 1} = write_keys(dir, %{"PLAY_CREDENTIALS" => unquote(credentials)})

        assert output ==
                 "::error::The Google Play credentials are not a service account's JSON key (docs/android-release.md).\n"
      end
    end
  end

  # A tree with only what release_check.sh reads. `more:` adds a line to the
  # build file.
  defp release_tree(dir, opts \\ []) do
    app = Path.join(dir, "mobile/android/app")
    File.mkdir_p!(app)

    build = """
    android {
        defaultConfig {
            versionCode = 1
            versionName = #{Keyword.get(opts, :version, ~s("1.2.3"))}
        }
    #{Keyword.get(opts, :more, "")}
    }
    """

    app |> Path.join("build.gradle.kts") |> File.write!(build)
  end

  defp release_check(arguments) do
    script = Path.join(@root, "mobile/android/scripts/release_check.sh")
    System.cmd("bash", [script | arguments], stderr_to_stdout: true)
  end

  # Runs release_preflight.sh with only the given secrets in its environment.
  defp release_preflight(names, set) do
    script = Path.join(@root, "mobile/android/scripts/release_preflight.sh")
    env = @secrets |> Map.new(&{&1, nil}) |> Map.merge(Map.new(set)) |> Map.to_list()

    System.cmd("bash", [script | names], env: env, stderr_to_stdout: true)
  end

  # Runs the step as the runner does (`bash -e`), with a keytool that opens a
  # keystore when the variable it is told to read holds "right".
  defp write_keys(dir, changed \\ %{}) do
    bin = Path.join(dir, "bin")
    File.mkdir_p!(bin)

    keytool = """
    #!/bin/bash
    [ "$4" = "-storepass:env" ] && [ "${!5}" = "right" ]
    """

    bin |> Path.join("keytool") |> File.write!(keytool)
    bin |> Path.join("keytool") |> File.chmod!(0o755)

    env =
      Map.merge(
        %{
          "KEYSTORE_BASE64" => Base.encode64("the keystore"),
          "STORE_PASSWORD" => "right",
          "PLAY_CREDENTIALS" => ~s({"type": "service_account", "private_key": "made up"}),
          "RUNNER_TEMP" => dir,
          "GITHUB_ENV" => Path.join(dir, "github_env"),
          "PATH" => "#{bin}:#{System.get_env("PATH")}"
        },
        changed
      )

    System.cmd("bash", ["-e", "-c", step_script("Write the key files")],
      env: Map.to_list(env),
      stderr_to_stdout: true
    )
  end

  defp step_script(name) do
    workflow = @root |> Path.join(".github/workflows/android-release.yml") |> File.read!()

    [_, script] =
      Regex.run(~r/- name: #{name}\n.*?\n        run: \|\n(.*?)(?=\n\n|\z)/s, workflow)

    script
  end
end
