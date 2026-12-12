defmodule Kanban.Imports.ConnectionTest do
  use Kanban.DataCase, async: true

  import Kanban.AccountsFixtures
  import Kanban.BoardsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Encryption
  alias Kanban.Imports.Connection
  alias Kanban.Imports.Queries
  alias Kanban.Organizations.OrgWorkspaces
  alias Kanban.Repo

  doctest Kanban.Imports.Connection, import: true

  @site_error "must be a Jira Cloud address such as https://your-site.atlassian.net"

  setup do
    organization = organization_fixture()
    org_admin = user_fixture()
    organization_member_fixture(organization, org_admin, :org_admin)
    workspace = org_workspace_fixture(organization)

    %{organization: organization, org_admin: org_admin, workspace: workspace}
  end

  defp changeset(overrides), do: Connection.changeset(%Connection{}, connection_attrs(overrides))

  defp stored_token(connection_id) do
    from(c in "import_connections", where: c.id == ^connection_id, select: c.api_token)
    |> Repo.one!()
  end

  defp store_raw_token(connection_id, bytes) do
    from(c in "import_connections", where: c.id == ^connection_id)
    |> Repo.update_all(set: [api_token: bytes])
  end

  describe "changeset/2 site_url" do
    test "Connection changeset accepts https://acme.atlassian.net" do
      changeset = changeset(site_url: "https://acme.atlassian.net")

      assert changeset.valid?
      assert get_change(changeset, :site_url) == "https://acme.atlassian.net"
    end

    test "normalises a trailing slash, surrounding space and letter case" do
      for site <- [
            "https://acme.atlassian.net/",
            "  https://acme.atlassian.net  ",
            "HTTPS://Acme.Atlassian.NET/"
          ] do
        changeset = changeset(site_url: site)

        assert changeset.valid?, site
        assert get_change(changeset, :site_url) == "https://acme.atlassian.net"
      end
    end

    test "accepts a label with digits and inner hyphens" do
      changeset = changeset(site_url: "https://acme-2.atlassian.net")

      assert changeset.valid?
      assert get_change(changeset, :site_url) == "https://acme-2.atlassian.net"
    end

    test "Connection changeset refuses http, other hosts and multi-label names" do
      for site <- [
            "http://acme.atlassian.net",
            "acme.atlassian.net",
            "https://acme.example.com",
            "https://atlassian.net",
            "https://acme.atlassian.net.evil.example",
            "https://acme.atlassian.com",
            "https://eu.acme.atlassian.net",
            "https://a.b.atlassian.net",
            "https://evil.example/acme.atlassian.net"
          ] do
        changeset = changeset(site_url: site)

        refute changeset.valid?, site
        assert %{site_url: [@site_error]} = errors_on(changeset), site
      end
    end

    test "refuses IP hosts, ports, user info, paths, queries and fragments" do
      for site <- [
            "https://127.0.0.1",
            "https://[::1]",
            "https://169.254.169.254.atlassian.net",
            "https://acme.atlassian.net:8443",
            "https://acme.atlassian.net:443",
            "https://user@acme.atlassian.net",
            "https://acme.atlassian.net/jira",
            "https://acme.atlassian.net//",
            "https://acme.atlassian.net?x=1",
            "https://acme.atlassian.net#top",
            "https://-acme.atlassian.net",
            "https://acme-.atlassian.net",
            "https://#{String.duplicate("a", 64)}.atlassian.net"
          ] do
        changeset = changeset(site_url: site)

        refute changeset.valid?, site
        assert %{site_url: [_message]} = errors_on(changeset), site
      end
    end

    test "requires a site" do
      assert %{site_url: ["can't be blank"]} = errors_on(changeset(site_url: ""))
    end
  end

  describe "changeset/2 email and token" do
    test "trims the email and token" do
      changeset = changeset(email: "  ana@acme.example ", api_token: "  token-1234  ")

      assert changeset.valid?
      assert get_change(changeset, :email) == "ana@acme.example"
      assert get_change(changeset, :api_token) == "token-1234"
    end

    test "refuses a missing or malformed email" do
      assert %{email: ["can't be blank"]} = errors_on(changeset(email: " "))
      assert %{email: ["has invalid format"]} = errors_on(changeset(email: "ana"))
      assert %{email: ["has invalid format"]} = errors_on(changeset(email: "a@b@c"))
    end

    test "requires a token on a new connection" do
      assert %{api_token: ["can't be blank"]} = errors_on(changeset(api_token: "   "))
      assert %{api_token: ["can't be blank"]} = errors_on(changeset(api_token: nil))
    end

    test "refuses a token over the length limit" do
      changeset = changeset(api_token: String.duplicate("t", 1025))

      assert %{api_token: [_too_long]} = errors_on(changeset)
    end

    test "a blank token on an existing connection keeps the stored one", %{workspace: workspace} do
      connection = connection_fixture(workspace, nil, %{api_token: "kept-token-1234"})
      {:ok, loaded} = Queries.load_credential(workspace, connection.id)

      changeset = Connection.changeset(loaded, %{"api_token" => "", "email" => "b@acme.example"})

      assert changeset.valid?
      refute Map.has_key?(changeset.changes, :api_token)
      Repo.update!(changeset)

      assert {:ok, %Connection{api_token: "kept-token-1234"}} =
               Queries.load_credential(workspace, connection.id)
    end

    test "refuses a NUL byte" do
      assert %{email: [_not_allowed | _rest]} = errors_on(changeset(email: "a\0@acme.example"))
    end

    test "does not cast the workspace or the creator from params" do
      changeset = changeset(workspace_id: 1, created_by_id: 1)

      refute Map.has_key?(changeset.changes, :workspace_id)
      refute Map.has_key?(changeset.changes, :created_by_id)
    end
  end

  describe "the stored token" do
    test "The token round-trips encrypted and inspect/1 never shows it", %{
      workspace: workspace,
      org_admin: org_admin
    } do
      token = "jira-secret-token-#{System.unique_integer([:positive])}"
      connection = connection_fixture(workspace, org_admin, %{api_token: token})

      ciphertext = stored_token(connection.id)
      refute ciphertext == token
      refute ciphertext =~ token
      assert Encryption.decrypt(ciphertext) == {:ok, token}

      assert {:ok, loaded} = Queries.load_credential(workspace, connection.id)
      assert loaded.api_token == token
      assert loaded.created_by_id == org_admin.id

      for shown <- [connection, loaded] do
        output = inspect(shown)
        refute output =~ token
        refute output =~ "ana@acme.example"
      end
    end

    test "inspect/1 of a connection hides the token" do
      token = "inspect-me-token-#{System.unique_integer([:positive])}"
      changeset = changeset(api_token: token)

      refute inspect(changeset) =~ token
      refute inspect(apply_changes(changeset)) =~ token
      assert inspect(apply_changes(changeset)) =~ "acme.atlassian.net"
    end

    test "a token that cannot be decrypted loads as :unreadable", %{workspace: workspace} do
      connection = connection_fixture(workspace)
      store_raw_token(connection.id, "not ciphertext")

      assert Connection |> Repo.get!(connection.id) |> Connection.token_unreadable?()
      refute Connection.token_unreadable?(connection)
    end
  end

  describe "list_connections/2" do
    test "list_connections/2 does not load the token", %{workspace: workspace} do
      token = "listed-token-#{System.unique_integer([:positive])}"
      connection = connection_fixture(workspace, nil, %{api_token: token})

      assert [listed] = Queries.list_connections(workspace)
      assert listed.id == connection.id
      assert listed.api_token == nil
      assert listed.token_saved == true
      assert listed.site_url == "https://acme.atlassian.net"
      assert listed.source == :jira_cloud
      refute inspect(listed) =~ token
    end

    test "returns only the workspace's connections, oldest first", %{
      organization: organization,
      workspace: workspace
    } do
      first = connection_fixture(workspace)
      second = connection_fixture(workspace, nil, %{site_url: "https://beta.atlassian.net"})
      _elsewhere = connection_fixture(org_workspace_fixture(organization))

      assert workspace |> Queries.list_connections() |> Enum.map(& &1.id) == [first.id, second.id]

      assert workspace
             |> Queries.list_connections(source: :jira_cloud)
             |> Enum.map(& &1.id) == [first.id, second.id]
    end

    test "reports a deleted token as not saved", %{workspace: workspace} do
      connection = connection_fixture(workspace)
      store_raw_token(connection.id, nil)

      assert [%Connection{token_saved: false, api_token: nil}] =
               Queries.list_connections(workspace)
    end

    test "returns an empty list for a workspace with no connections", %{
      organization: organization,
      workspace: workspace
    } do
      _elsewhere = connection_fixture(org_workspace_fixture(organization))

      assert Queries.list_connections(workspace) == []
    end
  end

  describe "load_credential/2" do
    test "loads the token of the workspace's connection", %{workspace: workspace} do
      connection = connection_fixture(workspace, nil, %{api_token: "loaded-token-1234"})

      assert {:ok, %Connection{api_token: "loaded-token-1234", token_saved: true}} =
               Queries.load_credential(workspace, connection.id)
    end

    test "refuses another workspace's connection", %{
      organization: organization,
      workspace: workspace
    } do
      elsewhere = connection_fixture(org_workspace_fixture(organization))

      assert Queries.load_credential(workspace, elsewhere.id) == {:error, :not_found}
      assert Queries.load_credential(workspace, -1) == {:error, :not_found}
    end

    test "treats a deleted or unreadable token as missing", %{workspace: workspace} do
      deleted = connection_fixture(workspace)
      store_raw_token(deleted.id, nil)
      unreadable = connection_fixture(workspace)
      store_raw_token(unreadable.id, "not ciphertext")

      assert Queries.load_credential(workspace, deleted.id) == {:error, :token_missing}
      assert Queries.load_credential(workspace, unreadable.id) == {:error, :token_missing}
    end
  end

  describe "archiving a workspace" do
    test "Archiving a workspace deletes its connections", %{
      organization: organization,
      org_admin: org_admin,
      workspace: workspace
    } do
      first = connection_fixture(workspace, org_admin)
      second = connection_fixture(workspace)
      other = org_workspace_fixture(organization)
      elsewhere = connection_fixture(other)

      assert {:ok, _archived} = OrgWorkspaces.archive_workspace(org_admin, workspace.id)

      refute Repo.get(Connection, first.id)
      refute Repo.get(Connection, second.id)
      assert Repo.get(Connection, elsewhere.id)
      assert [%Connection{id: id}] = Queries.list_connections(other)
      assert id == elsewhere.id
    end

    test "a refused archive keeps the connections", %{
      org_admin: org_admin,
      workspace: workspace
    } do
      connection = connection_fixture(workspace)

      org_admin
      |> board_fixture()
      |> Ecto.Changeset.change(workspace_id: workspace.id)
      |> Repo.update!()

      assert {:error, :workspace_has_boards} =
               OrgWorkspaces.archive_workspace(org_admin, workspace.id)

      assert Repo.get(Connection, connection.id)
    end

    test "deleting a workspace row cascades to its connections", %{workspace: workspace} do
      connection = connection_fixture(workspace)

      Repo.delete!(workspace)

      refute Repo.get(Connection, connection.id)
    end

    test "delete_workspace_connections/1 returns how many it deleted", %{workspace: workspace} do
      connection_fixture(workspace)
      connection_fixture(workspace)

      assert Queries.delete_workspace_connections(workspace.id) == 2
      assert Queries.delete_workspace_connections(workspace.id) == 0
    end
  end

  describe "sources/0" do
    test "lists Jira Cloud" do
      assert Connection.sources() == [:jira_cloud]
    end
  end
end
