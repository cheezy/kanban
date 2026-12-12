defmodule Kanban.Imports.Sources.JiraCloud do
  @moduledoc """
  The Jira Cloud import source (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`,
  sections 5.1 and 16.2). Requests go through
  `Kanban.Imports.Sources.JiraCloud.Client`, which owns the pinning, the
  redirect refusal, the error tags and the rate-limit handling.

  Only `test_connection/1` is implemented so far; the other
  `Kanban.Imports.Source` callbacks come with later tasks.
  """

  @behaviour Kanban.Imports.Source

  alias Kanban.Imports.Connection
  alias Kanban.Imports.Sources.JiraCloud.Client

  @doc """
  Checks the connection with `GET /rest/api/3/myself` and
  `GET /rest/api/3/serverInfo`.

  Returns `{:ok, %{site: title, account: display_name}}`, so the importer
  can see which site and which account the token belongs to. Returns
  `{:error, :not_cloud}` when the site's `deploymentType` is not `Cloud`
  (Data Center comes in Phase 4), `{:error, :invalid_response}` when either
  answer lacks what is needed, and any `Client` error otherwise, such as
  `:unauthorized` for a 401 (a wrong or scoped token) or `:forbidden` for a
  403. Nothing is written.
  """
  @impl true
  @spec test_connection(Connection.t()) ::
          {:ok, %{site: String.t(), account: String.t()}}
          | {:error, Client.error() | :not_cloud}
  def test_connection(%Connection{} = conn) do
    with {:ok, myself} <- Client.get(conn, "/rest/api/3/myself"),
         {:ok, account} <- display_name(myself),
         {:ok, server_info} <- Client.get(conn, "/rest/api/3/serverInfo"),
         {:ok, site} <- cloud_site(server_info, conn) do
      {:ok, %{site: site, account: account}}
    end
  end

  defp display_name(%{"displayName" => name}) when is_binary(name) and name != "",
    do: {:ok, name}

  defp display_name(_myself), do: {:error, :invalid_response}

  defp cloud_site(%{"deploymentType" => "Cloud"} = server_info, conn) do
    case server_info do
      %{"serverTitle" => title} when is_binary(title) and title != "" -> {:ok, title}
      _untitled -> {:ok, conn.site_url}
    end
  end

  defp cloud_site(_server_info, _conn), do: {:error, :not_cloud}
end
