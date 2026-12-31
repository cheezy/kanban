defmodule Kanban.Mobile.ApiClientListsTest do
  @moduledoc """
  An operation added to the contract is in both apps' hand-written lists too.
  The apps' own tests check this as they run, but the Phoenix hooks run neither
  app's tests, so W3444 left an operation out of all of them.

  These tests read the source as text. That each call sends and decodes the
  right thing stays with the apps' tests.
  """
  use ExUnit.Case, async: true

  @mobile Path.expand("../../../mobile", __DIR__)
  @kotlin_contract "android/core/network/openapi.json"
  @kotlin "android/core/network/src"
  @package "kotlin/com/stridelikeaboss/core/network"
  @swift "ios/StrideKit"

  describe "the Android app" do
    test "StrideApi has a method for each operation" do
      assert missing_methods("main/#{@package}/StrideApi.kt") == []
    end

    test "OkHttpStrideApi sends each operation" do
      assert missing_methods("main/#{@package}/OkHttpStrideApi.kt") == []
    end

    test "FixtureStrideApi answers each operation" do
      assert missing_methods("debug/#{@package}/fixtures/FixtureStrideApi.kt") == []
    end

    test "FixtureOperations calls each operation with a shared fixture" do
      source = read("#{@kotlin}/test/#{@package}/FixtureOperations.kt")
      assert Enum.reject(fixtures(), &(source =~ ~r/"#{&1}" to\s/)) == []
    end
  end

  describe "the iPhone app" do
    test "FixtureOperations calls each operation with a shared fixture" do
      source = read("#{@swift}/Tests/StrideKitTests/FixtureOperations.swift")
      assert Enum.reject(fixtures(), &(source =~ "#{swift_id(&1)}: {")) == []
    end

    test "FixtureAPI answers each operation that creates with a 201" do
      assert stub_statuses(".created") == operations_answering("201")
    end

    test "FixtureAPI answers each operation with no content with a 204" do
      assert stub_statuses(".noContent") == operations_answering("204")
    end
  end

  describe "what the tests read" do
    test "an operation with no method is missing" do
      source = "public suspend fun getMe(): MeResponse"
      assert without_method(["getMe", "getMyTask"], source) == ["getMyTask"]
    end

    test "a method whose name only starts like the operation's is not its method" do
      source = "public suspend fun getMyReviewFile(taskId: Int): ReviewFileDiffResponse"
      assert without_method(["getMyReview"], source) == ["getMyReview"]
    end

    test "every shared fixture is named after an operation" do
      assert fixtures() -- Enum.map(operations(), & &1["operationId"]) == []
    end

    test "the contract and the fixtures are not empty" do
      assert "getMe" in fixtures()
      assert "createMySocketToken" in operations_answering("201")
      assert "signOutCurrentDevice" in operations_answering("204")
    end
  end

  defp missing_methods(path) do
    operations()
    |> Enum.map(& &1["operationId"])
    |> without_method(read("#{@kotlin}/#{path}"))
  end

  defp without_method(ids, source),
    do: Enum.reject(ids, &(source =~ ~r/\bsuspend fun #{&1}\(/))

  defp operations do
    for {_path, item} <- @kotlin_contract |> read() |> Jason.decode!() |> Map.fetch!("paths"),
        {_method, %{"operationId" => _id} = operation} <- item,
        do: operation
  end

  defp operations_answering(status) do
    operations()
    |> Enum.filter(&is_map_key(&1["responses"], status))
    |> Enum.map(& &1["operationId"])
    |> Enum.sort()
  end

  defp fixtures do
    [@mobile, "shared/fixtures/*.json"]
    |> Path.join()
    |> Path.wildcard()
    |> Enum.map(&Path.basename(&1, ".json"))
  end

  # The operations of the `case` that answers `status` in FixtureAPI's
  # status(of:), as the contract spells them.
  defp stub_statuses(status) do
    [_, switch] =
      "#{@swift}/Sources/StrideKit/API/FixtureAPI.swift"
      |> read()
      |> String.split("func status(of operationID: String)")

    [_, ids] = Regex.run(~r/case ([^:]*):\s*#{Regex.escape(status)}\b/, switch)

    ~r/Operations\.(\w+)\.id/
    |> Regex.scan(ids, capture: :all_but_first)
    |> Enum.map(fn [<<first::binary-size(1), rest::binary>>] ->
      String.downcase(first) <> rest
    end)
    |> Enum.sort()
  end

  defp swift_id(<<first::binary-size(1), rest::binary>>),
    do: "Operations.#{String.upcase(first)}#{rest}.id"

  defp read(path), do: @mobile |> Path.join(path) |> File.read!()
end
