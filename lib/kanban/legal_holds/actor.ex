defmodule Kanban.LegalHolds.Actor do
  @moduledoc """
  Names the user making an edit to the revision triggers (design §7.3).

  `put/1` sets `kanban.current_user_id` with `set_config(..., true)`, which
  lasts until the end of the current transaction only, so it must run inside
  the same `Repo.transact` as the write. A session-level setting would
  attribute later edits on the pooled connection to the wrong person, so this
  module never sets one. The triggers read the setting through `nullif` with
  an empty string, so `put(nil)` (and a connection where an earlier
  transaction set it) records `NULL`: "who, when known".
  """

  alias Kanban.Repo

  @doc """
  Sets the acting user for the rest of the current transaction: a user (any
  map with an `:id`), a user id, or `nil` for none.

  Raises `ArgumentError` outside a transaction, where the setting would vanish
  with the single statement's own transaction.

  ## Examples

      Repo.transact(fn ->
        :ok = Actor.put(user)
        Repo.update(changeset)
      end)

  """
  @spec put(%{id: pos_integer()} | pos_integer() | nil) :: :ok
  def put(%{id: id}), do: put(id)
  def put(nil), do: set("")
  def put(id) when is_integer(id) and id > 0, do: set(Integer.to_string(id))

  defp set(value) do
    unless Repo.in_transaction?() do
      raise ArgumentError, "Kanban.LegalHolds.Actor.put/1 must run inside a transaction"
    end

    Repo.query!("SELECT pg_catalog.set_config('kanban.current_user_id', $1, true)", [value])
    :ok
  end
end
