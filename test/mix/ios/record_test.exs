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
                 "the whole scheme, passed 997 in Swift Testing and 80 in XCTest, 2026-11-30T12:34:56Z"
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
                 "iPhone 17 (iOS 26.5), StrideUITests/SmokeUITests and StrideKitTests, passed 0"
    end
  end
end
