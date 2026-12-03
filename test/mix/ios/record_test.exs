defmodule Mix.Ios.RecordTest do
  use ExUnit.Case, async: true

  alias Mix.Ios.Record

  describe "xcode_version/1" do
    test "reads the version and the build" do
      assert Record.xcode_version("Xcode 26.6\nBuild version 17F42\n") == "Xcode 26.6 (17F42)"
    end

    test "reads a version without a build" do
      assert Record.xcode_version("Xcode 27.2\n") == "Xcode 27.2"
    end

    test "says unknown for anything else" do
      assert Record.xcode_version("xcode-select: error: tool 'xcodebuild' requires Xcode") ==
               "Xcode unknown"
    end
  end

  describe "fingerprint/2" do
    test "is nil for a clean tree" do
      assert Record.fingerprint("", "") == nil
    end

    test "is 12 hex digits that change with the diff and with the untracked names" do
      one = Record.fingerprint("+a\n", "")
      assert one =~ ~r/^[0-9a-f]{12}$/
      assert Record.fingerprint("+a\n", "") == one
      refute Record.fingerprint("+b\n", "") == one
      refute Record.fingerprint("+a\n", "New.swift\n") == one
    end

    test "keeps the diff and the names apart" do
      refute Record.fingerprint("ab", "c") == Record.fingerprint("a", "bc")
    end
  end

  describe "line/4" do
    @at ~U[2026-11-30 12:34:56.789Z]

    test "names a clean commit and the whole scheme" do
      record = %Record{
        commit: "0123456789ab",
        changes: nil,
        xcode: "Xcode 27.2 (17C52)",
        device: "iPad (A16) (iOS 27.2)",
        tests: []
      }

      assert Record.line(record, 997, 80, @at) ==
               "iOS test record: commit 0123456789ab, Xcode 27.2 (17C52), iPad (A16) (iOS 27.2), " <>
                 "the whole scheme, audits off, passed 997 in Swift Testing and 80 in XCTest, " <>
                 "2026-11-30T12:34:56Z"
    end

    test "says whether the audits ran, and either line is a whole-scheme pass" do
      record = %Record{
        commit: "0123456789ab",
        changes: nil,
        xcode: "Xcode 27.2",
        device: "iPhone 18 Pro (iOS 27.2)",
        tests: []
      }

      off = Record.line(record, 3, 1, @at)
      on = Record.line(%{record | audits: true}, 3, 1, @at)

      assert off =~ ", the whole scheme, audits off, passed 3"
      assert on =~ ", the whole scheme, audits on, passed 3"
      assert Record.whole_scheme_on_iphone([off], "0123456789ab", nil) == off
      assert Record.whole_scheme_on_iphone([on], "0123456789ab", nil) == on
    end

    test "names the changes and the tests asked for" do
      record = %Record{
        commit: "0123456789ab",
        changes: "fedcba987654",
        xcode: "Xcode 27.2",
        device: "iPhone 17 (iOS 26.5)",
        tests: ["StrideUITests/SmokeUITests", "StrideKitTests"]
      }

      assert Record.line(record, 0, 2, @at) =~
               "commit 0123456789ab with uncommitted changes fedcba987654, Xcode 27.2, " <>
                 "iPhone 17 (iOS 26.5), StrideUITests/SmokeUITests and StrideKitTests, " <>
                 "audits off, passed 0"
    end

    test "names the xcodebuild arguments, so a narrowed run is not the whole scheme" do
      record = %Record{
        commit: "0123456789ab",
        changes: nil,
        xcode: "Xcode 27.2",
        device: "iPhone 17 (iOS 27.2)",
        tests: [],
        extra: ["-only-testing:StrideTests", "-quiet"]
      }

      assert Record.line(record, 3, 0, @at) =~
               "iPhone 17 (iOS 27.2), the whole scheme with xcodebuild arguments " <>
                 "-only-testing:StrideTests -quiet, audits off, passed 3"

      assert Record.line(%{record | tests: ["StrideTests"], extra: ["-quiet"]}, 3, 0, @at) =~
               ", StrideTests with xcodebuild arguments -quiet, audits off, passed 3"
    end
  end

  describe "whole_scheme_on_iphone/3" do
    @iphone "iOS test record: commit 0123456789ab, Xcode 27.2 (17C52), iPhone 18 Pro (iOS 27.2), " <>
              "the whole scheme, passed 997 in Swift Testing and 80 in XCTest, 2026-12-01T12:00:00Z"
    @changed String.replace(
               @iphone,
               "0123456789ab,",
               "0123456789ab with uncommitted changes fedcba987654,"
             )

    test "finds a whole-scheme pass on an iPhone for the commit and its changes" do
      assert Record.whole_scheme_on_iphone(["x", @iphone], "0123456789ab", nil) == @iphone
      assert Record.whole_scheme_on_iphone([@changed], "0123456789ab", "fedcba987654") == @changed
    end

    test "finds a line with the audits on or off, and one from before the audits field" do
      off = String.replace(@iphone, "the whole scheme,", "the whole scheme, audits off,")
      on = String.replace(@iphone, "the whole scheme,", "the whole scheme, audits on,")
      other = String.replace(@iphone, "the whole scheme,", "the whole scheme, audits maybe,")

      assert Record.whole_scheme_on_iphone([off], "0123456789ab", nil) == off
      assert Record.whole_scheme_on_iphone([on], "0123456789ab", nil) == on
      assert Record.whole_scheme_on_iphone([@iphone], "0123456789ab", nil) == @iphone
      assert Record.whole_scheme_on_iphone([other], "0123456789ab", nil) == nil
    end

    test "finds nothing for other code" do
      assert Record.whole_scheme_on_iphone([@iphone], "0123456789aa", nil) == nil
      assert Record.whole_scheme_on_iphone([@iphone], "0123456789ab", "fedcba987654") == nil
      assert Record.whole_scheme_on_iphone([@changed], "0123456789ab", nil) == nil
      assert Record.whole_scheme_on_iphone([@changed], "0123456789ab", "fedcba987655") == nil
    end

    test "finds nothing for an iPad, named tests or xcodebuild arguments" do
      ipad = String.replace(@iphone, "iPhone 18 Pro", "iPad (A16)")
      named = String.replace(@iphone, "the whole scheme", "StrideTests")

      narrowed =
        String.replace(
          @iphone,
          "the whole scheme",
          "the whole scheme with xcodebuild arguments -quiet"
        )

      assert Record.whole_scheme_on_iphone([ipad, named, narrowed], "0123456789ab", nil) == nil
    end
  end

  describe "lines/1" do
    @describetag :tmp_dir

    test "reads the record's lines, or none when there is no record", %{tmp_dir: dir} do
      assert Record.lines(root: dir) == []

      path = Path.join(dir, "mobile/ios/build/ios.test.record")
      path |> Path.dirname() |> File.mkdir_p!()
      File.write!(path, "one\ntwo\n")
      assert Record.lines(root: dir) == ["one", "two"]
    end
  end

  describe "tree/1" do
    @describetag :tmp_dir

    test "names the commit and fingerprints the diff with the untracked files' contents",
         %{tmp_dir: dir} do
      git = """
      case "$1" in
        rev-parse) echo 0123456789ab ;;
        diff) echo "+changed" ;;
        ls-files) echo New.swift ;;
      esac
      """

      opts = Kanban.IosTools.stub_tools!(dir, %{"git" => git})
      dir |> Path.join("New.swift") |> File.write!("let a = 1\n")
      {"0123456789ab", first} = Record.tree(opts)
      assert first =~ ~r/^[0-9a-f]{12}$/
      assert Record.tree(opts) == {"0123456789ab", first}

      dir |> Path.join("New.swift") |> File.write!("let a = 2\n")
      {"0123456789ab", second} = Record.tree(opts)
      refute second == first
    end

    test "is unknown without git", %{tmp_dir: dir} do
      assert dir |> Kanban.IosTools.stub_tools!() |> Record.tree() == {"unknown", nil}
    end
  end
end
