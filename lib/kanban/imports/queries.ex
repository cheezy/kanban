defmodule Kanban.Imports.Queries do
  @moduledoc """
  The import's connection queries and writes
  (`docs/plans/IMPORT-FROM-JIRA-DESIGN.md`, sections 5.3 and 16.1).

  This is the only module that loads a connection's `api_token`.
  `list_connections/2` selects named columns, so the token never leaves the
  database there; it reports only whether one is saved, in the virtual
  `token_saved`. `load_credential/2` loads the token, for the moment a request
  to Jira is made, and nothing else should.

  Every query is scoped to a workspace passed in by the caller, who has
  already authorized the action (`Kanban.Imports.authorize/4`). None of these
  functions checks rights, logs, or emits telemetry, so none can leak the
  token or the account email.
  """

  import Ecto.Query, warn: false

  alias Kanban.Accounts.User
  alias Kanban.Imports.Connection
  alias Kanban.Repo
  alias Kanban.Workspaces.Workspace

  # Every column but api_token.
  @list_fields [
    :id,
    :workspace_id,
    :source,
    :site_url,
    :email,
    :created_by_id,
    :last_used_at,
    :inserted_at,
    :updated_at
  ]

  @doc """
  The workspace's connections, oldest first, without their tokens.

  `api_token` is never selected and stays `nil`; `token_saved` says whether a
  token is stored. Pass `source: :jira_cloud` to list one source only.
  """
  @spec list_connections(Workspace.t(), keyword()) :: [Connection.t()]
  def list_connections(%Workspace{id: workspace_id}, opts \\ []) when is_list(opts) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id)
    |> filter_source(Keyword.get(opts, :source))
    |> order_by([c], asc: c.inserted_at, asc: c.id)
    |> select([c], struct(c, ^@list_fields))
    |> select_merge([c], %{token_saved: not is_nil(c.api_token)})
    |> Repo.all()
  end

  @doc """
  Loads the workspace's connection `connection_id` with its token, for a
  request to Jira.

  Returns `{:ok, connection}`, `{:error, :not_found}` when the workspace has
  no such connection, or `{:error, :token_missing}` when the token has been
  deleted or cannot be decrypted (written under a lost or replaced
  `ENCRYPTION_KEY`): the import then asks for it again.
  """
  @spec load_credential(Workspace.t(), integer()) ::
          {:ok, Connection.t()} | {:error, :not_found | :token_missing}
  def load_credential(%Workspace{id: workspace_id}, connection_id)
      when is_integer(connection_id) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id and c.id == ^connection_id)
    |> Repo.one()
    |> credential_result()
  end

  @doc """
  Inserts a connection for the workspace from the Connect page's `attrs`
  (source, site, email and token), recording `creator` as its creator.
  `workspace_id` and `created_by_id` are set here, never cast.
  """
  @spec insert_connection(Workspace.t(), User.t() | nil, map()) ::
          {:ok, Connection.t()} | {:error, Ecto.Changeset.t()}
  def insert_connection(%Workspace{id: workspace_id}, creator, attrs) when is_map(attrs) do
    %Connection{workspace_id: workspace_id, created_by_id: creator_id(creator)}
    |> Connection.changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Deletes the workspace's connection `connection_id`, its token with it.
  Returns `:ok`, or `{:error, :not_found}` when the workspace has no such
  connection (another tab deleted it first).
  """
  @spec delete_connection(Workspace.t(), integer()) :: :ok | {:error, :not_found}
  def delete_connection(%Workspace{id: workspace_id}, connection_id)
      when is_integer(connection_id) do
    Connection
    |> where([c], c.workspace_id == ^workspace_id and c.id == ^connection_id)
    |> Repo.delete_all()
    |> case do
      {0, _rows} -> {:error, :not_found}
      {_count, _rows} -> :ok
    end
  end

  @doc """
  Deletes every connection of the workspace, tokens included, and returns how
  many it deleted. Archiving a workspace calls it in the archive's own
  transaction (`Kanban.Organizations.OrgWorkspaces.archive_workspace/2`).
  """
  @spec delete_workspace_connections(integer()) :: non_neg_integer()
  def delete_workspace_connections(workspace_id) when is_integer(workspace_id) do
    {count, _rows} =
      Connection
      |> where([c], c.workspace_id == ^workspace_id)
      |> Repo.delete_all()

    count
  end

  defp creator_id(%User{id: id}), do: id
  defp creator_id(nil), do: nil

  defp filter_source(query, nil), do: query
  defp filter_source(query, source), do: where(query, [c], c.source == ^source)

  defp credential_result(nil), do: {:error, :not_found}
  defp credential_result(%Connection{api_token: nil}), do: {:error, :token_missing}
  defp credential_result(%Connection{api_token: :unreadable}), do: {:error, :token_missing}

  defp credential_result(%Connection{} = connection),
    do: {:ok, %{connection | token_saved: true}}
end
