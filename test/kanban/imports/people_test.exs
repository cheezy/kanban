defmodule Kanban.Imports.PeopleTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Accounts.User
  alias Kanban.Boards.BoardUser
  alias Kanban.Imports.People
  alias Kanban.Organizations.OrganizationMember
  alias Kanban.Workspaces.Workspace

  setup do
    organization = organization_fixture()
    importer = user_fixture()
    organization_member_fixture(organization, importer, :org_admin)
    board = importer |> board_fixture() |> move_board_to_organization(organization)
    workspace = Repo.get!(Workspace, board.workspace_id)

    %{organization: organization, importer: importer, board: board, workspace: workspace}
  end

  # -- helpers -----------------------------------------------------------------

  defp member(organization, attrs \\ %{}) do
    user = user_fixture(attrs)
    organization_member_fixture(organization, user)
    user
  end

  defp disable(user),
    do: user |> User.disabled_changeset(DateTime.utc_now(:second)) |> Repo.update!()

  defp person(name, email, roles \\ [:assignee]) do
    %{account_id: "acc-" <> name, name: name, email: email, roles: roles, issues: 1}
  end

  defp jira_person_with(name, email), do: name |> jira_person() |> Map.put(:email, email)

  defp matched_ids(%{matched: matched}), do: Enum.map(matched, & &1.user_id)

  defp unmatched_names(%{unmatched: unmatched}), do: Enum.map(unmatched, & &1.name)

  defp add(board, matches, importer) do
    {:ok, result} =
      Repo.transact(fn -> People.add_to_board(Repo, board.id, matches, importer.id) end)

    result
  end

  defp board_user(board, user),
    do: Repo.get_by(BoardUser, board_id: board.id, user_id: user.id)

  defp personal_setup do
    importer = user_fixture()
    workspace = personal_workspace_fixture(importer)
    board = board_fixture(importer)
    %{importer: importer, workspace: workspace, board: board}
  end

  # -- collect/1 ---------------------------------------------------------------

  describe "collect/1" do
    test "gathers assignees, reporters, comment authors and changelog actors" do
      items = [
        jira_item("ACME-1",
          assignee: jira_person_with("Ann", "ann@example.com"),
          reporter: jira_person("Rob"),
          comments: [jira_comment("hi", ~U[2026-10-02 09:00:00Z])],
          transitions: [jira_move(:todo, :in_progress, ~U[2026-10-03 09:00:00Z])]
        )
      ]

      people = items |> People.collect() |> Map.new(&{&1.name, &1})

      assert %{roles: [:assignee], email: "ann@example.com", issues: 1} = people["Ann"]
      assert %{roles: [:reporter], email: nil} = people["Rob"]
      assert %{roles: [:commenter]} = people["Jane Doe"]
      assert %{roles: [:actor], account_id: "acc-Sam Actor"} = people["Sam Actor"]
    end

    test "merges a person across items, counting each item once, most issues first" do
      ann = jira_person_with("Ann", "ann@example.com")

      items = [
        jira_item("ACME-1", assignee: ann, reporter: ann),
        jira_item("ACME-2", reporter: jira_person("Ann")),
        jira_item("ACME-3", assignee: jira_person("Bob"))
      ]

      assert [first, second] = People.collect(items)
      assert first.name == "Ann"
      assert first.issues == 2
      assert first.roles == [:assignee, :reporter]
      assert first.email == "ann@example.com"
      assert %{name: "Bob", issues: 1, roles: [:assignee]} = second
    end

    test "leaves out missing people and people with no account id" do
      items = [
        jira_item("ACME-1",
          assignee: nil,
          reporter: %{account_id: nil, name: "Ghost", email: "ghost@example.com"},
          comments: [jira_comment("hi", ~U[2026-10-02 09:00:00Z], author: nil)]
        )
      ]

      assert People.collect(items) == []
    end

    test "leaves out Jira app and automation accounts" do
      bot = "Automation" |> jira_person_with("bot@example.com") |> Map.put(:account_type, "app")
      human = "Ann" |> jira_person_with("ann@example.com") |> Map.put(:account_type, "atlassian")
      items = [jira_item("ACME-1", assignee: bot, reporter: human)]

      assert [%{name: "Ann", roles: [:reporter]}] = People.collect(items)
    end

    test "returns an empty list for no items" do
      assert People.collect([]) == []
    end
  end

  # -- match/3 -----------------------------------------------------------------

  describe "match/3 in an Organization workspace" do
    test "Matches by email ignoring case", %{organization: org, workspace: ws, importer: importer} do
      lower = member(org, %{email: "lower#{System.unique_integer([:positive])}@example.com"})
      mixed = member(org, %{email: "Mixed#{System.unique_integer([:positive])}@Example.com"})

      people = [
        person("Lower", String.upcase(lower.email)),
        person("Mixed", String.downcase(mixed.email))
      ]

      result = People.match(ws, people, importer)

      assert matched_ids(result) == [lower.id, mixed.id]
      assert result.unmatched == []
      assert [%{person: %{name: "Lower"}}, %{person: %{name: "Mixed"}}] = result.matched
    end

    test "an address with a capital PostgreSQL lower-cases its own way still matches",
         %{organization: org, workspace: ws, importer: importer} do
      # Capital i with a dot and capital upsilon with tonos.
      dotted = member(org, %{email: "İpek@example.com"})
      greek = member(org, %{email: "Ύdra@example.com"})

      people = [
        person("Same", "İpek@example.com"),
        person("Lower", String.downcase("İpek@example.com")),
        person("Greek", "ύdra@example.com"),
        person("Plain", "ipek@example.com")
      ]

      result = People.match(ws, people, importer)

      assert matched_ids(result) == [dotted.id, dotted.id, greek.id]
      assert unmatched_names(result) == ["Plain"]
    end

    test "of two accounts whose addresses look alike, only the one spelled the same matches",
         %{organization: org, workspace: ws, importer: importer} do
      # A capital i with a dot is, to Elixir, the capital of an i followed by a
      # combining dot. PostgreSQL's libc never turns one letter into two, on any
      # system, so both accounts can exist.
      {capital, small} = {"\u0130", "i\u0307"}
      one = member(org, %{email: capital <> "pek@example.com"})
      two = member(org, %{email: small <> "pek@example.com"})

      people = [
        person("Capital", capital <> "PEK@example.com"),
        person("Small", small <> "pek@example.com")
      ]

      assert matched_ids(People.match(ws, people, importer)) == [one.id, two.id]

      # Neither is spelled as in Jira, so nobody is guessed.
      member(org, %{email: capital <> small <> "@example.com"})
      member(org, %{email: small <> capital <> "@example.com"})

      result = People.match(ws, [person("Neither", small <> small <> "@example.com")], importer)
      assert unmatched_names(result) == ["Neither"]
    end

    test "matches an address with space around it, as accepting an invitation does",
         %{organization: org, workspace: ws, importer: importer} do
      ann = member(org, %{email: "ann@example.com"})

      result = People.match(ws, [person("Ann", " ann@example.com\t")], importer)

      assert matched_ids(result) == [ann.id]
    end

    test "Disabled user not matched", %{organization: org, workspace: ws, importer: importer} do
      disabled = org |> member() |> disable()

      result = People.match(ws, [person("Off", disabled.email)], importer)

      assert result.matched == []
      assert unmatched_names(result) == ["Off"]
    end

    test "Hidden email unmatched", %{organization: org, workspace: ws, importer: importer} do
      _someone = member(org)

      people = [person("Hidden", nil), person("Empty", ""), person("Bad", "a\0b@example.com")]
      result = People.match(ws, people, importer)

      assert result.matched == []
      assert unmatched_names(result) == ["Hidden", "Empty", "Bad"]
    end

    test "Outside the Organization not matched", %{workspace: ws, importer: importer} do
      other_org_user = member(organization_fixture())
      no_org_user = user_fixture()

      people = [
        person("Other", other_org_user.email),
        person("NoOrg", no_org_user.email),
        person("Nobody", "nobody-#{System.unique_integer([:positive])}@example.com")
      ]

      result = People.match(ws, people, importer)

      assert result.matched == []
      # Each unmatched person is returned exactly as given, with no reason,
      # so "outside the Organization" looks like "no account here".
      assert result.unmatched == people
    end

    test "matches the importer, who is an org-admin of the Organization",
         %{workspace: ws, importer: importer} do
      result = People.match(ws, [person("Me", importer.email)], importer)
      assert matched_ids(result) == [importer.id]
    end
  end

  describe "match/3 in a personal workspace" do
    test "Personal workspace matches only the importer" do
      %{importer: importer, workspace: ws} = personal_setup()
      other = user_fixture()

      people = [person("Me", String.upcase(importer.email)), person("Other", other.email)]
      result = People.match(ws, people, importer)

      assert matched_ids(result) == [importer.id]
      assert unmatched_names(result) == ["Other"]
    end

    test "a disabled importer matches nobody" do
      %{importer: importer, workspace: ws} = personal_setup()
      importer = disable(importer)

      result = People.match(ws, [person("Me", importer.email)], importer)

      assert result.matched == []
    end
  end

  # -- add_to_board/4 ----------------------------------------------------------

  describe "add_to_board/4" do
    test "adds a matched assignee with modify access",
         %{organization: org, board: board, importer: importer} do
      ann = member(org)
      match = %{person: person("Ann", ann.email), user_id: ann.id}

      assert %{added: [^match], not_added: []} = add(board, [match], importer)
      assert %BoardUser{access: :modify} = board_user(board, ann)
    end

    test "never adds someone who is not an assignee",
         %{organization: org, board: board, importer: importer} do
      rob = member(org)
      jane = member(org)

      matches = [
        %{person: person("Rob", rob.email, [:reporter]), user_id: rob.id},
        %{person: person("Jane", jane.email, [:commenter, :actor]), user_id: jane.id}
      ]

      assert %{added: [], not_added: []} = add(board, matches, importer)
      assert board_user(board, rob) == nil
      assert board_user(board, jane) == nil
    end

    test "does not add a member removed from the Organization after mapping",
         %{organization: org, board: board, importer: importer, workspace: ws} do
      ann = member(org)
      %{matched: [match]} = People.match(ws, [person("Ann", ann.email)], importer)

      OrganizationMember
      |> Repo.get_by!(organization_id: org.id, user_id: ann.id)
      |> Repo.delete!()

      assert %{added: [], not_added: [%{person: %{name: "Ann"}, reason: :not_org_member}]} =
               add(board, [match], importer)

      assert board_user(board, ann) == nil
    end

    test "does not add a member disabled after mapping",
         %{organization: org, board: board, importer: importer, workspace: ws} do
      ann = member(org)
      %{matched: [match]} = People.match(ws, [person("Ann", ann.email)], importer)
      disable(ann)

      assert %{added: [], not_added: [%{reason: :user_disabled}]} = add(board, [match], importer)
      assert board_user(board, ann) == nil
    end

    test "does not add someone outside the Organization named in a forged match",
         %{board: board, importer: importer} do
      outsider = user_fixture()
      match = %{person: person("Out", outsider.email), user_id: outsider.id}

      assert %{added: [], not_added: [%{reason: :not_org_member}]} = add(board, [match], importer)
      assert board_user(board, outsider) == nil
    end

    test "keeps the importer's owner row and counts them as added",
         %{board: board, importer: importer} do
      match = %{person: person("Me", importer.email), user_id: importer.id}

      assert %{added: [^match], not_added: []} = add(board, [match], importer)
      assert %BoardUser{access: :owner} = board_user(board, importer)
    end

    test "adds the people who pass and lists those who fail, in one transaction",
         %{organization: org, board: board, importer: importer} do
      ann = member(org)
      off = org |> member() |> disable()

      good = %{person: person("Ann", ann.email), user_id: ann.id}
      bad = %{person: person("Off", off.email), user_id: off.id}

      assert %{added: [^good], not_added: [%{person: %{name: "Off"}, reason: :user_disabled}]} =
               add(board, [good, bad], importer)

      assert %BoardUser{access: :modify} = board_user(board, ann)
      assert board_user(board, off) == nil
    end

    test "on a personal-workspace board adds only the importer" do
      %{importer: importer, board: board} = personal_setup()
      other = user_fixture()

      mine = %{person: person("Me", importer.email), user_id: importer.id}
      forged = %{person: person("Other", other.email), user_id: other.id}

      assert %{added: [^mine], not_added: [%{reason: :personal_workspace}]} =
               add(board, [mine, forged], importer)

      assert board_user(board, other) == nil
    end

    test "returns nothing for no matches", %{board: board, importer: importer} do
      assert %{added: [], not_added: []} = add(board, [], importer)
    end
  end
end
