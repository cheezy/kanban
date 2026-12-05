defmodule Kanban.IosPrivacyManifestsTest do
  @moduledoc """
  Holds the three privacy manifests of the iOS app (W2822,
  `docs/ios-release.md`) to the required-reason APIs the app's own Swift
  names. App Store Connect refuses a build that calls one its manifest does
  not declare.

  The lists are Apple's as they stood in December 2026. They read the app's
  Swift by name: not the Swift packages it links, and not the Release build
  that App Store Connect inspects. `ReleaseConfigTests` reads the manifests
  the build carries.
  """
  use ExUnit.Case, async: true

  @root Path.expand("../..", __DIR__)

  # Apple's required-reason API categories, each with the names that reach it.
  @required_reason_apis %{
    "NSPrivacyAccessedAPICategoryUserDefaults" =>
      ~r/\b(UserDefaults|NSUserDefaults|AppStorage|CFPreferences\w*)\b/,
    "NSPrivacyAccessedAPICategorySystemBootTime" => ~r/\bsystemUptime\b|\bmach_absolute_time\b/,
    "NSPrivacyAccessedAPICategoryFileTimestamp" =>
      ~r/\b(creationDate|modificationDate|fileModificationDate|contentModificationDate\w*|creationDateKey|f?getattrlist|getattrlistat|getattrlistbulk|fstat|fstatat|lstat)\b|\bstat\(/,
    "NSPrivacyAccessedAPICategoryDiskSpace" =>
      ~r/\b(volumeAvailableCapacity\w*|volumeTotalCapacity\w*|systemFreeSize|systemSize|f?statfs|f?statvfs|f?getattrlist|getattrlistat)\b/,
    "NSPrivacyAccessedAPICategoryActiveKeyboards" => ~r/\bactiveInputModes\b/
  }

  # Defaults another app or extension reads too, which need a second reason.
  @shared_defaults ~r/suiteName|addSuite\(named:|\bCFPreferences/

  @swift_sources ~w(Stride StrideKit/Sources StrideWidgets StrideNotificationService)

  describe "privacy manifests" do
    # App Store Connect refuses a build that calls a required-reason API its
    # manifest does not declare. Each extension links StrideKit, so each
    # declares what the app declares.
    test "declare exactly the required-reason APIs the app's Swift names" do
      swift = swift_sources()

      used =
        for {category, names} <- @required_reason_apis, swift =~ names, do: category

      for target <- ~w(Stride StrideWidgets StrideNotificationService) do
        manifest = read!("mobile/ios/#{target}/PrivacyInfo.xcprivacy")

        declared =
          ~r/<string>(NSPrivacyAccessedAPICategory\w+)<\/string>/
          |> Regex.scan(manifest, capture: :all_but_first)
          |> List.flatten()

        assert Enum.sort(declared) == Enum.sort(used), "#{target}'s manifest and the Swift differ"
      end
    end

    # The Swift names none of these today, so only a sample can show that a
    # list would catch one.
    test "the name lists catch each spelling that reaches a required-reason API" do
      samples = %{
        "NSPrivacyAccessedAPICategoryUserDefaults" =>
          ~w[UserDefaults.standard NSUserDefaults() @AppStorage("x") AppStorage(wrappedValue: CFPreferencesCopyAppValue(],
        "NSPrivacyAccessedAPICategoryFileTimestamp" =>
          ~w[stat(path fstat(fd lstat(path fstatat(fd getattrlist(path fgetattrlist(fd getattrlistat(fd getattrlistbulk(fd .contentModificationDateKey],
        "NSPrivacyAccessedAPICategoryDiskSpace" =>
          ~w[statfs(path fstatfs(fd statvfs(path fstatvfs(fd getattrlist(path .volumeAvailableCapacityForImportantUsageKey],
        "NSPrivacyAccessedAPICategorySystemBootTime" => ~w[ProcessInfo.processInfo.systemUptime],
        "NSPrivacyAccessedAPICategoryActiveKeyboards" => ~w[UITextInputMode.activeInputModes]
      }

      assert samples |> Map.keys() |> Enum.sort() ==
               @required_reason_apis |> Map.keys() |> Enum.sort()

      for {category, spellings} <- samples, spelling <- spellings do
        assert spelling =~ @required_reason_apis[category], "#{category} misses #{spelling}"
      end

      for word <- ~w[status statistics reinstated(] do
        refute word =~ @required_reason_apis["NSPrivacyAccessedAPICategoryFileTimestamp"]
      end

      for spelling <-
            ~w[UserDefaults(suiteName: defaults.addSuite(named: CFPreferencesCopyAppValue(] do
        assert spelling =~ @shared_defaults, "the shared defaults list misses #{spelling}"
      end
    end

    # CA92.1 is the reason for defaults only the app itself reads. Defaults
    # shared through the app group need 1C8F.1 as well.
    test "give UserDefaults the reason for the app's own defaults, which is all the Swift uses" do
      refute swift_sources() =~ @shared_defaults

      for target <- ~w(Stride StrideWidgets StrideNotificationService) do
        manifest = read!("mobile/ios/#{target}/PrivacyInfo.xcprivacy")

        assert Regex.scan(~r/<string>([0-9A-F]{4}\.\d)<\/string>/, manifest,
                 capture: :all_but_first
               ) ==
                 [["CA92.1"]]
      end
    end
  end

  defp read!(path), do: @root |> Path.join(path) |> File.read!()

  defp swift_sources do
    @swift_sources
    |> Enum.map(&Path.join([@root, "mobile/ios", &1, "**/*.swift"]))
    |> Enum.flat_map(&Path.wildcard/1)
    |> Enum.map_join("\n", &File.read!/1)
  end
end
