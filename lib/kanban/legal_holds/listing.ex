defmodule Kanban.LegalHolds.Listing do
  @moduledoc """
  What the org-admin legal hold pages show beside each hold
  (`docs/plans/RETENTION-AND-LEGAL-HOLD-DESIGN.md` §13): the name of what it
  covers, how many revisions are kept for it, and the email of each person who
  placed it or asked for or cancelled a release.

  It takes no scope, so call it only after the caller's own org-admin check;
  `Kanban.LegalHolds.list_holds/1` and `get_hold/2` do. An account deleted
  since has no email, so its id maps to nothing and the page shows a deleted
  account.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.User
  alias Kanban.LegalHolds.LegalHold
  alias Kanban.LegalHolds.Revisions
  alias Kanban.LegalHolds.Scopes
  alias Kanban.Repo

  @type extras :: %{
          scope_name: String.t() | nil,
          revision_count: non_neg_integer(),
          placed_by_email: String.t() | nil
        }

  @doc "For each of `holds` (all of `organization_id`): `%{hold_id => extras}`."
  @spec extras(pos_integer(), [LegalHold.t()]) :: %{pos_integer() => extras()}
  def extras(_organization_id, []), do: %{}

  def extras(organization_id, holds) do
    names = Scopes.names(organization_id, holds)
    revisions = holds |> Enum.map(& &1.id) |> Revisions.counts_for_holds()
    emails = holds |> Enum.map(& &1.placed_by_id) |> emails()

    Map.new(holds, fn hold ->
      {hold.id,
       %{
         scope_name: names[hold.id],
         revision_count: revisions[hold.id],
         placed_by_email: emails[hold.placed_by_id]
       }}
    end)
  end

  @doc """
  The email of each of `user_ids` that still has an account: `%{id => email}`.
  `nil` ids are skipped.
  """
  @spec emails([pos_integer() | nil]) :: %{pos_integer() => String.t()}
  def emails(user_ids) do
    case user_ids |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] ->
        %{}

      ids ->
        from(u in User, where: u.id in ^ids, select: {u.id, u.email})
        |> Repo.all()
        |> Map.new()
    end
  end
end
