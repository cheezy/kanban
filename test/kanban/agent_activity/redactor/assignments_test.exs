defmodule Kanban.AgentActivity.Redactor.AssignmentsTest do
  @moduledoc """
  Unit tests for `Kanban.AgentActivity.Redactor.Assignments` (D593). Every
  secret here is made up.
  """

  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Redactor.Assignments

  doctest Assignments

  defp redact(word, option_value? \\ false), do: Assignments.redact(word, option_value?, :github)

  test "split_chain/1 splits after the first secret key, and knows the shell's own PWD" do
    assert Assignments.split_chain("A=DB_PASS=B=") == {"A=DB_PASS=", "B="}
    assert Assignments.split_chain("--env=OLDPWD=") == nil
  end

  test "redact/3 replaces a value inside quotes up to the closing quote" do
    assert redact(~s({"a":"PASSWORD=x","b":1})) == ~s({"a":"PASSWORD=[redacted: github]","b":1})
    assert redact(~S(X=\"DB_PASS=x\")) == ~S(X=\"DB_PASS=[redacted: github]\")
  end

  test "redact/3 replaces a value outside quotes up to the end of the word" do
    assert redact(~s(DB_PASS="a b"'c d')) == "DB_PASS=[redacted: github]"
    assert redact("DB_PASS=a\\;b") == "DB_PASS=[redacted: github]"
  end

  test "redact/3 reads a quoted KEY=value with spaces as one value after a flag" do
    assert redact("'DB_PASS=two words'", true) == "'DB_PASS=[redacted: github]'"
    assert redact("'DB_PASS=two words'", false) == :command
    assert redact(~s(--env="DB_PASS=two words")) == ~s(--env="DB_PASS=[redacted: github]")
    assert redact(~s(CMD="A=1 DB_PASS=two words"), true) == :command
    assert redact(~s(--build-arg="A=1 DB_PASS=two words"), true) == :command
  end

  test "redact/3 returns nil for a word with no secret, an empty value or a marker" do
    for word <- ["mix", "MIX_ENV=test", "DB_PASS=", "DB_PASS=''", "TOKEN=[redacted: github]"] do
      assert redact(word) == nil
    end
  end
end
