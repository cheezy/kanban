defmodule Kanban.LegalHolds.ActorTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures

  alias Kanban.LegalHolds.Actor

  defp setting do
    %{rows: [[value]]} = Repo.query!("SELECT current_setting('kanban.current_user_id', true)")
    value
  end

  describe "put/1" do
    test "sets the user's id, a bare id, or nothing, for the rest of the transaction" do
      user = user_fixture()

      assert {:ok, values} =
               Repo.transact(fn ->
                 :ok = Actor.put(user)
                 from_user = setting()
                 :ok = Actor.put(user.id + 1)
                 from_id = setting()
                 :ok = Actor.put(nil)
                 {:ok, {from_user, from_id, setting()}}
               end)

      assert values == {Integer.to_string(user.id), Integer.to_string(user.id + 1), ""}
    end

    test "raises outside a transaction, where the setting would vanish with its statement" do
      assert_raise ArgumentError, ~r/inside a transaction/, fn -> Actor.put(1) end
    end

    test "refuses an id that is not positive" do
      assert_raise FunctionClauseError, fn -> Actor.put(0) end
    end
  end
end
