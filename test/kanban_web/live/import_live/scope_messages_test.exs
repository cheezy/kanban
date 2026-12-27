defmodule KanbanWeb.ImportLive.ScopeMessagesTest do
  use ExUnit.Case, async: true

  alias KanbanWeb.ImportLive.ConnectionMessages
  alias KanbanWeb.ImportLive.ScopeMessages
  alias KanbanWeb.ImportLive.ScopeRestricted

  describe "failure/2" do
    test "has the Connect page's words for a client error, and the fallback for the rest" do
      assert ScopeMessages.failure({:source, :unauthorized}, "fallback") ==
               ConnectionMessages.source_error(:unauthorized)

      refute ScopeMessages.failure({:source, :unauthorized}, "fallback") == "fallback"

      # A 404 here is one answer missing, not a wrong site address.
      for reason <- [:not_found, :invalid_jql, :invalid_key] do
        assert ScopeMessages.failure({:source, reason}, "fallback") == "fallback", inspect(reason)
      end
    end

    test "says when the connection is gone, and nothing for a refusal" do
      assert ScopeMessages.failure(:connection_not_found, "fallback") =~ "no longer exists"
      assert ScopeMessages.failure(:forbidden, "fallback") == nil
    end

    test "says when a choice could not be recorded" do
      assert ScopeMessages.failure(:not_recorded, "fallback") == ScopeMessages.not_recorded()
      assert ScopeMessages.not_recorded() =~ "so it was not saved"
    end
  end

  describe "load_failed/1" do
    test "names what did not load" do
      for what <- [:projects, :epics, :boards, :filters] do
        assert ScopeMessages.load_failed(what) =~ "The #{what} could not be loaded from Jira."
      end
    end
  end

  test "working/2 names what the page waits for" do
    assert ScopeMessages.working(true, "jql") =~ "Checking the query"

    for by <- ~w(projects boards filters),
        do: assert(ScopeMessages.working(true, by) =~ "Counting the restricted issues")

    assert ScopeMessages.working(false, "jql") =~ "when the issues are counted"
  end

  test "ScopeRestricted.note/1 says what becomes of restricted issues" do
    assert ScopeRestricted.note(%{draft?: true, restricted: true}) =~ "unless you choose"
    assert ScopeRestricted.note(%{draft?: false, restricted: true}) =~ "are imported too"
    assert ScopeRestricted.note(%{draft?: false, restricted: false}) =~ "are skipped."
  end

  test "the German Jira errors address the reader formally, as the page does" do
    Gettext.with_locale(KanbanWeb.Gettext, "de", fn ->
      for reason <- [:unauthorized, :forbidden, :token_missing, {:retry_after, 30}, :other] do
        message = ConnectionMessages.source_error(reason)
        assert message =~ " Sie ", message
      end
    end)
  end
end
