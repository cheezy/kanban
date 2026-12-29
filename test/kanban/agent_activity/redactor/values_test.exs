defmodule Kanban.AgentActivity.Redactor.ValuesTest do
  use ExUnit.Case, async: true

  alias Kanban.AgentActivity.Redactor.Values

  doctest Values

  test "secret?/1 is false for an empty value, a marker, a lone dollar sign and a plain word" do
    for value <- ["", "''", ~S(\"\"), " ", "$", "[redacted: github]", "Required", "missing."] do
      refute Values.secret?(value), "#{inspect(value)} read as a secret"
    end
  end

  test "secret?/1 is true for a short value, a quoted one and a variable" do
    for value <- ["x", "'two words'", "$DB_PASSWORD", "[redacted: github]tail"] do
      assert Values.secret?(value), "#{inspect(value)} did not read as a secret"
    end
  end

  test "token_like?/1 needs 16 characters and a digit" do
    assert Values.token_like?("abcdefgh12345678")
    refute Values.token_like?("abcdefgh1234567")
    refute Values.token_like?("abcdefghijklmnopqrst")
  end
end
