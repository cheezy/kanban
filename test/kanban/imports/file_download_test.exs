defmodule Kanban.Imports.FileDownloadTest do
  # Not async: tests lower the application-wide attachment limits.
  use Kanban.DataCase, async: false

  import Kanban.AccountsFixtures
  import Kanban.ImportsFixtures
  import Kanban.OrganizationsFixtures
  import Kanban.WorkspacesFixtures

  alias Kanban.Attachments.Limits
  alias Kanban.Imports.FileDownload
  alias Kanban.Imports.Sources.JiraCloud.Client

  setup do
    organization = organization_fixture()
    admin = user_fixture()
    organization_member_fixture(organization, admin, :org_admin)
    workspace = org_workspace_fixture(organization)

    connection =
      connection_fixture(workspace, admin, %{site_url: "https://example-site.atlassian.net"})

    %{admin: admin, workspace: workspace, connection: connection}
  end

  defp stub_body(body),
    do: Req.Test.stub(Client, fn conn -> Plug.Conn.send_resp(conn, 200, body) end)

  defp put_max(bytes) do
    previous = Application.get_env(:kanban, Limits)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:kanban, Limits, previous),
        else: Application.delete_env(:kanban, Limits)
    end)

    Application.put_env(:kanban, Limits, Keyword.put(previous || [], :max_file_bytes, bytes))
  end

  # The path the function was given is sent to the test with its contents.
  defp fetch(connection, size) do
    FileDownload.with_file(connection, %{external_id: "7", size: size}, fn path ->
      send(self(), {:path, path, File.read!(path)})
      {:ok, :used}
    end)
  end

  describe "with_file/3" do
    test "gives the function the file, returns its result and removes the file", ctx do
      stub_body("notes")

      assert fetch(ctx.connection, 5) == {:ok, :used}
      assert_received {:path, path, "notes"}
      refute File.exists?(path)
    end

    test "removes the file when the function raises", ctx do
      stub_body("notes")

      assert_raise RuntimeError, fn ->
        FileDownload.with_file(ctx.connection, %{external_id: "7", size: 5}, fn path ->
          send(self(), {:path, path})
          raise "boom"
        end)
      end

      assert_received {:path, path}
      refute File.exists?(path)
    end

    test "refuses a body that is not the size Jira gave", ctx do
      stub_body("notes")
      assert fetch(ctx.connection, 4) == {:error, {:jira, :body_too_large}}
      assert fetch(ctx.connection, 6) == {:error, {:jira, :incomplete}}
      refute_received {:path, _path, _bytes}
    end

    test "stops at the size limit when Jira gave no size, or a larger one", ctx do
      put_max(4)
      stub_body("notes")
      assert fetch(ctx.connection, nil) == {:error, {:jira, :body_too_large}}
      assert fetch(ctx.connection, 500) == {:error, {:jira, :body_too_large}}

      stub_body("note")
      assert fetch(ctx.connection, nil) == {:ok, :used}
    end

    test "passes on what Jira answered", ctx do
      Req.Test.stub(Client, fn conn -> Plug.Conn.send_resp(conn, 404, "") end)
      assert fetch(ctx.connection, 5) == {:error, {:jira, :not_found}}
    end
  end

  describe "uploaders/2 and uploader_id/2" do
    test "match a member by email, in any case", ctx do
      access = %{workspace: ctx.workspace, creator: ctx.admin, connection: ctx.connection}
      email = String.upcase(ctx.admin.email)
      known = %{author: %{account_id: "a", name: "Admin", email: email}}
      stranger = %{author: %{account_id: "b", name: "B", email: "stranger@example.com"}}
      silent = %{author: %{account_id: "c", name: "C", email: nil}}
      files = [known, stranger, silent, %{author: nil}]

      uploaders = FileDownload.uploaders(access, files)

      assert Enum.map(files, &FileDownload.uploader_id(uploaders, &1)) ==
               [ctx.admin.id, nil, nil, nil]
    end
  end
end
