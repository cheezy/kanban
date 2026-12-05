defmodule Kanban.IosReleaseFastfileTest do
  @moduledoc """
  Reads the Fastfile and the Gemfile of the iOS release (W2822,
  `docs/ios-release.md`): the lanes `.github/workflows/ios-release.yml` runs
  and the one gem they come from. No Mac here runs fastlane, so these tests
  read the Ruby as text. `Kanban.IosReleaseTest` pins the workflow and the
  digest of the Fastfile's code.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)
  @fastfile "mobile/ios/fastlane/Fastfile"

  # The targets project.yml signs, which the Fastfile reads from it.
  @signed_targets %{
    "Stride" => "$(STRIDE_BUNDLE_ID)",
    "StrideWidgets" => "$(STRIDE_BUNDLE_ID).widgets",
    "StrideNotificationService" => "$(STRIDE_BUNDLE_ID).notification-service"
  }

  describe "the Fastfile" do
    test "holds no secret, no bundle id and no team, and takes none as a value" do
      fastfile = @fastfile |> read!() |> code()

      for word <- ~w(
            app_store_connect_api_key key_content api_key: git_url: git_basic_authorization:
            password: com.stridelikeaboss DEVELOPMENT_TEAM puts
          ) do
        refute fastfile =~ word, "#{@fastfile} names #{word}"
      end

      refute fastfile =~ "-----BEGIN"
      refute fastfile =~ ~r/"[A-Z0-9]{10}"/

      # It reads three things from the environment: the team match set there,
      # and the match repository's address and authorization, which it only
      # checks the shape of.
      assert Regex.scan(~r/ENV\S*/, fastfile) == [
               [~s(ENV.fetch\("sigh_\#{bundle_id}_appstore_team-id"\),)],
               [~s(ENV["MATCH_GIT_URL"].to_s.match?\(MATCH_ADDRESS\))],
               [~s(ENV["MATCH_GIT_BASIC_AUTHORIZATION"].to_s.match?\(MATCH_AUTHORIZATION\))]
             ]
    end

    test "refuses to run verbose, which prints what match reads the signing with" do
      assert before_all() =~ ~r/if FastlaneCore::Globals\.verbose\?\n\s+UI\.user_error!\(/
    end

    # match prints the repository's address in its summary, and git names it
    # when a clone fails, so the address may hold nothing that reads the
    # repository. GitHub's masking of the secret is then not the only guard.
    test "refuses a match address that holds a user name, a token or a query, and prints none of it" do
      assert before_all() =~
               ~r/unless ENV\["MATCH_GIT_URL"\]\.to_s\.match\?\(MATCH_ADDRESS\)\n\s+UI\.user_error!\("[^"#]+"\)\n\s+end/

      for address <- [
            "https://github.com/acme/certificates.git",
            "https://git.example.test:8443/acme/certificates"
          ] do
        assert address =~ match_address(), "refused #{address}"
      end

      for address <- [
            "https://someone:word@github.com/acme/certificates.git",
            "https://word@github.com/acme/certificates.git",
            "https://github.com/acme/certificates.git?word=1",
            "https://github.com?word=1/acme/certificates.git",
            "https://github.com/acme/certificates.git#word",
            "https://github.com#word/acme/certificates.git",
            "https://github.com/acme/word@certificates.git",
            "http://github.com/acme/certificates.git",
            "ssh://git@github.com/acme/certificates.git",
            "git@github.com:acme/certificates.git",
            "https://github.com/",
            "https://github.com/acme/certificates.git\nhttps://word@github.com/a",
            "https://github.com/acme/certificates.git ",
            ""
          ] do
        refute address =~ match_address(), "took #{inspect(address)}"
      end
    end

    # git sends the authorization as a header. One that ends in a line break,
    # as `base64 | pbcopy` leaves it, ends the headers early: the clone
    # passed and every push was refused with HTTP 400, which match only
    # printed (the run of 2026-12-05).
    test "refuses an authorization that is not one line of base64, and prints none of it" do
      assert before_all() =~
               ~r/unless ENV\["MATCH_GIT_BASIC_AUTHORIZATION"\]\.to_s\.match\?\(MATCH_AUTHORIZATION\)\n\s+UI\.user_error!\("[^"#]+"\)\n\s+end/

      for value <- ["dXNlcjp0b2tlbg==", "dXNlcjp0b2tlbjE=", "dXNlcjp0b2tlbjEy", "a+b/c9Z="] do
        assert value =~ match_authorization(), "refused #{value}"
      end

      for value <- [
            "dXNlcjp0b2tlbg==\n",
            "dXNlcjp0b2tlbg==\r\n",
            "dXNlcjp0b2tlbg== ",
            " dXNlcjp0b2tlbg==",
            "dXNlcjp0\nb2tlbg==",
            "dXNlcjp0b2tlbg===",
            "user:token",
            "Basic dXNlcjp0b2tlbg==",
            ""
          ] do
        refute value =~ match_authorization(), "took #{inspect(value)}"
      end
    end

    test "reads the version and every signed target's bundle id from project.yml" do
      fastfile = @fastfile |> read!() |> code()

      assert fastfile =~ ~s|YAML.safe_load(File.read(File.join("..", "project.yml")))|
      assert fastfile =~ "SIGNED_TARGET_TYPES = %w[application app-extension].freeze"
      assert fastfile =~ ~s|.sub("$(STRIDE_BUNDLE_ID)", app)|
      assert fastfile =~ ~s|version: base.fetch("MARKETING_VERSION")|

      signed =
        ~r/^  (\w+):\n    type: (?:application|app-extension)\n(?s:.*?)^        PRODUCT_BUNDLE_IDENTIFIER: (\S+)$/m
        |> Regex.scan(read!("mobile/ios/project.yml"), capture: :all_but_first)
        |> Map.new(fn [target, bundle_id] -> {target, bundle_id} end)

      assert signed == @signed_targets
    end

    test "the beta lane asks for the build number, signs, builds Release and uploads, in order" do
      beta = @fastfile |> read!() |> code() |> lane("beta")

      calls = [
        "release_settings",
        "next_build_number(release)",
        "setup_ci",
        "sync_code_signing(match_options(release).merge(readonly: true))",
        "sign_with_match_profiles(release)",
        "build_app(",
        "upload_to_testflight("
      ]

      places = Enum.map(calls, &(beta |> :binary.match(&1) |> elem(0)))
      assert places == Enum.sort(places)

      assert beta =~ ~s(configuration: "Release",\n)
      assert beta =~ ~s(export_method: "app-store",\n)
      assert beta =~ "disable_package_automatic_updates: true,\n"

      assert beta =~
               ~S(xcargs: "-skipPackagePluginValidation CURRENT_PROJECT_VERSION=#{build_number}")

      refute beta =~ "readonly: false"
    end

    test "only the signing lane writes the certificate and the profiles, and it uploads nothing" do
      fastfile = @fastfile |> read!() |> code()
      signing = lane(fastfile, "signing")

      assert signing =~
               "merge(readonly: false, renew_expired_certs: true))\n    check_match_stored(release)\n"

      refute signing =~ "build_app"
      refute signing =~ "upload_to_testflight"
      assert fastfile |> String.split("readonly: false") |> length() == 2
      assert ~r/^  lane :(\w+) do$/m |> Regex.scan(fastfile) |> length() == 2
    end

    # match prints that its push failed and goes on, so the signing lane
    # passed on 2026-12-05 with nothing stored. Reading the files back from a
    # new clone, as the beta lane does, is what proves they are there.
    test "the signing lane stops unless match can read back what it stored" do
      fastfile = @fastfile |> read!() |> code()

      assert [_, body] = Regex.run(~r/^def check_match_stored\(release\)\n(.*?)^end$/ms, fastfile)

      assert body ==
               """
                 sync_code_signing(match_options(release).merge(readonly: true))
               rescue FastlaneCore::Interface::FastlaneError => e
                 UI.user_error!("match did not store the certificate and the profiles in its repository (\#{e.message})")
               """
    end

    test "keeps the build number to the nine digits the server reads" do
      fastfile = @fastfile |> read!() |> code()

      assert fastfile =~ ~S(unless latest.to_s =~ /\A\d{1,9}\z/ && latest.to_i < 999_999_999)
      assert fastfile =~ "initial_build_number: 0\n"
      assert read!("lib/kanban/devices/app_policy.ex") =~ ~S[(?: \(\d{1,9}\))?]
    end
  end

  describe "the Gemfile" do
    test "pins fastlane to one version, as the lock file does once it exists" do
      gemfile = "mobile/ios/Gemfile" |> read!() |> code()

      assert [_, version] = Regex.run(~r/^gem "fastlane", "(\d+\.\d+\.\d+)"$/m, gemfile)
      assert ~r/^gem /m |> Regex.scan(gemfile) |> length() == 1
      assert gemfile =~ ~s(source "https://rubygems.org"\n)

      lock = Path.join(@root, "mobile/ios/Gemfile.lock")

      if File.exists?(lock) do
        assert File.read!(lock) =~ "\n    fastlane (#{version})\n"
      end
    end
  end

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  # A file with its comment lines left out: a word in a comment does nothing.
  defp code(text) do
    text
    |> String.split("\n")
    |> Enum.reject(&(&1 |> String.trim_leading() |> String.starts_with?("#")))
    |> Enum.join("\n")
  end

  defp lane(fastfile, name) do
    [_, body] = Regex.run(~r/^  lane :#{name} do\n(.*?)^  end$/ms, fastfile)
    body
  end

  # What the Fastfile runs before either lane.
  defp before_all do
    fastfile = @fastfile |> read!() |> code()
    [_, body] = Regex.run(~r/^  before_all do\n(.*?)^  end$/ms, fastfile)
    body
  end

  # The Fastfile's pattern for the match repository's address. Its Ruby
  # source is a pattern here too, so the test reads the one the lanes use.
  defp match_address do
    [_, source] = Regex.run(~r/^MATCH_ADDRESS = %r\{(.+)\}\.freeze$/m, read!(@fastfile))
    Regex.compile!(source)
  end

  # The Fastfile's pattern for the match repository's authorization, read
  # the same way.
  defp match_authorization do
    [_, source] = Regex.run(~r/^MATCH_AUTHORIZATION = %r\{(.+)\}\.freeze$/m, read!(@fastfile))
    Regex.compile!(source)
  end
end
