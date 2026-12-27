defmodule Kanban.Imports.People do
  @moduledoc """
  The people of a Jira import (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 15.1, 15.2 and 20): who the issues name, which of them are Stride
  users the import may name, and which of those join the board.

    * `collect/1` gathers every person the items refer to (assignee,
      reporter, comment author and changelog actor), once per Jira account,
      most issues first. Jira app and automation accounts (an
      `account_type` other than `"atlassian"`) are left out. Until the Jira
      normaliser keeps `accountType` on `Kanban.Imports.Item.person`, which
      it does not yet, every person with an account id is collected.
    * `match/3` matches them by email, ignoring case and the space around it, as
      invitations do (`Kanban.Workspaces.Invitation.normalize_email/1`), to
      **enabled** members
      of the destination workspace's Organization, and in a personal
      workspace only to the importer. Jira emails are never looked up among
      all accounts, so a crafted site cannot find out which addresses have
      accounts here, add people to a board or forge authorship. A person
      with no email, or one Jira hides, stays unmatched.
    * `add_to_board/4` adds the matched assignees to the board with
      `:modify` access, inside the caller's board transaction. Each one goes
      through `Kanban.Boards.OrgBoardMembers.lock_and_check/3` and is checked
      again for an enabled account, since the match may have been chosen days
      earlier. Whoever fails is listed as not added, and the import goes on.
    * `invite/4` invites an unmatched person to the workspace by email, before
      Import (`Kanban.Imports.People.Invites`). Whoever accepts by then is
      matched like any other member.

  Unmatched people carry no reason: "no account", "disabled account" and
  "outside the Organization" look the same, so the report cannot be used to
  enumerate accounts.
  """

  import Ecto.Query, only: [from: 2]

  alias Kanban.Accounts.Scope
  alias Kanban.Accounts.User
  alias Kanban.Boards.BoardUser
  alias Kanban.Boards.OrgBoardMembers
  alias Kanban.ChangesetText
  alias Kanban.Imports.Item
  alias Kanban.Imports.People.Invites
  alias Kanban.Imports.Run
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Repo
  alias Kanban.Workspaces.Invitation
  alias Kanban.Workspaces.Workspace

  @typedoc "How an issue refers to a person."
  @type role :: :assignee | :reporter | :commenter | :actor

  @typedoc """
  A person the issues refer to, once per Jira account: the roles they hold
  and on how many issues.
  """
  @type person :: %{
          account_id: String.t(),
          name: String.t() | nil,
          email: String.t() | nil,
          roles: [role()],
          issues: pos_integer()
        }

  @typedoc "A person matched to the Stride user `user_id`."
  @type match :: %{person: person(), user_id: integer()}

  @typedoc "Why a matched person was not added to the board."
  @type reason ::
          :not_org_member
          | :user_disabled
          | :user_missing
          | :personal_workspace
          | :not_found
          | :board_moved
          | :invalid_membership

  @typedoc "What `add_to_board/4` did."
  @type added :: %{added: [match()], not_added: [%{person: person(), reason: reason()}]}

  @roles [:assignee, :reporter, :commenter, :actor]

  @doc """
  Every person `items` refer to as assignee, reporter, comment author or
  changelog actor, merged by Jira account id. A person with no account id is
  left out. `issues` counts the items naming the person; the list is ordered
  by it, most first, then by name.
  """
  @spec collect([Item.t()]) :: [person()]
  def collect(items) when is_list(items) do
    items
    |> Enum.flat_map(&item_people/1)
    |> Enum.reduce(%{}, &merge/2)
    |> Map.values()
    |> Enum.map(&finish_person/1)
    |> Enum.sort_by(&sort_key/1)
  end

  @doc """
  Matches `people` to Stride users by email, ignoring case. In an
  Organization workspace a person matches an enabled member of that
  Organization; in a personal workspace only the `importer`, while enabled,
  can match. Returns the matches and the unmatched people, in input order.
  """
  @spec match(Workspace.t(), [person()], User.t()) :: %{
          matched: [match()],
          unmatched: [person()]
        }
  def match(%Workspace{} = workspace, people, %User{} = importer) when is_list(people) do
    users = candidates(workspace, people, importer)
    results = Enum.map(people, &match_person(&1, users))

    %{
      matched: for({:matched, match} <- results, do: match),
      unmatched: for({:unmatched, person} <- results, do: person)
    }
  end

  @doc "See `Kanban.Imports.People.Invites.invite/4`."
  @spec invite(Scope.t() | nil, Run.t(), String.t(), keyword()) ::
          :ok | {:error, Invites.error()}
  defdelegate invite(scope, run, account_id, opts \\ []), to: Invites

  @doc """
  Adds the matched assignees among `matches` to the board `board_id` with
  `:modify` access, on `repo`. Call it inside the board's transaction:
  each person goes through `Kanban.Boards.OrgBoardMembers.lock_and_check/3`
  and is checked again for an enabled account. On a personal-workspace board
  only `importer_id` may be added. Someone already on the board, such as the
  importer who owns it, keeps their row and counts as added.

  People who are not assignees are never added. Always returns `{:ok, added}`:
  whoever fails a check is listed under `not_added` with the reason, so one
  person cannot roll the board back.
  """
  @spec add_to_board(Ecto.Repo.t(), integer(), [match()], integer()) :: {:ok, added()}
  def add_to_board(repo, board_id, matches, importer_id) when is_list(matches) do
    results =
      matches
      |> Enum.filter(&assignee?/1)
      |> Enum.map(&add_one(repo, board_id, &1, importer_id))

    {:ok,
     %{
       added: for({:added, match} <- results, do: match),
       not_added: for({:not_added, failure} <- results, do: failure)
     }}
  end

  # -- collecting --------------------------------------------------------------

  # The people one item names, once each, with the roles they hold on it.
  defp item_people(%Item{} = item) do
    item
    |> references()
    |> Enum.filter(fn {person, _role} -> human?(person) end)
    |> Enum.group_by(fn {person, _role} -> person.account_id end)
    |> Enum.map(fn {_account_id, refs} -> item_person(refs) end)
  end

  defp references(item) do
    [{item.assignee, :assignee}, {item.reporter, :reporter}] ++
      Enum.map(item.comments || [], &{&1[:author], :commenter}) ++
      Enum.map(item.transitions || [], &{&1[:actor], :actor})
  end

  # A person with a Jira account id who is not an app or automation account.
  # An `account_type` other than "atlassian" marks one; a person without the
  # key passes, since `Kanban.Imports.Item.person` does not carry it yet.
  defp human?(%{account_id: account_id} = person) when is_binary(account_id),
    do: Map.get(person, :account_type, "atlassian") == "atlassian"

  defp human?(_person), do: false

  defp item_person([{person, _role} | _] = refs) do
    %{
      account_id: person.account_id,
      name: first_present(refs, :name),
      email: first_present(refs, :email),
      roles: refs |> Enum.map(&elem(&1, 1)) |> MapSet.new(),
      issues: 1
    }
  end

  defp first_present(refs, key),
    do: Enum.find_value(refs, fn {person, _role} -> present(person[key]) end)

  defp present(value) when is_binary(value) and value != "", do: value
  defp present(_value), do: nil

  defp merge(person, acc) do
    Map.update(acc, person.account_id, person, fn known ->
      %{
        known
        | name: known.name || person.name,
          email: known.email || person.email,
          roles: MapSet.union(known.roles, person.roles),
          issues: known.issues + person.issues
      }
    end)
  end

  defp finish_person(person), do: %{person | roles: Enum.filter(@roles, &(&1 in person.roles))}

  defp sort_key(person), do: {-person.issues, person.name || ""}

  # -- matching ----------------------------------------------------------------

  defp match_person(person, users) do
    case users |> Map.get(email_key(person.email), []) |> pick(person.email) do
      nil -> {:unmatched, person}
      {_email, user_id} -> {:matched, %{person: person, user_id: user_id}}
    end
  end

  # Two accounts can have addresses that differ to PostgreSQL and not to
  # `email_key/1`, such as Ύ and ύ. Then only the one spelled as in Jira is the
  # person, or nobody is: a guess could hand somebody's work to a look-alike.
  defp pick([only], _email), do: only

  defp pick(users, email),
    do: Enum.find(users, fn {address, _id} -> spelling(address) == spelling(email) end)

  defp spelling(nil), do: nil
  defp spelling(email), do: email |> String.trim() |> String.downcase(:ascii)

  # The key of an email => the email and id of each user with it, for the users
  # the workspace allows to match.
  defp candidates(%Workspace{organization_id: nil}, _people, %User{} = importer) do
    case {importer.disabled_at, email_key(importer.email)} do
      {nil, key} when is_binary(key) -> %{key => [{importer.email, importer.id}]}
      _disabled_or_no_email -> %{}
    end
  end

  defp candidates(%Workspace{organization_id: organization_id}, people, _importer)
       when is_integer(organization_id) do
    case people |> Enum.map(&email_key(&1.email)) |> Enum.reject(&is_nil/1) |> Enum.uniq() do
      [] -> %{}
      emails -> organization_users(organization_id, emails)
    end
  end

  # `email_key/1` decides who matches, as it does when an invitation is
  # accepted. PostgreSQL and Elixir lower-case a few letters differently (İ is
  # one), so the query only narrows the members down: a member whose address has
  # a letter outside ASCII is always read.
  defp organization_users(organization_id, emails) do
    from(u in User,
      join: m in OrganizationMember,
      on: m.user_id == u.id,
      where: m.organization_id == ^organization_id and is_nil(u.disabled_at),
      where:
        u.email in ^emails or
          fragment("octet_length(?::text) <> char_length(?::text)", u.email, u.email),
      select: {u.email, u.id}
    )
    |> Repo.all()
    |> Enum.group_by(fn {email, _id} -> email_key(email) end)
  end

  # An email is used only when it is a string PostgreSQL can hold; anything
  # else is no email, so it never reaches a query. Two spellings are one address
  # by the invitations' rule, or somebody could accept and still not match.
  defp email_key(email) when is_binary(email) and email != "" do
    if ChangesetText.storable?(email), do: Invitation.normalize_email(email)
  end

  defp email_key(_email), do: nil

  # -- adding ------------------------------------------------------------------

  defp assignee?(%{person: %{roles: roles}}), do: :assignee in roles

  defp add_one(repo, board_id, %{user_id: user_id} = match, importer_id) do
    with {:ok, organization_id} <- OrgBoardMembers.lock_and_check(repo, board_id, user_id),
         :ok <- personal_gate(organization_id, user_id, importer_id),
         :ok <- check_enabled(repo, user_id),
         :ok <- insert_board_user(repo, board_id, user_id) do
      {:added, match}
    else
      {:error, reason} -> {:not_added, %{person: match.person, reason: reason}}
    end
  end

  # lock_and_check/3 admits anyone on a personal-workspace board, so only
  # the importer passes here.
  defp personal_gate(nil, importer_id, importer_id), do: :ok
  defp personal_gate(nil, _user_id, _importer_id), do: {:error, :personal_workspace}
  defp personal_gate(_organization_id, _user_id, _importer_id), do: :ok

  # Read after lock_and_check/3 took its locks, so it is the freshest read.
  defp check_enabled(repo, user_id) do
    from(u in User, where: u.id == ^user_id, select: is_nil(u.disabled_at))
    |> repo.one()
    |> case do
      true -> :ok
      false -> {:error, :user_disabled}
      nil -> {:error, :user_missing}
    end
  end

  # A row already there (the owner's, or an earlier add) is left as it is:
  # a raised unique violation would abort the whole transaction.
  defp insert_board_user(repo, board_id, user_id) do
    %BoardUser{}
    |> BoardUser.changeset(%{board_id: board_id, user_id: user_id, access: :modify})
    |> repo.insert(on_conflict: :nothing, conflict_target: [:board_id, :user_id])
    |> case do
      {:ok, _board_user} -> :ok
      {:error, _changeset} -> {:error, :invalid_membership}
    end
  end
end
